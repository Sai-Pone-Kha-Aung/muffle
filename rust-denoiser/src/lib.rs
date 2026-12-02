use std::slice;

use df::tract::{DfParams, DfTract, RuntimeParams};
use ndarray::ArrayView2;
use ndarray::ArrayViewMut2;

/// Smooth VAD-driven soft noise gate (10 ms frames @ 48 kHz).
struct VadGate {
    enabled: bool,
    threshold_db: f32,
    floor_gain: f32,
    current_gain: f32,
    hold_frames_remaining: u32,
    hold_frames: u32,
    attack_coeff: f32,
    release_coeff: f32,
}

impl VadGate {
    fn new() -> Self {
        Self {
            enabled: false,
            threshold_db: -5.0,
            floor_gain: 0.0158, // -36 dB silence floor
            current_gain: 1.0,
            hold_frames_remaining: 0,
            hold_frames: 18,    // 180 ms natural speech hold
            attack_coeff: 0.75, // fast ~10-15 ms attack (never clips word starts)
            release_coeff: 0.14, // smooth ~120 ms release
        }
    }

    fn compute_target_gain(&mut self, lsnr_db: f32, frame_rms: f32) -> (f32, bool) {
        let speech_detected = lsnr_db >= self.threshold_db && frame_rms > 0.0012;
        if speech_detected {
            self.hold_frames_remaining = self.hold_frames;
        } else if self.hold_frames_remaining > 0 {
            self.hold_frames_remaining -= 1;
        }

        if !self.enabled {
            self.current_gain = 1.0;
            return (1.0, speech_detected);
        }

        let target = if speech_detected || self.hold_frames_remaining > 0 {
            1.0
        } else {
            self.floor_gain
        };

        let coeff = if target > self.current_gain {
            self.attack_coeff
        } else {
            self.release_coeff
        };
        let next_gain = self.current_gain + coeff * (target - self.current_gain);
        (next_gain, speech_detected)
    }
}

/// Speech-only Auto Gain Control (adapts gain only during active speech so silence isn't boosted).
struct VoiceAgc {
    enabled: bool,
    target_rms: f32,
    current_gain: f32,
    min_gain: f32,
    max_gain: f32,
}

impl VoiceAgc {
    fn new() -> Self {
        Self {
            enabled: false,
            target_rms: 0.1259, // -18 dBFS
            current_gain: 1.0,
            min_gain: 0.25,     // -12 dB max cut
            max_gain: 5.62,     // +15 dB max boost
        }
    }

    fn set_target_db(&mut self, target_rms_db: f32) {
        let clamped = target_rms_db.clamp(-30.0, -6.0);
        self.target_rms = 10.0f32.powf(clamped / 20.0);
    }

    fn compute_target_gain(&mut self, frame_rms: f32, speech_active: bool) -> f32 {
        if !self.enabled {
            // Smoothly return to unity gain when disabled
            return self.current_gain + 0.2 * (1.0 - self.current_gain);
        }

        if !speech_active || frame_rms < 0.003 {
            // Hold current gain during pauses to avoid pumping noise
            return self.current_gain;
        }

        let desired = (self.target_rms / frame_rms).clamp(self.min_gain, self.max_gain);
        // Faster attenuation on loud bursts, gentle boost on quiet speech
        let coeff = if desired < self.current_gain { 0.18 } else { 0.06 };
        self.current_gain + coeff * (desired - self.current_gain)
    }
}

/// Transparent soft-knee peak limiter: bit-exact below -1 dBFS (0.89125), smooth tanh ceiling at -0.3 dBFS.
#[inline]
fn soft_limit(sample: f32) -> f32 {
    const THRESHOLD: f32 = 0.89125;
    const CEILING: f32 = 0.96605;
    const HEADROOM: f32 = CEILING - THRESHOLD;

    let abs_s = sample.abs();
    if abs_s <= THRESHOLD {
        sample
    } else {
        let excess = (abs_s - THRESHOLD) / HEADROOM;
        let limited = THRESHOLD + HEADROOM * excess.tanh();
        limited.copysign(sample)
    }
}

#[inline]
fn compute_rms(samples: &[f32]) -> f32 {
    if samples.is_empty() {
        return 0.0;
    }
    let sum_sq: f32 = samples.iter().map(|&x| x * x).sum();
    (sum_sq / (samples.len() as f32)).sqrt()
}

pub struct MfDenoiser {
    model: DfTract,
    frame_size: usize,
    sample_rate: u32,
    vad_gate: VadGate,
    agc: VoiceAgc,
}

impl MfDenoiser {
    /// Safe Rust constructor for cross-platform Rust consumers (e.g., Windows app).
    pub fn new(atten_lim_db: f32, post_filter_beta: f32) -> Result<Self, String> {
        let df_params = DfParams::default();
        let pf = post_filter_beta.clamp(0.0, 0.1);
        let mut runtime_params = RuntimeParams::default_with_ch(1)
            .with_atten_lim(atten_lim_db.clamp(0.0, 100.0));
        if pf > 0.0 {
            runtime_params = runtime_params.with_post_filter(pf);
        }

        let model = DfTract::new(df_params, &runtime_params)
            .map_err(|e| format!("Failed to initialize DeepFilterNet: {e:?}"))?;
        let frame_size = model.hop_size;
        let sample_rate = model.sr as u32;
        Ok(Self {
            model,
            frame_size,
            sample_rate,
            vad_gate: VadGate::new(),
            agc: VoiceAgc::new(),
        })
    }

    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    pub fn frame_size(&self) -> usize {
        self.frame_size
    }

    pub fn set_atten_lim(&mut self, atten_lim_db: f32) {
        self.model.set_atten_lim(atten_lim_db.clamp(0.0, 100.0));
    }

    pub fn set_vad_gate(&mut self, enabled: bool, threshold_db: f32) {
        self.vad_gate.enabled = enabled;
        self.vad_gate.threshold_db = threshold_db.clamp(-20.0, 15.0);
    }

    pub fn set_agc(&mut self, enabled: bool, target_rms_db: f32) {
        self.agc.enabled = enabled;
        self.agc.set_target_db(target_rms_db);
    }

    /// Processes a single mono frame of `frame_size()` samples and returns local SNR (dB).
    pub fn process_frame(&mut self, input: &[f32], output: &mut [f32]) -> f32 {
        let n = self.frame_size;
        if input.len() < n || output.len() < n {
            return 0.0;
        }
        let in_slice = &input[..n];
        let out_slice = &mut output[..n];

        let in_view = match ArrayView2::from_shape((1, n), in_slice) {
            Ok(v) => v,
            Err(_) => {
                out_slice.copy_from_slice(in_slice);
                return 0.0;
            }
        };
        let out_view = match ArrayViewMut2::from_shape((1, n), out_slice) {
            Ok(v) => v,
            Err(_) => {
                out_slice.copy_from_slice(in_slice);
                return 0.0;
            }
        };

        let lsnr = match self.model.process(in_view, out_view) {
            Ok(snr) => snr,
            Err(_) => {
                out_slice.copy_from_slice(in_slice);
                return 0.0;
            }
        };

        self.apply_post_dsp(out_slice, lsnr);
        lsnr
    }

    fn apply_post_dsp(&mut self, samples: &mut [f32], lsnr_db: f32) {
        let n = samples.len();
        if n == 0 {
            return;
        }
        let rms = compute_rms(samples);

        let prev_gate = self.vad_gate.current_gain;
        let (next_gate, speech_detected) = self.vad_gate.compute_target_gain(lsnr_db, rms);

        let prev_agc = self.agc.current_gain;
        let next_agc = self.agc.compute_target_gain(rms, speech_detected);

        let prev_total = prev_gate * prev_agc;
        let next_total = next_gate * next_agc;

        let apply_gain = (prev_total - 1.0).abs() > 1e-4 || (next_total - 1.0).abs() > 1e-4;
        if apply_gain {
            let inv_n = 1.0 / (n as f32);
            for (i, s) in samples.iter_mut().enumerate() {
                let t = (i as f32) * inv_n;
                let g = prev_total + t * (next_total - prev_total);
                *s = soft_limit(*s * g);
            }
        } else if self.agc.enabled {
            for s in samples.iter_mut() {
                *s = soft_limit(*s);
            }
        }

        self.vad_gate.current_gain = next_gate;
        self.agc.current_gain = next_agc;
    }
}

#[no_mangle]
pub extern "C" fn mf_df_create(atten_lim_db: f32) -> *mut MfDenoiser {
    mf_df_create_with_pf(atten_lim_db, 0.02)
}

#[no_mangle]
pub extern "C" fn mf_df_create_with_pf(atten_lim_db: f32, post_filter_beta: f32) -> *mut MfDenoiser {
    let df_params = DfParams::default();
    let pf = post_filter_beta.clamp(0.0, 0.1);
    let mut runtime_params = RuntimeParams::default_with_ch(1)
        .with_atten_lim(atten_lim_db.clamp(0.0, 100.0));
    if pf > 0.0 {
        runtime_params = runtime_params.with_post_filter(pf);
    }

    match DfTract::new(df_params, &runtime_params) {
        Ok(model) => {
            let frame_size = model.hop_size;
            let sample_rate = model.sr as u32;
            let denoiser = Box::new(MfDenoiser {
                model,
                frame_size,
                sample_rate,
                vad_gate: VadGate::new(),
                agc: VoiceAgc::new(),
            });
            Box::into_raw(denoiser)
        }
        Err(e) => {
            eprintln!("[Muffle] Failed to initialize DeepFilterNet: {e:?}");
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn mf_df_sample_rate(denoiser: *const MfDenoiser) -> u32 {
    if denoiser.is_null() {
        return 48_000;
    }
    unsafe { (*denoiser).sample_rate }
}

#[no_mangle]
pub extern "C" fn mf_df_frame_size(denoiser: *const MfDenoiser) -> usize {
    if denoiser.is_null() {
        return 480;
    }
    unsafe { (*denoiser).frame_size }
}

#[no_mangle]
pub extern "C" fn mf_df_set_atten_lim(denoiser: *mut MfDenoiser, atten_lim_db: f32) {
    if denoiser.is_null() {
        return;
    }
    unsafe {
        (*denoiser)
            .model
            .set_atten_lim(atten_lim_db.clamp(0.0, 100.0));
    }
}

#[no_mangle]
pub extern "C" fn mf_df_set_vad_gate(denoiser: *mut MfDenoiser, enabled: bool, threshold_db: f32) {
    if denoiser.is_null() {
        return;
    }
    unsafe {
        let d = &mut *denoiser;
        d.vad_gate.enabled = enabled;
        d.vad_gate.threshold_db = threshold_db.clamp(-20.0, 15.0);
    }
}

#[no_mangle]
pub extern "C" fn mf_df_set_agc(denoiser: *mut MfDenoiser, enabled: bool, target_rms_db: f32) {
    if denoiser.is_null() {
        return;
    }
    unsafe {
        let d = &mut *denoiser;
        d.agc.enabled = enabled;
        d.agc.set_target_db(target_rms_db);
    }
}

#[no_mangle]
pub extern "C" fn mf_df_process(
    denoiser: *mut MfDenoiser,
    input: *const f32,
    output: *mut f32,
) -> f32 {
    if denoiser.is_null() || input.is_null() || output.is_null() {
        return 0.0;
    }
    unsafe {
        let d = &mut *denoiser;
        let n = d.frame_size;
        let in_slice = slice::from_raw_parts(input, n);
        let out_slice = slice::from_raw_parts_mut(output, n);

        let in_view = match ArrayView2::from_shape((1, n), in_slice) {
            Ok(v) => v,
            Err(_) => {
                out_slice.copy_from_slice(in_slice);
                return 0.0;
            }
        };
        let out_view = match ArrayViewMut2::from_shape((1, n), out_slice) {
            Ok(v) => v,
            Err(_) => {
                out_slice.copy_from_slice(in_slice);
                return 0.0;
            }
        };

        let lsnr = match d.model.process(in_view, out_view) {
            Ok(snr) => snr,
            Err(_) => {
                out_slice.copy_from_slice(in_slice);
                return 0.0;
            }
        };

        d.apply_post_dsp(out_slice, lsnr);
        lsnr
    }
}

#[no_mangle]
pub extern "C" fn mf_df_destroy(denoiser: *mut MfDenoiser) {
    if !denoiser.is_null() {
        unsafe {
            drop(Box::from_raw(denoiser));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

    #[test]
    fn test_denoiser_lifecycle_and_realtime_speed() {
        let df = mf_df_create_with_pf(100.0, 0.02);
        assert!(!df.is_null(), "mf_df_create_with_pf should initialize embedded DeepFilterNet3");
        assert_eq!(mf_df_sample_rate(df), 48_000);
        let n = mf_df_frame_size(df);
        assert_eq!(n, 480);

        mf_df_set_vad_gate(df, true, -5.0);
        mf_df_set_agc(df, true, -18.0);

        let mut input = vec![0.0f32; n];
        let mut output = vec![0.0f32; n];

        for (i, s) in input.iter_mut().enumerate() {
            let tone = 0.2 * (2.0 * std::f32::consts::PI * 440.0 * (i as f32) / 48_000.0).sin();
            let noise = ((i as f32 * 12.9898).sin() * 43758.5453).fract() * 0.05 - 0.025;
            *s = tone + noise;
        }

        let _ = mf_df_process(df, input.as_ptr(), output.as_mut_ptr());
        let start = Instant::now();
        let frames = 50;
        let mut last_snr = 0.0;
        for _ in 0..frames {
            last_snr = mf_df_process(df, input.as_ptr(), output.as_mut_ptr());
        }
        let elapsed_ms = start.elapsed().as_secs_f64() * 1000.0;
        let ms_per_frame = elapsed_ms / (frames as f64);
        println!(
            "Processed {frames} frames with VAD+AGC+Limiter in {elapsed_ms:.1} ms ({ms_per_frame:.2} ms per 10 ms frame), last SNR={last_snr:.1} dB"
        );
        assert!(output.iter().all(|v| v.is_finite() && v.abs() <= 1.0));
        assert!(ms_per_frame < 10.0, "Must run faster than real time (<10 ms per 10 ms frame)");

        mf_df_destroy(df);
    }

    #[test]
    fn test_vad_gate_attenuates_non_speech() {
        let mut gate = VadGate::new();
        gate.enabled = true;
        gate.threshold_db = -5.0;

        // Simulate 40 frames (400 ms) of low-SNR background hiss
        let mut gain = 1.0;
        for _ in 0..40 {
            let (next, speech) = gate.compute_target_gain(-12.0, 0.005);
            assert!(!speech);
            gate.current_gain = next;
            gain = next;
        }
        assert!(gain < 0.05, "VAD gate should close below -26 dB on sustained noise (got {gain})");

        // Speech arrives -> fast attack opens gate immediately
        let (opened, speech) = gate.compute_target_gain(10.0, 0.08);
        assert!(speech);
        assert!(opened > 0.7, "VAD gate should open rapidly on speech onset (got {opened})");
    }

    #[test]
    fn test_agc_boosts_quiet_speech_and_soft_limits_peaks() {
        let mut agc = VoiceAgc::new();
        agc.enabled = true;
        agc.set_target_db(-18.0); // ~0.126 RMS

        // Quiet speech at 0.025 RMS should be boosted smoothly
        for _ in 0..30 {
            agc.current_gain = agc.compute_target_gain(0.025, true);
        }
        assert!(agc.current_gain > 3.0 && agc.current_gain <= 5.65, "Expected boost, got {}", agc.current_gain);

        // Soft limiter never exceeds 1.0 even on extreme peaks
        assert!(soft_limit(5.0) < 0.97 && soft_limit(5.0) > 0.89);
        assert!(soft_limit(-5.0) > -0.97 && soft_limit(-5.0) < -0.89);
        assert!((soft_limit(0.5) - 0.5).abs() < 1e-6);
    }
}

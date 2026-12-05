use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::Duration;

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, SampleFormat, SampleRate, SizedSample, Stream, StreamConfig};
use muffle_df::MfDenoiser;
use ringbuf::traits::{Consumer, Observer, Producer, Split};
use ringbuf::HeapRb;

const TARGET_SAMPLE_RATE: u32 = 48_000;
const RING_CAPACITY: usize = 16_384; // ~341 ms at 48 kHz

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum VoicePreset {
    Natural,
    Balanced,
    Crisp,
}

impl VoicePreset {
    pub const ALL: [VoicePreset; 3] = [
        VoicePreset::Natural,
        VoicePreset::Balanced,
        VoicePreset::Crisp,
    ];

    pub fn label(self) -> &'static str {
        match self {
            VoicePreset::Natural => "Natural",
            VoicePreset::Balanced => "Balanced",
            VoicePreset::Crisp => "Crisp",
        }
    }

    pub fn post_filter_beta(self) -> f32 {
        match self {
            VoicePreset::Natural => 0.0,
            VoicePreset::Balanced => 0.02,
            VoicePreset::Crisp => 0.05,
        }
    }
}

#[derive(Clone, Debug)]
pub struct AudioDeviceEntry {
    pub name: String,
    pub is_vb_cable: bool,
    pub is_likely_virtual: bool,
}

#[derive(Clone, Debug)]
pub struct PipelineConfig {
    pub noise_cancellation: bool,
    pub suppression_db: f32,
    pub vad_gate: bool,
    pub agc: bool,
    pub preset: VoicePreset,
}

impl Default for PipelineConfig {
    fn default() -> Self {
        Self {
            noise_cancellation: true,
            suppression_db: 100.0,
            vad_gate: true,
            agc: false,
            preset: VoicePreset::Balanced,
        }
    }
}

#[derive(Clone, Copy, Default, Debug)]
pub struct AudioMetrics {
    pub input_rms: f32,
    pub output_rms: f32,
    pub snr_db: f32,
    pub noise_removed_db: f32,
    pub latency_ms: f32,
}

fn is_vb_cable_name(name: &str) -> bool {
    let lower = name.to_lowercase();
    lower.contains("cable input") || lower.contains("vb-audio") || lower.contains("vbcable")
}

fn is_likely_virtual_name(name: &str) -> bool {
    let lower = name.to_lowercase();
    is_vb_cable_name(name)
        || lower.contains("virtual")
        || lower.contains("krisp")
        || lower.contains("muffle")
        || lower.contains("voicemeeter")
        || lower.contains("blackhole")
        || lower.contains("cable output")
}

pub fn list_devices() -> (Vec<AudioDeviceEntry>, Vec<AudioDeviceEntry>) {
    let host = cpal::default_host();

    let mut inputs = Vec::new();
    if let Ok(devs) = host.input_devices() {
        for d in devs {
            if let Ok(name) = d.name() {
                inputs.push(AudioDeviceEntry {
                    is_vb_cable: is_vb_cable_name(&name),
                    is_likely_virtual: is_likely_virtual_name(&name),
                    name,
                });
            }
        }
    }
    inputs.sort_by(|a, b| {
        a.is_likely_virtual
            .cmp(&b.is_likely_virtual)
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });

    let mut outputs = Vec::new();
    if let Ok(devs) = host.output_devices() {
        for d in devs {
            if let Ok(name) = d.name() {
                outputs.push(AudioDeviceEntry {
                    is_vb_cable: is_vb_cable_name(&name),
                    is_likely_virtual: is_likely_virtual_name(&name),
                    name,
                });
            }
        }
    }
    outputs.sort_by(|a, b| {
        b.is_vb_cable
            .cmp(&a.is_vb_cable)
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });

    (inputs, outputs)
}

pub struct WindowsAudioEngine {
    running: Arc<AtomicBool>,
    config: Arc<Mutex<PipelineConfig>>,
    metrics: Arc<Mutex<AudioMetrics>>,
    input_stream: Option<Stream>,
    output_stream: Option<Stream>,
    worker: Option<JoinHandle<()>>,
}

impl WindowsAudioEngine {
    pub fn new(initial_config: PipelineConfig) -> Self {
        Self {
            running: Arc::new(AtomicBool::new(false)),
            config: Arc::new(Mutex::new(initial_config)),
            metrics: Arc::new(Mutex::new(AudioMetrics::default())),
            input_stream: None,
            output_stream: None,
            worker: None,
        }
    }

    pub fn is_running(&self) -> bool {
        self.running.load(Ordering::Acquire)
    }

    pub fn update_config(&self, cfg: PipelineConfig) {
        if let Ok(mut guard) = self.config.lock() {
            *guard = cfg;
        }
    }

    pub fn metrics(&self) -> AudioMetrics {
        self.metrics.lock().map(|m| *m).unwrap_or_default()
    }

    pub fn start(&mut self, input_name: &str, output_name: &str) -> Result<(), String> {
        self.stop();

        let host = cpal::default_host();
        let in_device = host
            .input_devices()
            .map_err(|e| format!("Failed to list input devices: {e}"))?
            .find(|d| d.name().ok().as_deref() == Some(input_name))
            .ok_or_else(|| format!("Input device not found: {input_name}"))?;

        let out_device = host
            .output_devices()
            .map_err(|e| format!("Failed to list output devices: {e}"))?
            .find(|d| d.name().ok().as_deref() == Some(output_name))
            .ok_or_else(|| format!("Output device not found: {output_name}"))?;

        let in_supported = choose_input_config(&in_device)?;
        let out_supported = choose_output_config(&out_device)?;

        let in_rate = in_supported.sample_rate().0;
        let in_channels = in_supported.channels() as usize;
        let out_rate = out_supported.sample_rate().0;
        let out_channels = out_supported.channels() as usize;

        let initial_cfg = self.config.lock().map(|g| g.clone()).unwrap_or_default();

        let in_rb = HeapRb::<f32>::new(RING_CAPACITY);
        let (mut in_prod, mut in_cons) = in_rb.split();

        let out_rb = HeapRb::<f32>::new(RING_CAPACITY);
        let (mut out_prod, mut out_cons) = out_rb.split();

        let running = self.running.clone();
        running.store(true, Ordering::Release);

        // Input capture stream (real-time callback, zero allocations)
        let in_format = in_supported.sample_format();
        let in_config: StreamConfig = in_supported.into();
        let input_stream = match in_format {
            SampleFormat::F32 => build_input_stream_typed::<f32>(&in_device, &in_config, in_rate, in_channels, in_prod)?,
            SampleFormat::I16 => build_input_stream_typed::<i16>(&in_device, &in_config, in_rate, in_channels, in_prod)?,
            SampleFormat::U16 => build_input_stream_typed::<u16>(&in_device, &in_config, in_rate, in_channels, in_prod)?,
            SampleFormat::I32 => build_input_stream_typed::<i32>(&in_device, &in_config, in_rate, in_channels, in_prod)?,
            other => return Err(format!("Unsupported input sample format: {other:?}")),
        };

        // Output playback stream (real-time callback, zero allocations)
        let out_format = out_supported.sample_format();
        let out_config: StreamConfig = out_supported.into();
        let output_stream = match out_format {
            SampleFormat::F32 => build_output_stream_typed::<f32>(&out_device, &out_config, out_rate, out_channels, out_cons)?,
            SampleFormat::I16 => build_output_stream_typed::<i16>(&out_device, &out_config, out_rate, out_channels, out_cons)?,
            SampleFormat::U16 => build_output_stream_typed::<u16>(&out_device, &out_config, out_rate, out_channels, out_cons)?,
            SampleFormat::I32 => build_output_stream_typed::<i32>(&out_device, &out_config, out_rate, out_channels, out_cons)?,
            other => return Err(format!("Unsupported output sample format: {other:?}")),
        };

        // Dedicated DeepFilterNet3 + Voice DSP worker thread
        // (MfDenoiser uses tract's Rc<Tensor>, so it is constructed and owned on this thread.)
        let worker_running = self.running.clone();
        let worker_cfg = self.config.clone();
        let worker_metrics = self.metrics.clone();
        let (init_tx, init_rx) = mpsc::sync_channel::<Result<(), String>>(1);
        let worker = thread::Builder::new()
            .name("muffle-deepfilternet".into())
            .spawn(move || {
                let mut denoiser = match MfDenoiser::new(
                    initial_cfg.suppression_db,
                    initial_cfg.preset.post_filter_beta(),
                ) {
                    Ok(mut d) => {
                        d.set_vad_gate(initial_cfg.vad_gate, -5.0);
                        d.set_agc(initial_cfg.agc, -18.0);
                        let _ = init_tx.send(Ok(()));
                        d
                    }
                    Err(err) => {
                        let _ = init_tx.send(Err(err));
                        return;
                    }
                };

                let n = denoiser.frame_size();
                let mut in_frame = vec![0.0f32; n];
                let mut out_frame = vec![0.0f32; n];
                let mut last_atten = initial_cfg.suppression_db;
                let mut last_vad = initial_cfg.vad_gate;
                let mut last_agc = initial_cfg.agc;

                while worker_running.load(Ordering::Acquire) {
                    if in_cons.occupied_len() < n {
                        thread::sleep(Duration::from_millis(2));
                        continue;
                    }

                    while in_cons.occupied_len() >= n && worker_running.load(Ordering::Acquire) {
                        // Drop stale input backlog if > 60 ms
                        let in_occ = in_cons.occupied_len();
                        if in_occ > n * 6 {
                            in_cons.skip(in_occ - n * 2);
                        }

                        let read = in_cons.pop_slice(&mut in_frame);
                        if read < n {
                            break;
                        }

                        let cfg = worker_cfg.lock().map(|g| g.clone()).unwrap_or_default();
                        if (cfg.suppression_db - last_atten).abs() > 0.25 {
                            denoiser.set_atten_lim(cfg.suppression_db);
                            last_atten = cfg.suppression_db;
                        }
                        if cfg.vad_gate != last_vad {
                            denoiser.set_vad_gate(cfg.vad_gate, -5.0);
                            last_vad = cfg.vad_gate;
                        }
                        if cfg.agc != last_agc {
                            denoiser.set_agc(cfg.agc, -18.0);
                            last_agc = cfg.agc;
                        }

                        let in_rms = rms(&in_frame);
                        let snr = if cfg.noise_cancellation {
                            denoiser.process_frame(&in_frame, &mut out_frame)
                        } else {
                            out_frame.copy_from_slice(&in_frame);
                            0.0
                        };
                        let out_rms = rms(&out_frame);

                        // Push cleaned audio (drop if output ring is nearly full)
                        if out_prod.vacant_len() >= n {
                            out_prod.push_slice(&out_frame);
                        }

                        let total_buffered = in_cons.occupied_len() + out_prod.occupied_len();
                        let latency_ms =
                            (total_buffered as f32 / TARGET_SAMPLE_RATE as f32) * 1000.0;
                        let removed_db = if cfg.noise_cancellation && in_rms > 1e-5 {
                            let in_db = 20.0 * in_rms.max(1e-6).log10();
                            let out_db = 20.0 * out_rms.max(1e-6).log10();
                            (in_db - out_db).clamp(0.0, 60.0)
                        } else {
                            0.0
                        };

                        if let Ok(mut m) = worker_metrics.lock() {
                            m.input_rms = in_rms;
                            m.output_rms = out_rms;
                            m.snr_db = snr;
                            m.noise_removed_db = m.noise_removed_db * 0.8 + removed_db * 0.2;
                            m.latency_ms = latency_ms;
                        }
                    }
                }
            })
            .map_err(|e| format!("Failed to spawn DSP worker thread: {e}"))?;

        match init_rx.recv() {
            Ok(Ok(())) => {}
            Ok(Err(err)) => {
                self.running.store(false, Ordering::Release);
                let _ = worker.join();
                return Err(err);
            }
            Err(_) => {
                self.running.store(false, Ordering::Release);
                let _ = worker.join();
                return Err("DSP worker thread exited unexpectedly during initialization".into());
            }
        }

        input_stream
            .play()
            .map_err(|e| format!("Failed to start input stream: {e}"))?;
        output_stream
            .play()
            .map_err(|e| format!("Failed to start output stream: {e}"))?;

        self.input_stream = Some(input_stream);
        self.output_stream = Some(output_stream);
        self.worker = Some(worker);
        Ok(())
    }

    pub fn stop(&mut self) {
        self.running.store(false, Ordering::Release);
        self.input_stream = None;
        self.output_stream = None;
        if let Some(handle) = self.worker.take() {
            let _ = handle.join();
        }
        if let Ok(mut m) = self.metrics.lock() {
            *m = AudioMetrics::default();
        }
    }
}

impl Drop for WindowsAudioEngine {
    fn drop(&mut self) {
        self.stop();
    }
}

fn build_input_stream_typed<T>(
    device: &cpal::Device,
    config: &StreamConfig,
    in_rate: u32,
    in_channels: usize,
    mut in_prod: ringbuf::HeapProd<f32>,
) -> Result<Stream, String>
where
    T: SizedSample,
    f32: FromSample<T>,
{
    let ch = in_channels.max(1);
    let inv_ch = 1.0 / (ch as f32);
    let in_step = (in_rate as f64) / (TARGET_SAMPLE_RATE as f64);
    let mut phase = 0.0f64;
    let mut prev_mono = 0.0f32;

    device
        .build_input_stream(
            config,
            move |data: &[T], _| {
                let frames = data.len() / ch;
                if frames == 0 {
                    return;
                }
                let mono_at = |f: usize| -> f32 {
                    let base = f * ch;
                    let mut sum = 0.0f32;
                    for c in 0..ch {
                        sum += f32::from_sample(data[base + c]);
                    }
                    sum * inv_ch
                };

                if in_rate == TARGET_SAMPLE_RATE {
                    for f in 0..frames {
                        let _ = in_prod.try_push(mono_at(f));
                    }
                } else {
                    while phase < frames as f64 {
                        let idx = phase.floor() as isize;
                        let frac = (phase - idx as f64) as f32;
                        let s0 = if idx < 0 { prev_mono } else { mono_at(idx as usize) };
                        let s1 = if (idx + 1) as usize >= frames {
                            mono_at(frames - 1)
                        } else {
                            mono_at((idx + 1) as usize)
                        };
                        let _ = in_prod.try_push(s0 + frac * (s1 - s0));
                        phase += in_step;
                    }
                    prev_mono = mono_at(frames - 1);
                    phase -= frames as f64;
                }
            },
            |err| eprintln!("[Muffle] Input stream error: {err}"),
            None,
        )
        .map_err(|e| format!("Failed to open input stream: {e}"))
}

fn build_output_stream_typed<T>(
    device: &cpal::Device,
    config: &StreamConfig,
    out_rate: u32,
    out_channels: usize,
    mut out_cons: ringbuf::HeapCons<f32>,
) -> Result<Stream, String>
where
    T: SizedSample + FromSample<f32>,
{
    let ch = out_channels.max(1);
    let out_step = (TARGET_SAMPLE_RATE as f64) / (out_rate as f64);
    let mut phase = 0.0f64;
    let mut last_sample = 0.0f32;

    device
        .build_output_stream(
            config,
            move |data: &mut [T], _| {
                let frames = data.len() / ch;
                if out_rate == TARGET_SAMPLE_RATE {
                    for f in 0..frames {
                        let s = T::from_sample(out_cons.try_pop().unwrap_or(0.0));
                        let base = f * ch;
                        for c in 0..ch {
                            data[base + c] = s;
                        }
                    }
                } else {
                    for f in 0..frames {
                        while phase >= 1.0 {
                            last_sample = out_cons.try_pop().unwrap_or(0.0);
                            phase -= 1.0;
                        }
                        let s = T::from_sample(last_sample);
                        let base = f * ch;
                        for c in 0..ch {
                            data[base + c] = s;
                        }
                        phase += out_step;
                    }
                }
            },
            |err| eprintln!("[Muffle] Output stream error: {err}"),
            None,
        )
        .map_err(|e| format!("Failed to open output stream: {e}"))
}

fn choose_input_config(device: &cpal::Device) -> Result<cpal::SupportedStreamConfig, String> {
    // Prefer the device's native WASAPI shared-mode default config (critical for Bluetooth HFP
    // mics like DJI Mic 2 / AirPods that run at 16 kHz or 24 kHz and reject forced 48 kHz).
    if let Ok(default_cfg) = device.default_input_config() {
        return Ok(default_cfg);
    }

    let ranges = device
        .supported_input_configs()
        .map_err(|e| format!("Failed to query input stream configs: {e}"))?;

    let target = SampleRate(TARGET_SAMPLE_RATE);
    for r in ranges {
        if r.sample_format() == SampleFormat::F32
            && r.min_sample_rate() <= target
            && r.max_sample_rate() >= target
        {
            return Ok(r.with_sample_rate(target));
        }
    }

    Err("No compatible input stream config found".into())
}

fn choose_output_config(device: &cpal::Device) -> Result<cpal::SupportedStreamConfig, String> {
    if let Ok(default_cfg) = device.default_output_config() {
        return Ok(default_cfg);
    }

    let ranges = device
        .supported_output_configs()
        .map_err(|e| format!("Failed to query output stream configs: {e}"))?;

    let target = SampleRate(TARGET_SAMPLE_RATE);
    for r in ranges {
        if r.sample_format() == SampleFormat::F32
            && r.min_sample_rate() <= target
            && r.max_sample_rate() >= target
        {
            return Ok(r.with_sample_rate(target));
        }
    }

    Err("No compatible output stream config found".into())
}

fn rms(samples: &[f32]) -> f32 {
    if samples.is_empty() {
        return 0.0;
    }
    let sum: f32 = samples.iter().map(|&s| s * s).sum();
    (sum / samples.len() as f32).sqrt()
}

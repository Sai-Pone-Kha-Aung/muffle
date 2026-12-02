#ifndef MUFFLE_DF_H
#define MUFFLE_DF_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MfDenoiser MfDenoiser;

/// Creates a new DeepFilterNet denoiser instance using the embedded low-latency model (48 kHz).
/// @param atten_lim_db Maximum noise attenuation in dB (e.g. 100.0 for full suppression, 12.0 for gentle).
/// @return Opaque denoiser handle, or NULL on failure.
MfDenoiser *mf_df_create(float atten_lim_db);

/// Creates a new DeepFilterNet denoiser instance with custom post-filter beta.
/// @param atten_lim_db Maximum noise attenuation in dB (0.0 to 100.0).
/// @param post_filter_beta Post-filter strength (0.0 = Natural, 0.02 = Balanced, 0.05 = Crisp).
MfDenoiser *mf_df_create_with_pf(float atten_lim_db, float post_filter_beta);

/// Returns the required sample rate in Hz (48000).
uint32_t mf_df_sample_rate(const MfDenoiser *denoiser);

/// Returns the required hop/frame size in samples (typically 480 = 10 ms at 48 kHz).
size_t mf_df_frame_size(const MfDenoiser *denoiser);

/// Updates the attenuation limit in dB at runtime (0.0 to 100.0).
void mf_df_set_atten_lim(MfDenoiser *denoiser, float atten_lim_db);

/// Enables/disables the Smart VAD soft noise gate and sets its local-SNR threshold in dB.
void mf_df_set_vad_gate(MfDenoiser *denoiser, bool enabled, float threshold_db);

/// Enables/disables speech-only Auto Gain Control (Voice Boost) and sets target RMS in dBFS (e.g. -18.0).
void mf_df_set_agc(MfDenoiser *denoiser, bool enabled, float target_rms_db);

/// Processes a single mono frame of `frame_size` Float32 samples.
/// @param denoiser Handle returned by `mf_df_create`.
/// @param input Pointer to `frame_size` input samples.
/// @param output Pointer to `frame_size` output samples.
/// @return Estimated local SNR in dB for this frame.
float mf_df_process(MfDenoiser *denoiser, const float *input, float *output);

/// Frees the denoiser instance.
void mf_df_destroy(MfDenoiser *denoiser);

#ifdef __cplusplus
}
#endif

#endif /* MUFFLE_DF_H */

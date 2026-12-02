#ifndef MUFFLE_BRIDGE_H
#define MUFFLE_BRIDGE_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- DeepFilterNet Rust FFI ----

typedef struct MfDenoiser MfDenoiser;

MfDenoiser *mf_df_create(float atten_lim_db);
MfDenoiser *mf_df_create_with_pf(float atten_lim_db, float post_filter_beta);
uint32_t mf_df_sample_rate(const MfDenoiser *denoiser);
size_t mf_df_frame_size(const MfDenoiser *denoiser);
void mf_df_set_atten_lim(MfDenoiser *denoiser, float atten_lim_db);
void mf_df_set_vad_gate(MfDenoiser *denoiser, bool enabled, float threshold_db);
void mf_df_set_agc(MfDenoiser *denoiser, bool enabled, float target_rms_db);
float mf_df_process(MfDenoiser *denoiser, const float *input, float *output);
void mf_df_destroy(MfDenoiser *denoiser);

// ---- Lock-free SPSC Float32 Ring Buffer (Real-Time Audio Safe) ----

typedef struct MfRingBuffer MfRingBuffer;

MfRingBuffer *mf_ring_create(size_t min_capacity);
void mf_ring_destroy(MfRingBuffer *rb);
void mf_ring_reset(MfRingBuffer *rb);
size_t mf_ring_available_read(const MfRingBuffer *rb);
size_t mf_ring_available_write(const MfRingBuffer *rb);
size_t mf_ring_write(MfRingBuffer *rb, const float *src, size_t count);
size_t mf_ring_read(MfRingBuffer *rb, float *dst, size_t count);
size_t mf_ring_discard(MfRingBuffer *rb, size_t count);

// ---- Shared-Memory IPC with Muffle.driver ----

typedef struct MuffleShmHandle MuffleShmHandle;

MuffleShmHandle *mf_shm_open(bool is_driver);
void mf_shm_close(MuffleShmHandle *handle);
uint64_t mf_shm_now_ns(void);
void mf_shm_set_driver_version(MuffleShmHandle *handle, uint32_t driver_version);
uint32_t mf_shm_get_driver_version(const MuffleShmHandle *handle);

// Mic channel (Muffle.app -> Muffle.driver)
void mf_shm_set_client_active(MuffleShmHandle *handle, uint32_t active_clients);
uint32_t mf_shm_get_client_active(const MuffleShmHandle *handle);
void mf_shm_set_app_active(MuffleShmHandle *handle, bool active);
bool mf_shm_is_app_active(const MuffleShmHandle *handle);
void mf_shm_update_heartbeat(MuffleShmHandle *handle, uint64_t now_ns);
uint64_t mf_shm_get_heartbeat(const MuffleShmHandle *handle);
void mf_shm_reset_ring(MuffleShmHandle *handle);
size_t mf_shm_available_read(const MuffleShmHandle *handle);
size_t mf_shm_available_write(const MuffleShmHandle *handle);
size_t mf_shm_write(MuffleShmHandle *handle, const float *src, size_t count);
size_t mf_shm_read(MuffleShmHandle *handle, float *dst, size_t count);
size_t mf_shm_discard(MuffleShmHandle *handle, size_t count);

// Speaker channel (Muffle.driver -> Muffle.app)
void mf_shm_spk_set_client_active(MuffleShmHandle *handle, uint32_t active_clients);
uint32_t mf_shm_spk_get_client_active(const MuffleShmHandle *handle);
void mf_shm_spk_set_app_active(MuffleShmHandle *handle, bool active);
bool mf_shm_spk_is_app_active(const MuffleShmHandle *handle);
void mf_shm_spk_update_heartbeat(MuffleShmHandle *handle, uint64_t now_ns);
uint64_t mf_shm_spk_get_heartbeat(const MuffleShmHandle *handle);
void mf_shm_spk_reset_ring(MuffleShmHandle *handle);
size_t mf_shm_spk_available_read(const MuffleShmHandle *handle);
size_t mf_shm_spk_available_write(const MuffleShmHandle *handle);
size_t mf_shm_spk_write(MuffleShmHandle *handle, const float *src, size_t count);
size_t mf_shm_spk_read(MuffleShmHandle *handle, float *dst, size_t count);
size_t mf_shm_spk_discard(MuffleShmHandle *handle, size_t count);

#ifdef __cplusplus
}
#endif

#endif /* MUFFLE_BRIDGE_H */

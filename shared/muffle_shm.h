#ifndef MUFFLE_SHM_H
#define MUFFLE_SHM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// POSIX shared memory object name (<= 31 chars on macOS).
#define MUFFLE_SHM_NAME "/muffle_audio_v2"

/// Magic ("MUFF") and layout version for validation.
#define MUFFLE_SHM_MAGIC 0x4D554646u
#define MUFFLE_SHM_VERSION 2u
#define MUFFLE_DRIVER_VERSION 400u /* v0.4.0 */

/// Audio format constants shared by Muffle.driver and Muffle.app.
#define MUFFLE_SHM_SAMPLE_RATE 48000u
#define MUFFLE_SHM_RING_CAPACITY 16384u /* power of 2, ~341 ms at 48 kHz */
#define MUFFLE_SHM_RING_MASK (MUFFLE_SHM_RING_CAPACITY - 1u)

typedef struct MuffleShmHandle MuffleShmHandle;

/// Opens or creates the shared-memory IPC region between Muffle.app and Muffle.driver.
MuffleShmHandle *mf_shm_open(bool is_driver);

/// Unmaps and closes the shared-memory handle.
void mf_shm_close(MuffleShmHandle *handle);

/// Returns current monotonic uptime in nanoseconds (CLOCK_UPTIME_RAW).
uint64_t mf_shm_now_ns(void);

/// Sets / gets the loaded Muffle.driver version (written by Muffle.driver on Initialize).
void mf_shm_set_driver_version(MuffleShmHandle *handle, uint32_t driver_version);
uint32_t mf_shm_get_driver_version(const MuffleShmHandle *handle);

/* ---- Microphone Channel (Producer: Muffle.app -> Consumer: Muffle.driver) ---- */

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

/* ---- Speaker Channel (Producer: Muffle.driver -> Consumer: Muffle.app) ---- */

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

#endif /* MUFFLE_SHM_H */

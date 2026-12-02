#include "muffle_shm.h"

#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    _Atomic uint32_t client_active;
    _Atomic uint32_t app_active;
    _Atomic uint64_t heartbeat_ns;
    uint8_t _pad0[48];

    _Atomic uint64_t write_idx;
    uint8_t _pad1[56];

    _Atomic uint64_t read_idx;
    uint8_t _pad2[56];

    float samples[MUFFLE_SHM_RING_CAPACITY];
} MuffleChannelRing;

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t sample_rate;
    uint32_t capacity;
    _Atomic uint32_t driver_version;
    uint8_t _pad[44];

    MuffleChannelRing mic;
    MuffleChannelRing spk;
} MuffleSharedMemory;

struct MuffleShmHandle {
    int fd;
    MuffleSharedMemory *mem;
    size_t map_size;
    bool is_driver;
};

static size_t aligned_shm_size(void) {
    size_t sz = sizeof(MuffleSharedMemory);
    long page = sysconf(_SC_PAGESIZE);
    if (page <= 0) {
        page = 4096;
    }
    size_t p = (size_t)page;
    return (sz + p - 1u) & ~(p - 1u);
}

static void init_channel_ring(MuffleChannelRing *ch) {
    atomic_init(&ch->client_active, 0);
    atomic_init(&ch->app_active, 0);
    atomic_init(&ch->heartbeat_ns, 0);
    atomic_init(&ch->write_idx, 0);
    atomic_init(&ch->read_idx, 0);
}

uint64_t mf_shm_now_ns(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

void mf_shm_set_driver_version(MuffleShmHandle *handle, uint32_t driver_version) {
    if (!handle || !handle->mem) return;
    atomic_store_explicit(&handle->mem->driver_version, driver_version, memory_order_release);
}

uint32_t mf_shm_get_driver_version(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return atomic_load_explicit(&handle->mem->driver_version, memory_order_acquire);
}

MuffleShmHandle *mf_shm_open(bool is_driver) {
    const size_t map_size = aligned_shm_size();
    bool created = false;

    mode_t old_mask = umask(0);
    int fd = shm_open(MUFFLE_SHM_NAME, O_CREAT | O_EXCL | O_RDWR, 0666);
    umask(old_mask);

    if (fd >= 0) {
        created = true;
        (void)fchmod(fd, 0666);
        if (ftruncate(fd, (off_t)map_size) != 0) {
            close(fd);
            shm_unlink(MUFFLE_SHM_NAME);
            return NULL;
        }
    } else if (errno == EEXIST) {
        fd = shm_open(MUFFLE_SHM_NAME, O_RDWR, 0666);
        if (fd < 0) {
            return NULL;
        }
        struct stat st;
        if (fstat(fd, &st) == 0 && (size_t)st.st_size < map_size) {
            if (ftruncate(fd, (off_t)map_size) == 0) {
                created = true;
            }
        }
    } else {
        return NULL;
    }

    void *ptr = mmap(NULL, map_size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (ptr == MAP_FAILED) {
        close(fd);
        return NULL;
    }

    MuffleSharedMemory *mem = (MuffleSharedMemory *)ptr;

    if (created || mem->magic != MUFFLE_SHM_MAGIC || mem->version != MUFFLE_SHM_VERSION) {
        memset(mem, 0, sizeof(MuffleSharedMemory));
        mem->sample_rate = MUFFLE_SHM_SAMPLE_RATE;
        mem->capacity = MUFFLE_SHM_RING_CAPACITY;
        atomic_init(&mem->driver_version, 0);
        init_channel_ring(&mem->mic);
        init_channel_ring(&mem->spk);
        atomic_thread_fence(memory_order_release);
        mem->version = MUFFLE_SHM_VERSION;
        mem->magic = MUFFLE_SHM_MAGIC;
    }

    MuffleShmHandle *handle = (MuffleShmHandle *)calloc(1, sizeof(MuffleShmHandle));
    if (!handle) {
        munmap(ptr, map_size);
        close(fd);
        return NULL;
    }

    handle->fd = fd;
    handle->mem = mem;
    handle->map_size = map_size;
    handle->is_driver = is_driver;
    return handle;
}

void mf_shm_close(MuffleShmHandle *handle) {
    if (!handle) return;
    if (handle->mem && handle->mem != MAP_FAILED) {
        munmap(handle->mem, handle->map_size);
    }
    if (handle->fd >= 0) {
        close(handle->fd);
    }
    free(handle);
}

/* ---- Generic Ring Helpers ---- */

static void ch_reset_ring(MuffleChannelRing *ch) {
    uint64_t w = atomic_load_explicit(&ch->write_idx, memory_order_acquire);
    atomic_store_explicit(&ch->read_idx, w, memory_order_release);
}

static size_t ch_available_read(const MuffleChannelRing *ch) {
    uint64_t w = atomic_load_explicit(&ch->write_idx, memory_order_acquire);
    uint64_t r = atomic_load_explicit(&ch->read_idx, memory_order_acquire);
    if (w <= r) return 0;
    uint64_t diff = w - r;
    return (size_t)(diff > MUFFLE_SHM_RING_CAPACITY ? MUFFLE_SHM_RING_CAPACITY : diff);
}

static size_t ch_write(MuffleChannelRing *ch, const float *src, size_t count) {
    if (!src || count == 0) return 0;
    uint64_t w = atomic_load_explicit(&ch->write_idx, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&ch->read_idx, memory_order_acquire);
    uint64_t used = (w >= r) ? (w - r) : 0;
    if (used >= MUFFLE_SHM_RING_CAPACITY) return 0;

    size_t avail = (size_t)(MUFFLE_SHM_RING_CAPACITY - used);
    size_t to_write = count < avail ? count : avail;

    size_t pos = (size_t)(w & MUFFLE_SHM_RING_MASK);
    size_t first = MUFFLE_SHM_RING_CAPACITY - pos;
    if (first > to_write) first = to_write;

    memcpy(ch->samples + pos, src, first * sizeof(float));
    size_t second = to_write - first;
    if (second > 0) {
        memcpy(ch->samples, src + first, second * sizeof(float));
    }

    atomic_store_explicit(&ch->write_idx, w + to_write, memory_order_release);
    return to_write;
}

static size_t ch_read(MuffleChannelRing *ch, float *dst, size_t count) {
    if (!dst || count == 0) return 0;
    uint64_t w = atomic_load_explicit(&ch->write_idx, memory_order_acquire);
    uint64_t r = atomic_load_explicit(&ch->read_idx, memory_order_relaxed);
    if (w <= r) return 0;

    uint64_t avail_u64 = w - r;
    if (avail_u64 > MUFFLE_SHM_RING_CAPACITY) {
        r = w - MUFFLE_SHM_RING_CAPACITY;
        avail_u64 = MUFFLE_SHM_RING_CAPACITY;
    }

    size_t to_read = count < (size_t)avail_u64 ? count : (size_t)avail_u64;
    size_t pos = (size_t)(r & MUFFLE_SHM_RING_MASK);
    size_t first = MUFFLE_SHM_RING_CAPACITY - pos;
    if (first > to_read) first = to_read;

    memcpy(dst, ch->samples + pos, first * sizeof(float));
    size_t second = to_read - first;
    if (second > 0) {
        memcpy(dst + first, ch->samples, second * sizeof(float));
    }

    atomic_store_explicit(&ch->read_idx, r + to_read, memory_order_release);
    return to_read;
}

static size_t ch_discard(MuffleChannelRing *ch, size_t count) {
    if (count == 0) return 0;
    uint64_t w = atomic_load_explicit(&ch->write_idx, memory_order_acquire);
    uint64_t r = atomic_load_explicit(&ch->read_idx, memory_order_acquire);
    if (w <= r) return 0;

    uint64_t avail = w - r;
    size_t to_drop = count < (size_t)avail ? count : (size_t)avail;
    atomic_store_explicit(&ch->read_idx, r + to_drop, memory_order_release);
    return to_drop;
}

/* ---- Mic Channel Public API ---- */

void mf_shm_set_client_active(MuffleShmHandle *handle, uint32_t active_clients) {
    if (!handle || !handle->mem) return;
    atomic_store_explicit(&handle->mem->mic.client_active, active_clients, memory_order_release);
}

uint32_t mf_shm_get_client_active(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return atomic_load_explicit(&handle->mem->mic.client_active, memory_order_acquire);
}

void mf_shm_set_app_active(MuffleShmHandle *handle, bool active) {
    if (!handle || !handle->mem) return;
    atomic_store_explicit(&handle->mem->mic.app_active, active ? 1u : 0u, memory_order_release);
}

bool mf_shm_is_app_active(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return false;
    return atomic_load_explicit(&handle->mem->mic.app_active, memory_order_acquire) != 0u;
}

void mf_shm_update_heartbeat(MuffleShmHandle *handle, uint64_t now_ns) {
    if (!handle || !handle->mem) return;
    atomic_store_explicit(&handle->mem->mic.heartbeat_ns, now_ns, memory_order_release);
}

uint64_t mf_shm_get_heartbeat(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return atomic_load_explicit(&handle->mem->mic.heartbeat_ns, memory_order_acquire);
}

void mf_shm_reset_ring(MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return;
    ch_reset_ring(&handle->mem->mic);
}

size_t mf_shm_available_read(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return ch_available_read(&handle->mem->mic);
}

size_t mf_shm_available_write(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return MUFFLE_SHM_RING_CAPACITY - ch_available_read(&handle->mem->mic);
}

size_t mf_shm_write(MuffleShmHandle *handle, const float *src, size_t count) {
    if (!handle || !handle->mem) return 0;
    return ch_write(&handle->mem->mic, src, count);
}

size_t mf_shm_read(MuffleShmHandle *handle, float *dst, size_t count) {
    if (!handle || !handle->mem) return 0;
    return ch_read(&handle->mem->mic, dst, count);
}

size_t mf_shm_discard(MuffleShmHandle *handle, size_t count) {
    if (!handle || !handle->mem) return 0;
    return ch_discard(&handle->mem->mic, count);
}

/* ---- Speaker Channel Public API ---- */

void mf_shm_spk_set_client_active(MuffleShmHandle *handle, uint32_t active_clients) {
    if (!handle || !handle->mem) return;
    atomic_store_explicit(&handle->mem->spk.client_active, active_clients, memory_order_release);
}

uint32_t mf_shm_spk_get_client_active(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return atomic_load_explicit(&handle->mem->spk.client_active, memory_order_acquire);
}

void mf_shm_spk_set_app_active(MuffleShmHandle *handle, bool active) {
    if (!handle || !handle->mem) return;
    atomic_store_explicit(&handle->mem->spk.app_active, active ? 1u : 0u, memory_order_release);
}

bool mf_shm_spk_is_app_active(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return false;
    return atomic_load_explicit(&handle->mem->spk.app_active, memory_order_acquire) != 0u;
}

void mf_shm_spk_update_heartbeat(MuffleShmHandle *handle, uint64_t now_ns) {
    if (!handle || !handle->mem) return;
    atomic_store_explicit(&handle->mem->spk.heartbeat_ns, now_ns, memory_order_release);
}

uint64_t mf_shm_spk_get_heartbeat(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return atomic_load_explicit(&handle->mem->spk.heartbeat_ns, memory_order_acquire);
}

void mf_shm_spk_reset_ring(MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return;
    ch_reset_ring(&handle->mem->spk);
}

size_t mf_shm_spk_available_read(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return ch_available_read(&handle->mem->spk);
}

size_t mf_shm_spk_available_write(const MuffleShmHandle *handle) {
    if (!handle || !handle->mem) return 0;
    return MUFFLE_SHM_RING_CAPACITY - ch_available_read(&handle->mem->spk);
}

size_t mf_shm_spk_write(MuffleShmHandle *handle, const float *src, size_t count) {
    if (!handle || !handle->mem) return 0;
    return ch_write(&handle->mem->spk, src, count);
}

size_t mf_shm_spk_read(MuffleShmHandle *handle, float *dst, size_t count) {
    if (!handle || !handle->mem) return 0;
    return ch_read(&handle->mem->spk, dst, count);
}

size_t mf_shm_spk_discard(MuffleShmHandle *handle, size_t count) {
    if (!handle || !handle->mem) return 0;
    return ch_discard(&handle->mem->spk, count);
}

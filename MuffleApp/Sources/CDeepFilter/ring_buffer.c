#include "muffle_bridge.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct MfRingBuffer {
    float *buffer;
    size_t capacity;
    size_t mask;
    _Atomic size_t write_idx;
    _Atomic size_t read_idx;
};

static size_t next_power_of_two(size_t n) {
    size_t p = 1;
    while (p < n) {
        p <<= 1;
    }
    return p;
}

MfRingBuffer *mf_ring_create(size_t min_capacity) {
    if (min_capacity < 64) {
        min_capacity = 64;
    }
    size_t cap = next_power_of_two(min_capacity);
    MfRingBuffer *rb = (MfRingBuffer *)calloc(1, sizeof(MfRingBuffer));
    if (!rb) return NULL;

    rb->buffer = (float *)calloc(cap, sizeof(float));
    if (!rb->buffer) {
        free(rb);
        return NULL;
    }
    rb->capacity = cap;
    rb->mask = cap - 1;
    atomic_init(&rb->write_idx, 0);
    atomic_init(&rb->read_idx, 0);
    return rb;
}

void mf_ring_destroy(MfRingBuffer *rb) {
    if (!rb) return;
    free(rb->buffer);
    free(rb);
}

void mf_ring_reset(MfRingBuffer *rb) {
    if (!rb) return;
    atomic_store_explicit(&rb->write_idx, 0, memory_order_relaxed);
    atomic_store_explicit(&rb->read_idx, 0, memory_order_relaxed);
}

size_t mf_ring_available_read(const MfRingBuffer *rb) {
    if (!rb) return 0;
    size_t w = atomic_load_explicit(&rb->write_idx, memory_order_acquire);
    size_t r = atomic_load_explicit(&rb->read_idx, memory_order_relaxed);
    return w - r;
}

size_t mf_ring_available_write(const MfRingBuffer *rb) {
    if (!rb) return 0;
    size_t w = atomic_load_explicit(&rb->write_idx, memory_order_relaxed);
    size_t r = atomic_load_explicit(&rb->read_idx, memory_order_acquire);
    return rb->capacity - (w - r);
}

size_t mf_ring_write(MfRingBuffer *rb, const float *src, size_t count) {
    if (!rb || !src || count == 0) return 0;
    size_t w = atomic_load_explicit(&rb->write_idx, memory_order_relaxed);
    size_t r = atomic_load_explicit(&rb->read_idx, memory_order_acquire);
    size_t avail = rb->capacity - (w - r);
    size_t to_write = count < avail ? count : avail;
    if (to_write == 0) return 0;

    size_t pos = w & rb->mask;
    size_t first = rb->capacity - pos;
    if (first > to_write) first = to_write;
    memcpy(rb->buffer + pos, src, first * sizeof(float));

    size_t second = to_write - first;
    if (second > 0) {
        memcpy(rb->buffer, src + first, second * sizeof(float));
    }

    atomic_store_explicit(&rb->write_idx, w + to_write, memory_order_release);
    return to_write;
}

size_t mf_ring_read(MfRingBuffer *rb, float *dst, size_t count) {
    if (!rb || !dst || count == 0) return 0;
    size_t w = atomic_load_explicit(&rb->write_idx, memory_order_acquire);
    size_t r = atomic_load_explicit(&rb->read_idx, memory_order_relaxed);
    size_t avail = w - r;
    size_t to_read = count < avail ? count : avail;
    if (to_read == 0) return 0;

    size_t pos = r & rb->mask;
    size_t first = rb->capacity - pos;
    if (first > to_read) first = to_read;
    memcpy(dst, rb->buffer + pos, first * sizeof(float));

    size_t second = to_read - first;
    if (second > 0) {
        memcpy(dst + first, rb->buffer, second * sizeof(float));
    }

    atomic_store_explicit(&rb->read_idx, r + to_read, memory_order_release);
    return to_read;
}

size_t mf_ring_discard(MfRingBuffer *rb, size_t count) {
    if (!rb || count == 0) return 0;
    size_t w = atomic_load_explicit(&rb->write_idx, memory_order_acquire);
    size_t r = atomic_load_explicit(&rb->read_idx, memory_order_relaxed);
    size_t avail = w - r;
    size_t to_drop = count < avail ? count : avail;
    atomic_store_explicit(&rb->read_idx, r + to_drop, memory_order_release);
    return to_drop;
}

#pragma once
#include "MicAudio.h"
#include <stdatomic.h>
#include <stdbool.h>
#include <string.h>
#include <math.h>

// Non-real-time writers are serialized by the driver. The single engine input
// callback is the only reader. The producer never moves tail or overwrites
// unpublished storage. Offline and flush requests never wait on the IO thread.
enum { Capacity = 16384, Mask = Capacity - 1, Prime = 1920, MaxLag = 5760 };
_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2, "lock-free positions required");

typedef struct {
    float pcm[Capacity];
    _Atomic uint64_t head, tail, discardBefore;
    _Atomic unsigned epoch;
    // Everything below belongs to the input IO thread.
    unsigned observedEpoch;
    bool primed;
    double phase, fill;
} VMQueue;

static inline void flush(VMQueue *q) {
    atomic_store(&q->discardBefore, atomic_load(&q->head));
    atomic_fetch_add(&q->epoch, 1);
}

static inline void push(VMQueue *q, const UInt8 *bytes, size_t count) {
    uint64_t head = atomic_load_explicit(&q->head, memory_order_relaxed);
    uint64_t tail = atomic_load_explicit(&q->tail, memory_order_acquire);
    if (count > Capacity - (head - tail)) {
        flush(q);
        return;
    }
    for (size_t i = 0; i < count; ++i) {
        float value;
        memcpy(&value, bytes + i * sizeof(float), sizeof(float));
        q->pcm[(head + i) & Mask] = isfinite(value) ? fmaxf(-1.f, fminf(1.f, value)) : 0.f;
    }
    atomic_store_explicit(&q->head, head + count, memory_order_release);
}

static inline void pull(VMQueue *q, float *out, UInt32 n) {
    unsigned epoch = atomic_load_explicit(&q->epoch, memory_order_acquire);
    uint64_t pos = atomic_load_explicit(&q->tail, memory_order_relaxed);
    if (epoch != q->observedEpoch) {
        q->observedEpoch = epoch;
        q->primed = false;
        // A newer flush can race with a prior in-flight render. Never move
        // tail backwards into storage already released to the producer.
        uint64_t boundary = atomic_load(&q->discardBefore);
        if (pos < boundary) pos = boundary;
    }
    uint64_t end = atomic_load_explicit(&q->head, memory_order_acquire);
    uint64_t available = end - pos;
    if (available > MaxLag + n) {
        pos = end - Prime - n;
        available = end - pos;
        q->primed = false;
    }
    if (!q->primed && available >= Prime && available > n) {
        q->primed = true;
        q->phase = 0;
        q->fill = Prime;
    }
    UInt32 i = 0;
    if (q->primed) {
        // Smooth the radio and Mac clock difference without periodically deleting
        // whole speech frames. Hard re-prime is reserved for a genuine underrun.
        q->fill += ((double)available - n * .5 - q->fill) * .015;
        double step = 1.0 + fmax(-.002, fmin(.002, (q->fill - Prime) / (VM_RATE * 5.0)));
        while (i < n && pos + 1 < end) {
            const float a = q->pcm[pos & Mask], b = q->pcm[(pos + 1) & Mask];
            out[i++] = a + (b - a) * (float)q->phase;
            q->phase += step;
            unsigned skip = (unsigned)q->phase;
            q->phase -= skip;
            pos += skip;
        }
    }
    if (i < n) {
        memset(out + i, 0, (n - i) * sizeof(float));
        q->primed = false;
    }
    atomic_store_explicit(&q->tail, pos, memory_order_release);
}

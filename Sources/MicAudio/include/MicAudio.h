#pragma once
#include <stdint.h>
#include <stddef.h>

// A packet begins with a mach_absolute_time timestamp captured at ingress.
// A header alone discards all buffered audio for the current source.
#define VM_DRIVER_VERSION "2.1.0"
#define VM_DEVICE_NAME "听写麦克风"
#define VM_DEVICE_UID "local.dji-vibe-mic.input.v2"
enum {
    VM_PCM = 0x70636d32,
    VM_VERSION = 0x766d7672,
    VM_RATE = 48000,
    VM_SAMPLES = 240,
    VM_BYTES = 111,
    VM_MAX_SAMPLES = 3840
};
typedef struct VMCodec VMCodec;
VMCodec *VMCodecCreate(void);
void VMCodecDestroy(VMCodec *codec);
void VMCodecReset(VMCodec *codec);
int VMDecode(VMCodec *codec, const uint8_t *payload, float *output);
int32_t VMDeliver(uint32_t device, uint64_t timestamp, const float *samples, size_t count);

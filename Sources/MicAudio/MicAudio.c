#include "MicAudio.h"
#include <CoreAudio/AudioHardware.h>
#include <lc3.h>
#include <stdlib.h>

struct VMCodec {
    lc3_decoder_t decoder;
    lc3_decoder_mem_48k_t memory;
};

void VMCodecReset(VMCodec *codec) {
    codec->decoder = lc3_setup_decoder(5000, VM_RATE, 0, &codec->memory);
}

VMCodec *VMCodecCreate(void) {
    VMCodec *value = calloc(1, sizeof(*value));
    if (!value) return NULL;
    VMCodecReset(value);
    if (!value->decoder) {
        free(value);
        return NULL;
    }
    return value;
}

void VMCodecDestroy(VMCodec *codec) {
    free(codec);
}

int VMDecode(VMCodec *codec, const uint8_t *payload, float *output) {
    return lc3_decode(codec->decoder, payload, payload ? VM_BYTES : 0, LC3_PCM_FORMAT_FLOAT, output, 1);
}

int32_t VMDeliver(uint32_t device, uint64_t timestamp, const float *samples, size_t count) {
    if (count > VM_MAX_SAMPLES || (count && !samples)) return kAudioHardwareBadPropertySizeError;
    const AudioObjectPropertyAddress address = {VM_PCM, kAudioObjectPropertyScopeGlobal,
                                                kAudioObjectPropertyElementMain};
    CFMutableDataRef data = CFDataCreateMutable(NULL, sizeof(timestamp) + count * sizeof(float));
    if (!data) return kAudioHardwareUnspecifiedError;
    CFDataAppendBytes(data, (const UInt8 *)&timestamp, sizeof(timestamp));
    if (count) CFDataAppendBytes(data, (const UInt8 *)samples, count * sizeof(float));
    OSStatus result = AudioObjectSetPropertyData(device, &address, 0, NULL, sizeof(data), &data);
    CFRelease(data);
    return result;
}

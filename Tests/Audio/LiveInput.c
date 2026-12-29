// Integration test for the *loaded* Core Audio device. Never fall back to a
// default input. No audio is stored or played. Only synthetic, signed DC
// levels are written, and only to a checked, previously idle virtual input.
#include "MicAudio.h"
#include <CoreAudio/AudioHardware.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <spawn.h>
#include <sys/wait.h>
extern char **environ;
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define REQUIRE(condition, description)                                                                           \
    do {                                                                                                          \
        if (!(condition)) {                                                                                       \
            fprintf(stderr, "FAIL: %s\n", (description));                                                         \
            exit(1);                                                                                              \
        }                                                                                                         \
    } while (0)
static AudioObjectID device;
static _Atomic unsigned positive, negative, frames, unexpected;
static _Atomic uint64_t first;
static AudioObjectPropertyAddress key(UInt32 selector) {
    return (AudioObjectPropertyAddress){selector, kAudioObjectPropertyScopeGlobal,
                                        kAudioObjectPropertyElementMain};
}
static void get(AudioObjectID object, UInt32 selector, UInt32 n, void *result) {
    AudioObjectPropertyAddress address = key(selector);
    UInt32 size = n;
    REQUIRE(AudioObjectGetPropertyData(object, &address, 0, NULL, &size, result) == noErr && size == n,
            "Core Audio property query");
}
static void waitRunning(int running) {
    for (unsigned i = 0; i < 150; ++i) {
        UInt32 active = 0;
        get(device, kAudioDevicePropertyDeviceIsRunningSomewhere, sizeof(active), &active);
        if (!!active == running) return;
        usleep(20000);
    }
    REQUIRE(0, running ? "No active IO client" : "Device still in use, close all clients and retry");
}
static OSStatus receive(AudioObjectID id, const AudioTimeStamp *now, const AudioBufferList *input,
                        const AudioTimeStamp *stamp, AudioBufferList *out, const AudioTimeStamp *outStamp,
                        void *data) {
    if (id != device || !input || input->mNumberBuffers != 1) {
        atomic_fetch_add(&unexpected, 1);
        return noErr;
    }
    const AudioBuffer *buffer = &input->mBuffers[0];
    const float *samples = buffer->mData;
    if (!samples || buffer->mNumberChannels != 1) {
        atomic_fetch_add(&unexpected, 1);
        return noErr;
    }
    unsigned plus = 0, minus = 0, other = 0;
    unsigned count = buffer->mDataByteSize / sizeof(float);
    for (unsigned i = 0; i < count; ++i) {
        float level = samples[i];
        if (level > .01f) plus++;
        if (level < -.01f) minus++;
        if (!isfinite(level) || fabsf(level) > .127f) other++;
    }
    if ((plus || minus) && !atomic_load(&first)) atomic_store(&first, mach_absolute_time());
    atomic_fetch_add(&positive, plus);
    atomic_fetch_add(&negative, minus);
    atomic_fetch_add(&unexpected, other);
    atomic_fetch_add(&frames, count);
    return noErr;
}
static void block(float level, uint64_t time) {
    float samples[480];
    for (int i = 0; i < 480; ++i)
        samples[i] = level;
    int32_t result = VMDeliver(device, time, samples, 480);
    if (result) fprintf(stderr, "PCM write OSStatus: %d\n", result);
    REQUIRE(!result, "PCM write");
}
int main(int argc, char **argv) {
    const int peer = argc == 2 && !strcmp(argv[1], "--lease-test");
    if (argc > 2 || (argc == 2 && !peer && (atoi(argv[1]) < 1 || atoi(argv[1]) > 180))) {
        fprintf(stderr, "usage: %s [seconds to hold a read-only client]\n", argv[0]);
        return 2;
    }
    CFStringRef uid = CFSTR(VM_DEVICE_UID);
    UInt32 n = sizeof(device);
    AudioObjectPropertyAddress translate = key(kAudioHardwarePropertyTranslateUIDToDevice);
    REQUIRE(!AudioObjectGetPropertyData(kAudioObjectSystemObject, &translate, sizeof(uid), &uid, &n, &device) &&
                device && n == sizeof(device),
            "Virtual input unavailable");
    CFStringRef name = NULL;
    get(device, kAudioDevicePropertyDeviceUID, sizeof(name), &name);
    REQUIRE(name && CFEqual(name, uid), "Wrong device UID");
    CFRelease(name);
    UInt32 kind = 0;
    get(device, kAudioDevicePropertyTransportType, sizeof(kind), &kind);
    REQUIRE(kind == kAudioDeviceTransportTypeVirtual, "Not a virtual input");
    if (peer) {
        // A concurrent producer must not be able to clear another writer's queue.
        return VMDeliver(device, mach_absolute_time(), NULL, 0) == kAudioHardwareIllegalOperationError ? 0 : 1;
    }
    if (argc == 1) waitRunning(0);
    AudioDeviceIOProcID proc = NULL;
    REQUIRE(!AudioDeviceCreateIOProcID(device, receive, NULL, &proc), "Could not create IO procedure");
    if (argc == 2) {
        REQUIRE(!AudioDeviceStart(device, proc), "Open virtual device");
        waitRunning(1);
        puts("Reading virtual input");
        fflush(stdout);
        sleep(atoi(argv[1]));
        REQUIRE(!AudioDeviceStop(device, proc) && !AudioDeviceDestroyIOProcID(device, proc), "Close");
        REQUIRE(atomic_load(&frames) > 0, "No callbacks");
        puts("Closed virtual input");
        return 0;
    }
    uint64_t old = mach_absolute_time();
    for (unsigned session = 0; session < 2; ++session) {
        atomic_store(&frames, 0);
        atomic_store(&positive, 0);
        atomic_store(&negative, 0);
        atomic_store(&first, 0);
        REQUIRE(!AudioDeviceStart(device, proc), "Start virtual input");
        waitRunning(1);
        for (int i = 0; i < 9; ++i)
            block(.125f, old);
        usleep(230000);
        REQUIRE(atomic_load(&frames) > 0 && !atomic_load(&positive) && !atomic_load(&negative),
                "Pre-roll or missing callbacks");
        uint64_t start = mach_absolute_time();
        for (int i = 0; i < 40; ++i) {
            block(session ? -.125f : .125f, mach_absolute_time());
            usleep(9700);
        }
        uint64_t heard = atomic_load(&first);
        REQUIRE(heard >= start,
                "No signal read from the virtual input. Check macOS microphone permission for this test client.");
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        double delay = (heard - start) * (double)tb.numer / tb.denom / 1.0e6;
        printf("Session %u: first synthetic samples in %.1f ms. Positive: %u. Negative: %u.\n", session + 1, delay,
               atomic_load(&positive), atomic_load(&negative));
        REQUIRE(session ? (atomic_load(&negative) > 9000 && !atomic_load(&positive))
                        : (atomic_load(&positive) > 9000 && !atomic_load(&negative)),
                "Contaminated stream");
        if (!session) {
            pid_t process;
            int result;
            char *arguments[] = {argv[0], "--lease-test", NULL};
            REQUIRE(!posix_spawn(&process, argv[0], NULL, NULL, arguments, environ), "Launch second writer test");
            REQUIRE(waitpid(process, &result, 0) == process && WIFEXITED(result) && WEXITSTATUS(result) == 0,
                    "A second writer was not rejected");
            puts("PASS: independent writer rejected by the loaded driver");
        }
        old = mach_absolute_time();
        REQUIRE(!AudioDeviceStop(device, proc), "Stop virtual input");
        waitRunning(0);
    }
    REQUIRE(!AudioDeviceDestroyIOProcID(device, proc), "Destroy procedure");
    REQUIRE(!atomic_load(&unexpected), "Unexpected data or stream format");
    puts("PASS: virtual IO, fresh audio, stale packets rejected, released on last close");
    return 0;
}

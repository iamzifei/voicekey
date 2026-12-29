// A read-only integration check. It observes three route IDs and never starts
// IO, enumerates microphone names, records samples or restores a preference.
#include <CoreAudio/AudioHardware.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static AudioObjectPropertyAddress routes[] = {
    {kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain},
    {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain},
    {kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioObjectPropertyScopeGlobal,
     kAudioObjectPropertyElementMain}};
static _Atomic unsigned notifications[3];
static OSStatus changed(AudioObjectID id, UInt32 count, const AudioObjectPropertyAddress *properties,
                        void *context) {
    (void)id;
    (void)count;
    (void)properties;
    atomic_fetch_add((_Atomic unsigned *)context, 1);
    return noErr;
}

int main(int argc, char **argv) {
    const int seconds = argc == 2 ? atoi(argv[1]) : 15;
    if (argc > 2 || seconds < 1 || seconds > 3600) {
        fprintf(stderr, "usage: %s [seconds 1-3600]\n", argv[0]);
        return 2;
    }
    AudioObjectID initial[3] = {0};
    const char *labels[] = {"input", "output", "system sounds"};
    int result = 0;
    for (int k = 0; k < 3; k++) {
        if (AudioObjectAddPropertyListener(kAudioObjectSystemObject, &routes[k], changed, &notifications[k])) {
            fprintf(stderr, "Cannot observe %s\n", labels[k]);
            return 2;
        }
    }
    printf("Watching default input, output and system sounds for %d seconds. No IO.\n", seconds);
    fflush(stdout);
    for (int tick = 0; tick <= seconds * 20; tick++) {
        if (tick) usleep(50000);
        for (int k = 0; k < 3; k++) {
            AudioObjectID current = kAudioObjectUnknown;
            UInt32 bytes = sizeof(current);
            if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &routes[k], 0, NULL, &bytes, &current) ||
                bytes != sizeof(current) || current == kAudioObjectUnknown) {
                fprintf(stderr, "Cannot identify %s\n", labels[k]);
                return 2;
            }
            if (!tick) initial[k] = current;
            if (current != initial[k]) result = 1;
        }
    }
    for (int k = 0; k < 3; k++) {
        AudioObjectRemovePropertyListener(kAudioObjectSystemObject, &routes[k], changed, &notifications[k]);
        unsigned events = atomic_load(&notifications[k]);
        printf("%s: %u notifications\n", labels[k], events);
        if (events) result = 1;
    }
    puts(result ? "Check observed route or device changes" : "PASS: all three routes were unchanged");
    return result;
}

// Host the *built bundle* through CFPlugIn, without installing it or touching
// any real audio route. The test stimulus is a generated 1 kHz sine.
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CFPlugInCOM.h>
#include <assert.h>
#include <stdio.h>
#include <math.h>
#include <unistd.h>
#include <pthread.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <string.h>
#include "MicAudio.h"

static AudioServerPlugInDriverRef driver;
static AudioObjectID device, stream;
static AudioObjectPropertyAddress property(AudioObjectPropertySelector s) {
    return (AudioObjectPropertyAddress){s, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
}
static void readProperty(UInt32 object, UInt32 key, void *out, UInt32 expected) {
    AudioObjectPropertyAddress a = property(key);
    UInt32 size = 0;
    assert((*driver)->HasProperty(driver, object, getpid(), &a));
    assert(!(*driver)->GetPropertyDataSize(driver, object, getpid(), &a, 0, NULL, &size));
    assert(size == expected);
    assert(!(*driver)->GetPropertyData(driver, object, getpid(), &a, 0, NULL, expected, &size, out));
    assert(size == expected);
    assert((*driver)->GetPropertyData(driver, object, getpid(), &a, 0, NULL, 1, &size, out) ==
           kAudioHardwareBadPropertySizeError);
}
static OSStatus sendAs(const void *bytes, int n, uint64_t stamp, pid_t sender) {
    CFMutableDataRef data = CFDataCreateMutable(NULL, sizeof(stamp) + n);
    CFDataAppendBytes(data, (const UInt8 *)&stamp, sizeof(stamp));
    if (n) CFDataAppendBytes(data, bytes, n);
    AudioObjectPropertyAddress a = property(VM_PCM);
    OSStatus result = (*driver)->SetPropertyData(driver, device, sender, &a, 0, NULL, sizeof(data), &data);
    CFRelease(data);
    return result;
}
static OSStatus sendAt(const void *bytes, int n, uint64_t stamp) {
    return sendAs(bytes, n, stamp, getpid());
}
static OSStatus sendData(const void *bytes, int n) {
    return sendAt(bytes, n, mach_absolute_time());
}
static void checkDeviceIsolation(void) {
    CFStringRef name;
    readProperty(device, kAudioObjectPropertyName, &name, sizeof(name));
    assert(CFEqual(name, CFSTR(VM_DEVICE_NAME)));
    CFRelease(name);
    UInt32 field;
    readProperty(device, kAudioDevicePropertyIsHidden, &field, sizeof(field));
    assert(field == 0);
    readProperty(device, kAudioDevicePropertyTransportType, &field, sizeof(field));
    assert(field == kAudioDeviceTransportTypeVirtual);
    const UInt32 keys[] = {kAudioDevicePropertyDeviceCanBeDefaultDevice,
                           kAudioDevicePropertyDeviceCanBeDefaultSystemDevice};
    const UInt32 scopes[] = {kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput,
                             kAudioObjectPropertyScopeGlobal};
    for (int k = 0; k < 2; k++)
        for (int s = 0; s < 3; s++) {
            AudioObjectPropertyAddress a = property(keys[k]);
            a.mScope = scopes[s];
            UInt32 size;
            Boolean writable = true;
            assert(!(*driver)->IsPropertySettable(driver, device, getpid(), &a, &writable) && !writable);
            field = 1;
            assert(
                !(*driver)->GetPropertyData(driver, device, getpid(), &a, 0, NULL, sizeof(field), &size, &field));
            assert(size == sizeof(field) && !field);
        }
}
static void consume(float *out, int count) {
    AudioServerPlugInIOCycleInfo info = {0};
    assert(!(*driver)->DoIOOperation(driver, device, stream, 1, kAudioServerPlugInIOOperationReadInput, count,
                                     &info, out, NULL));
}
static void verifySilence(void) {
    float buffer[512];
    for (int i = 0; i < 512; ++i)
        buffer[i] = 1;
    consume(buffer, 512);
    for (int i = 0; i < 512; ++i)
        assert(buffer[i] == 0);
}

static void checkRepeatedReads(void) {
    assert(!(*driver)->StartIO(driver, device, 1));
    assert(!(*driver)->StartIO(driver, device, 2));
    float ramp[3072], a[512], b[512];
    for (int i = 0; i < 3072; ++i)
        ramp[i] = (float)i / 4096;
    assert(!sendData(ramp, sizeof(ramp)));
    AudioServerPlugInIOCycleInfo cycle = {.mInputTime = {.mFlags = kAudioTimeStampSampleTimeValid}};
    for (int i = 0; i < 4; ++i) {
        cycle.mInputTime.mSampleTime = i * 512;
        assert(!(*driver)->DoIOOperation(driver, device, stream, 1, kAudioServerPlugInIOOperationReadInput, 512,
                                         &cycle, a, NULL));
        assert(!(*driver)->DoIOOperation(driver, device, stream, 2, kAudioServerPlugInIOOperationReadInput, 512,
                                         &cycle, b, NULL));
        assert(memcmp(a, b, sizeof(a)) == 0);
        assert(fabs(a[0] - ramp[i * 512]) < .001);
    }
    assert(!sendData(NULL, 0));
    assert(!(*driver)->DoIOOperation(driver, device, stream, 2, kAudioServerPlugInIOOperationReadInput, 512,
                                     &cycle, b, NULL));
    for (int i = 0; i < 512; ++i)
        assert(b[i] == 0);
    assert(!(*driver)->StopIO(driver, device, 2));
    assert(!(*driver)->StopIO(driver, device, 1));
}

static atomic_bool done;
static void *producerThread(void *ctx) {
    (void)ctx;
    float block[480];
    for (int i = 0; i < 480; i++)
        block[i] = .25f;
    for (int i = 0; i < 12000; i++) {
        if (i % 47 == 0) assert(!sendData(NULL, 0));
        assert(!sendData(block, sizeof(block)));
    }
    atomic_store(&done, true);
    return NULL;
}

static void checkConcurrency(void) {
    assert(!(*driver)->StartIO(driver, device, 1));
    float block[128];
    pthread_t thread;
    assert(pthread_create(&thread, NULL, producerThread, NULL) == 0);
    do {
        consume(block, 128);
        for (int i = 0; i < 128; ++i)
            assert(block[i] == 0 || block[i] == .25f);
    } while (!atomic_load(&done));
    assert(!pthread_join(thread, NULL));
    assert(!(*driver)->StopIO(driver, device, 1));
    verifySilence();
}

static void simulate(int block, double drift) {
    assert(!(*driver)->StartIO(driver, device, 1));
    int total = 0, muted = 0, produced = 0;
    double energy = 0;
    float read[4096], sine[1200];
    // Radio bursts of 25 ms with deterministic +/- 4 ms scheduling jitter.
    for (int time = 0; time < VM_RATE * 120; time += block) {
        int jitter = (int)(180 * sin(produced * 0.00113));
        while (produced < (time * drift + jitter)) {
            for (int i = 0; i < 1200; ++i)
                sine[i] = 0.4 * sin(2.0 * 3.141592653589793 / 48.0 * (produced + i));
            assert(!sendData(sine, sizeof(sine)));
            produced += 1200;
            jitter = (int)(180 * sin(produced * 0.00113));
        }
        consume(read, block);
        if (time < VM_RATE) continue;
        double strength = 0;
        for (int i = 0; i < block; i++) {
            assert(isfinite(read[i]) && fabsf(read[i]) <= 1);
            strength += read[i] * read[i];
        }
        if (strength < block * .02) ++muted;
        energy += strength;
        total += block;
    }
    printf("block=%4d clock=%+.0f ppm RMS=%.4f silent=%d\n", block, (drift - 1) * 1e6, sqrt(energy / total),
           muted);
    assert(muted == 0 && fabs(sqrt(energy / total) - .28284) < .002);
    assert(!(*driver)->StopIO(driver, device, 1));
}

int main(int argc, char **argv) {
    assert(argc == 2);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[1], strlen(argv[1]), true);
    CFPlugInRef plugin = CFPlugInCreate(NULL, url);
    assert(plugin);
    CFArrayRef factories = CFPlugInFindFactoriesForPlugInTypeInPlugIn(kAudioServerPlugInTypeUUID, plugin);
    assert(factories && CFArrayGetCount(factories) == 1);
    IUnknownVTbl **object =
        CFPlugInInstanceCreate(NULL, CFArrayGetValueAtIndex(factories, 0), kAudioServerPlugInTypeUUID);
    assert(object);
    assert(!(*object)->QueryInterface(object, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID),
                                      (LPVOID *)&driver));
    (*object)->Release(object);
    AudioServerPlugInHostInterface host = {0};
    assert(!(*driver)->Initialize(driver, &host));

    readProperty(kAudioObjectPlugInObject, kAudioPlugInPropertyDeviceList, &device, sizeof(device));
    checkDeviceIsolation();
    CFStringRef uid;
    readProperty(device, kAudioDevicePropertyDeviceUID, &uid, sizeof(uid));
    assert(CFEqual(uid, CFSTR(VM_DEVICE_UID)));
    CFRelease(uid);
    readProperty(device, kAudioDevicePropertyStreams, &stream, sizeof(stream));
    AudioStreamBasicDescription format;
    readProperty(stream, kAudioStreamPropertyVirtualFormat, &format, sizeof(format));
    assert(format.mSampleRate == VM_RATE && format.mChannelsPerFrame == 1 && format.mBytesPerFrame == 4);
    AudioObjectPropertyAddress output = property(kAudioDevicePropertyStreams);
    output.mScope = kAudioObjectPropertyScopeOutput;
    UInt32 size = 99;
    assert(!(*driver)->GetPropertyDataSize(driver, device, getpid(), &output, 0, NULL, &size) && size == 0);
    AudioObjectPropertyAddress owned = property(kAudioObjectPropertyOwnedObjects);
    AudioClassID filter = kAudioControlClassID;
    assert(!(*driver)->GetPropertyDataSize(driver, device, getpid(), &owned, sizeof(filter), &filter, &size) &&
           size == 0);
    filter = kAudioStreamClassID;
    assert(!(*driver)->GetPropertyDataSize(driver, device, getpid(), &owned, sizeof(filter), &filter, &size) &&
           size == sizeof(AudioObjectID));
    AudioServerPlugInCustomPropertyInfo info[2];
    readProperty(device, kAudioObjectPropertyCustomPropertyInfoList, &info, sizeof(info));
    assert(info[0].mSelector == VM_PCM && info[1].mSelector == VM_VERSION &&
           info[0].mPropertyDataType == kAudioServerPlugInCustomPropertyDataTypeCFPropertyList);
    CFStringRef version;
    readProperty(device, VM_VERSION, &version, sizeof(version));
    assert(CFEqual(version, CFSTR(VM_DRIVER_VERSION)));
    CFRelease(version);
    float pcm[VM_MAX_SAMPLES + 1] = {0};
    assert(sendData(pcm, 3) == kAudioHardwareBadPropertySizeError);
    assert(sendData(pcm, sizeof(pcm)) == kAudioHardwareBadPropertySizeError);
    for (int i = 0; i < VM_MAX_SAMPLES; ++i)
        pcm[i] = .5f;
    assert(!sendData(pcm, 2048 * sizeof(float))); // No active reader. Must be discarded.
    uint64_t stale = mach_absolute_time();
    usleep(100);
    assert(!(*driver)->StartIO(driver, device, 1));
    double sample;
    UInt64 clock, seed;
    assert(!(*driver)->GetZeroTimeStamp(driver, device, 1, &sample, &clock, &seed));
    assert(clock && seed && sample >= 0);
    assert(!sendAt(pcm, 2048 * sizeof(float), stale));
    assert(!sendAt(pcm, 2048 * sizeof(float), UINT64_MAX));
    verifySilence();
    assert(!sendData(pcm, 2048 * sizeof(float)));
    // A second process cannot inject or clear in-flight samples.
    assert(sendAs(NULL, 0, mach_absolute_time(), getpid() + 1) == kAudioHardwareIllegalOperationError);
    assert(sendAs(pcm, 2048 * sizeof(float), mach_absolute_time(), 0) == kAudioHardwareIllegalOperationError);
    assert(sendAs(pcm, 2048 * sizeof(float), mach_absolute_time(), getpid() + 1) ==
           kAudioHardwareIllegalOperationError);
    CFDataRef result;
    readProperty(device, VM_PCM, &result, sizeof(result));
    assert(CFDataGetLength(result) == 0); // HAL properties must never reveal speech.
    CFRelease(result);
    float heard[512];
    AudioServerPlugInIOCycleInfo cycle = {0};
    assert((*driver)->DoIOOperation(driver, device, stream, 1, kAudioServerPlugInIOOperationReadInput, UINT32_MAX,
                                    &cycle, heard, NULL) == kAudioHardwareBadPropertySizeError);
    assert((*driver)->GetZeroTimeStamp(driver, stream, 1, &sample, &clock, &seed) ==
           kAudioHardwareIllegalOperationError);
    consume(heard, 512);
    assert(heard[0] == .5 && heard[511] == .5);
    stale = mach_absolute_time();
    usleep(100);
    assert(!sendData(NULL, 0));
    assert(!sendAt(pcm, 2048 * sizeof(float), stale));
    verifySilence();
    assert(!sendData(pcm, 2048 * sizeof(float)));
    assert(!(*driver)->StopIO(driver, device, 1));
    assert(!(*driver)->StartIO(driver, device, 1));
    verifySilence();
    assert(!(*driver)->StopIO(driver, device, 1));
    assert(!(*driver)->StartIO(driver, device, 1));
    assert(!(*driver)->StartIO(driver, device, 2));
    assert(!(*driver)->StopIO(driver, device, 1));
    pcm[0] = NAN;
    pcm[1] = INFINITY;
    pcm[2] = 5;
    pcm[3] = -3;
    assert(!sendData(pcm, 2048 * sizeof(float)));
    consume(heard, 512);
    assert(heard[0] == 0 && fabsf(heard[1]) < .001 && heard[2] > .99 && heard[3] < -.99);
    for (int i = 0; i < 512; i++)
        assert(isfinite(heard[i]) && fabsf(heard[i]) <= 1);
    assert(!(*driver)->StopIO(driver, device, 2));
    verifySilence();
    checkRepeatedReads();
    checkConcurrency();
    for (int block = 128; block <= 4096; block *= 2) {
        simulate(block, .9998);
        simulate(block, 1.0002);
    }
    (*driver)->Release(driver);
    CFRelease(factories);
    CFRelease(plugin);
    CFRelease(url);
    puts("PASS: CFPlugIn, HAL contract, input-only, reset, shared reads, concurrent IO, 24 simulated minutes");
}

//
//  CutoutAudio.c
//  Cutout
//
//  The audio driver behind Cutout's virtual devices. It makes loopback devices: whatever an app
//  plays to one can be heard by anything that records from it, which is how Cutout takes sound
//  from an app that was pointed at a "virtual speaker", and how it gives other apps a "virtual
//  microphone".
//
//  Nothing is made until Cutout says so. Cutout sends the list of devices to the driver as a
//  property of the plug-in; the driver keeps the list in the system's own storage so the devices
//  are there again after a restart. With an empty list the driver adds no device at all.
//

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// MARK: Constants

#define kMaxDevices        16
#define kRingFrames        65536                 // a power of two
#define kZeroTimePeriod    16384
#define kChannels          2
#define kBundleID          "com.swondi.cutout.audiodriver"
/// 'ctxc': the list of devices, as a property list.
#define kPropertyConfig    0x63747863
#define kStorageKey        CFSTR("devices")

static const Float64 kRates[] = { 44100, 48000, 88200, 96000 };
#define kRateCount (sizeof(kRates) / sizeof(kRates[0]))

typedef struct {
    pthread_mutex_t lock;
    _Atomic int active;
    AudioObjectID device, inputStream, outputStream;
    char uid[128];
    char name[128];
    Float64 rate;
    float *ring;
    _Atomic uint64_t writtenEnd;
    UInt32 ioClients;
    // Time stamps.
    UInt64 anchorHost;
    UInt64 timeStamps;
    Float64 hostTicksPerFrame;
    UInt64 changeRate;
} Slot;

static Slot gSlots[kMaxDevices];
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static AudioServerPlugInHostRef gHost = NULL;
static AudioObjectID gNextID = 100;
static UInt32 gRefCount = 0;
static Float64 gHostTicksPerSecond = 0;

// MARK: Lookup

static Slot *DeviceFor(AudioObjectID id) {
    for (int i = 0; i < kMaxDevices; i++) {
        if (atomic_load(&gSlots[i].active) && gSlots[i].device == id) return &gSlots[i];
    }
    return NULL;
}

static Slot *StreamOwner(AudioObjectID id, bool *isInput) {
    for (int i = 0; i < kMaxDevices; i++) {
        if (!atomic_load(&gSlots[i].active)) continue;
        if (gSlots[i].inputStream == id) { *isInput = true; return &gSlots[i]; }
        if (gSlots[i].outputStream == id) { *isInput = false; return &gSlots[i]; }
    }
    return NULL;
}

// MARK: Devices

static void Describe(AudioStreamBasicDescription *f, Float64 rate) {
    memset(f, 0, sizeof(*f));
    f->mSampleRate = rate;
    f->mFormatID = kAudioFormatLinearPCM;
    f->mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    f->mBytesPerPacket = sizeof(float) * kChannels;
    f->mFramesPerPacket = 1;
    f->mBytesPerFrame = sizeof(float) * kChannels;
    f->mChannelsPerFrame = kChannels;
    f->mBitsPerChannel = 32;
}

/// Called with gLock held.
static Slot *AddDevice(const char *uid, const char *name) {
    for (int i = 0; i < kMaxDevices; i++) {
        if (!atomic_load(&gSlots[i].active)) {
            Slot *s = &gSlots[i];
            if (!s->ring) s->ring = calloc((size_t)kRingFrames * kChannels, sizeof(float));
            if (!s->ring) return NULL;
            memset(s->ring, 0, (size_t)kRingFrames * kChannels * sizeof(float));
            strlcpy(s->uid, uid, sizeof(s->uid));
            strlcpy(s->name, name, sizeof(s->name));
            s->rate = 48000;
            s->ioClients = 0;
            s->timeStamps = 0;
            s->changeRate = 0;
            atomic_store(&s->writtenEnd, 0);
            s->device = gNextID++;
            s->inputStream = gNextID++;
            s->outputStream = gNextID++;
            atomic_store(&s->active, 1);
            return s;
        }
    }
    return NULL;
}

static void NotifyAsync(AudioObjectID object, AudioObjectPropertySelector selector) {
    if (!gHost) return;
    AudioServerPlugInHostRef host = gHost;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        AudioObjectPropertyAddress address = { selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        host->PropertiesChanged(host, object, 1, &address);
    });
}

/// Makes the devices match a list of { uid, name }. Returns true if the list of devices changed.
static bool ApplyConfig(CFArrayRef list, bool announce) {
    bool listChanged = false;
    pthread_mutex_lock(&gLock);

    // Which uids are wanted.
    CFIndex count = list ? CFArrayGetCount(list) : 0;
    char wantedUIDs[kMaxDevices][128];
    char wantedNames[kMaxDevices][128];
    int wanted = 0;
    for (CFIndex i = 0; i < count && wanted < kMaxDevices; i++) {
        CFDictionaryRef entry = CFArrayGetValueAtIndex(list, i);
        if (!entry || CFGetTypeID(entry) != CFDictionaryGetTypeID()) continue;
        CFStringRef uid = CFDictionaryGetValue(entry, CFSTR("uid"));
        CFStringRef name = CFDictionaryGetValue(entry, CFSTR("name"));
        if (!uid || !name || CFGetTypeID(uid) != CFStringGetTypeID() || CFGetTypeID(name) != CFStringGetTypeID()) continue;
        if (!CFStringGetCString(uid, wantedUIDs[wanted], 128, kCFStringEncodingUTF8)) continue;
        if (!CFStringGetCString(name, wantedNames[wanted], 128, kCFStringEncodingUTF8)) continue;
        if (wantedUIDs[wanted][0] == 0 || wantedNames[wanted][0] == 0) continue;
        wanted++;
    }

    // Remove what is no longer wanted.
    for (int i = 0; i < kMaxDevices; i++) {
        if (!atomic_load(&gSlots[i].active)) continue;
        bool keep = false;
        for (int w = 0; w < wanted; w++) if (strcmp(gSlots[i].uid, wantedUIDs[w]) == 0) keep = true;
        if (!keep) { atomic_store(&gSlots[i].active, 0); listChanged = true; }
    }
    // Add what is new, and rename what changed.
    for (int w = 0; w < wanted; w++) {
        Slot *found = NULL;
        for (int i = 0; i < kMaxDevices; i++) {
            if (atomic_load(&gSlots[i].active) && strcmp(gSlots[i].uid, wantedUIDs[w]) == 0) found = &gSlots[i];
        }
        if (!found) {
            if (AddDevice(wantedUIDs[w], wantedNames[w])) listChanged = true;
        } else if (strcmp(found->name, wantedNames[w]) != 0) {
            strlcpy(found->name, wantedNames[w], sizeof(found->name));
            if (announce) NotifyAsync(found->device, kAudioObjectPropertyName);
        }
    }
    pthread_mutex_unlock(&gLock);
    if (listChanged && announce) NotifyAsync(kAudioObjectPlugInObject, kAudioPlugInPropertyDeviceList);
    return listChanged;
}

// MARK: Reference counting and interface

static HRESULT Driver_QueryInterface(void *driver, REFIID uuid, LPVOID *out);
static ULONG Driver_AddRef(void *driver) { return ++gRefCount; }
static ULONG Driver_Release(void *driver) { return gRefCount > 0 ? --gRefCount : 0; }

static OSStatus Driver_Initialize(AudioServerPlugInDriverRef driver, AudioServerPlugInHostRef host) {
    gHost = host;
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    gHostTicksPerSecond = 1e9 * (Float64)base.denom / (Float64)base.numer;
    for (int i = 0; i < kMaxDevices; i++) pthread_mutex_init(&gSlots[i].lock, NULL);

    // The devices from last time.
    CFPropertyListRef stored = NULL;
    if (host->CopyFromStorage(host, kStorageKey, &stored) == noErr && stored) {
        if (CFGetTypeID(stored) == CFDataGetTypeID()) {
            CFPropertyListRef list = CFPropertyListCreateWithData(kCFAllocatorDefault, stored, kCFPropertyListImmutable, NULL, NULL);
            if (list && CFGetTypeID(list) == CFArrayGetTypeID()) ApplyConfig(list, false);
            if (list) CFRelease(list);
        }
        CFRelease(stored);
    }
    return noErr;
}

static OSStatus Driver_CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef desc, const AudioServerPlugInClientInfo *c, AudioObjectID *out) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus Driver_DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID id) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus Driver_AddDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID id, const AudioServerPlugInClientInfo *c) { return noErr; }
static OSStatus Driver_RemoveDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID id, const AudioServerPlugInClientInfo *c) { return noErr; }

static OSStatus Driver_PerformChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 action, void *info) {
    Slot *s = DeviceFor(id);
    if (!s) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&s->lock);
    s->rate = (Float64)action;
    s->hostTicksPerFrame = gHostTicksPerSecond / s->rate;
    s->timeStamps = 0;
    s->anchorHost = mach_absolute_time();
    atomic_store(&s->writtenEnd, 0);
    pthread_mutex_unlock(&s->lock);
    return noErr;
}
static OSStatus Driver_AbortChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 action, void *info) { return noErr; }

// MARK: Properties

#define RETURN_VALUE(type, value) do { \
    if (outData) { if (inSize < sizeof(type)) return kAudioHardwareBadPropertySizeError; *(type *)outData = (value); } \
    *outSize = sizeof(type); return noErr; } while (0)

static OSStatus ReturnIDs(const AudioObjectID *ids, UInt32 count, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (outData) {
        UInt32 fit = inSize / sizeof(AudioObjectID);
        if (fit > count) fit = count;
        memcpy(outData, ids, fit * sizeof(AudioObjectID));
        *outSize = fit * sizeof(AudioObjectID);
    } else {
        *outSize = count * sizeof(AudioObjectID);
    }
    return noErr;
}

static OSStatus ReturnString(const char *text, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (outData) {
        if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
        *(CFStringRef *)outData = CFStringCreateWithCString(kCFAllocatorDefault, text, kCFStringEncodingUTF8);
    }
    *outSize = sizeof(CFStringRef);
    return noErr;
}

/// Answers Has, Size and Get for every object: with no buffer it reports the size.
static OSStatus Query(AudioObjectID object, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q,
                      UInt32 inSize, UInt32 *outSize, void *outData) {
    // The plug-in itself.
    if (object == kAudioObjectPlugInObject) {
        switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: RETURN_VALUE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: RETURN_VALUE(AudioClassID, kAudioPlugInClassID);
        case kAudioObjectPropertyOwner: RETURN_VALUE(AudioObjectID, kAudioObjectUnknown);
        case kAudioObjectPropertyManufacturer: return ReturnString("Cutout", inSize, outSize, outData);
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList: {
            AudioObjectID ids[kMaxDevices]; UInt32 n = 0;
            for (int i = 0; i < kMaxDevices; i++) if (atomic_load(&gSlots[i].active)) ids[n++] = gSlots[i].device;
            return ReturnIDs(ids, n, inSize, outSize, outData);
        }
        case kAudioPlugInPropertyTranslateUIDToDevice: {
            if (qSize != sizeof(CFStringRef) || !q) return kAudioHardwareBadPropertySizeError;
            AudioObjectID found = kAudioObjectUnknown;
            char uid[128] = {0};
            CFStringGetCString(*(CFStringRef *)q, uid, sizeof(uid), kCFStringEncodingUTF8);
            for (int i = 0; i < kMaxDevices; i++) if (atomic_load(&gSlots[i].active) && strcmp(gSlots[i].uid, uid) == 0) found = gSlots[i].device;
            RETURN_VALUE(AudioObjectID, found);
        }
        case kAudioPlugInPropertyResourceBundle: return ReturnString("", inSize, outSize, outData);
        case kAudioObjectPropertyCustomPropertyInfoList: {
            AudioServerPlugInCustomPropertyInfo info = { kPropertyConfig, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone };
            if (outData) { if (inSize < sizeof(info)) return kAudioHardwareBadPropertySizeError; *(AudioServerPlugInCustomPropertyInfo *)outData = info; }
            *outSize = sizeof(info); return noErr;
        }
        case kPropertyConfig: {
            // The names and ids of the devices as a property list.
            CFMutableArrayRef list = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
            for (int i = 0; i < kMaxDevices; i++) {
                if (!atomic_load(&gSlots[i].active)) continue;
                CFStringRef uid = CFStringCreateWithCString(kCFAllocatorDefault, gSlots[i].uid, kCFStringEncodingUTF8);
                CFStringRef name = CFStringCreateWithCString(kCFAllocatorDefault, gSlots[i].name, kCFStringEncodingUTF8);
                const void *keys[] = { CFSTR("uid"), CFSTR("name") }; const void *values[] = { uid, name };
                CFDictionaryRef entry = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
                CFArrayAppendValue(list, entry);
                CFRelease(entry); CFRelease(uid); CFRelease(name);
            }
            if (outData) { if (inSize < sizeof(CFPropertyListRef)) { CFRelease(list); return kAudioHardwareBadPropertySizeError; } *(CFPropertyListRef *)outData = list; } else CFRelease(list);
            *outSize = sizeof(CFPropertyListRef); return noErr;
        }
        default: return kAudioHardwareUnknownPropertyError;
        }
    }

    // A device.
    Slot *s = DeviceFor(object);
    if (s) {
        switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: RETURN_VALUE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: RETURN_VALUE(AudioClassID, kAudioDeviceClassID);
        case kAudioObjectPropertyOwner: RETURN_VALUE(AudioObjectID, kAudioObjectPlugInObject);
        case kAudioObjectPropertyName: return ReturnString(s->name, inSize, outSize, outData);
        case kAudioObjectPropertyManufacturer: return ReturnString("Cutout", inSize, outSize, outData);
        case kAudioDevicePropertyDeviceUID: return ReturnString(s->uid, inSize, outSize, outData);
        case kAudioDevicePropertyModelUID: return ReturnString("com.swondi.cutout.virtual", inSize, outSize, outData);
        case kAudioDevicePropertyTransportType: RETURN_VALUE(UInt32, kAudioDeviceTransportTypeVirtual);
        case kAudioDevicePropertyRelatedDevices: { AudioObjectID id = s->device; return ReturnIDs(&id, 1, inSize, outSize, outData); }
        case kAudioDevicePropertyClockDomain: RETURN_VALUE(UInt32, 0);
        case kAudioDevicePropertyDeviceIsAlive: RETURN_VALUE(UInt32, 1);
        case kAudioDevicePropertyDeviceIsRunning: RETURN_VALUE(UInt32, s->ioClients > 0 ? 1 : 0);
        case kAudioDevicePropertyDeviceCanBeDefaultDevice: RETURN_VALUE(UInt32, 1);
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: RETURN_VALUE(UInt32, 1);
        case kAudioDevicePropertyLatency: RETURN_VALUE(UInt32, 0);
        case kAudioDevicePropertySafetyOffset: RETURN_VALUE(UInt32, 0);
        case kAudioDevicePropertyIsHidden: RETURN_VALUE(UInt32, 0);
        case kAudioDevicePropertyZeroTimeStampPeriod: RETURN_VALUE(UInt32, kZeroTimePeriod);
        case kAudioDevicePropertyNominalSampleRate: RETURN_VALUE(Float64, s->rate);
        case kAudioDevicePropertyAvailableNominalSampleRates: {
            UInt32 n = (UInt32)kRateCount;
            if (outData) {
                UInt32 fit = inSize / sizeof(AudioValueRange); if (fit > n) fit = n;
                AudioValueRange *r = outData;
                for (UInt32 i = 0; i < fit; i++) { r[i].mMinimum = kRates[i]; r[i].mMaximum = kRates[i]; }
                *outSize = fit * sizeof(AudioValueRange);
            } else *outSize = n * sizeof(AudioValueRange);
            return noErr;
        }
        case kAudioObjectPropertyOwnedObjects:
        case kAudioDevicePropertyStreams: {
            AudioObjectID ids[2]; UInt32 n = 0;
            if (a->mSelector == kAudioObjectPropertyOwnedObjects || a->mScope == kAudioObjectPropertyScopeGlobal || a->mScope == kAudioObjectPropertyScopeInput) ids[n++] = s->inputStream;
            if (a->mSelector == kAudioObjectPropertyOwnedObjects || a->mScope == kAudioObjectPropertyScopeGlobal || a->mScope == kAudioObjectPropertyScopeOutput) ids[n++] = s->outputStream;
            return ReturnIDs(ids, n, inSize, outSize, outData);
        }
        case kAudioObjectPropertyControlList: return ReturnIDs(NULL, 0, inSize, outSize, outData);
        case kAudioDevicePropertyPreferredChannelsForStereo: {
            if (outData) { if (inSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError; ((UInt32 *)outData)[0] = 1; ((UInt32 *)outData)[1] = 2; }
            *outSize = 2 * sizeof(UInt32); return noErr;
        }
        default: return kAudioHardwareUnknownPropertyError;
        }
    }

    // A stream.
    bool isInput = false;
    s = StreamOwner(object, &isInput);
    if (s) {
        switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: RETURN_VALUE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: RETURN_VALUE(AudioClassID, kAudioStreamClassID);
        case kAudioObjectPropertyOwner: RETURN_VALUE(AudioObjectID, s->device);
        case kAudioObjectPropertyOwnedObjects: return ReturnIDs(NULL, 0, inSize, outSize, outData);
        case kAudioStreamPropertyIsActive: RETURN_VALUE(UInt32, 1);
        case kAudioStreamPropertyDirection: RETURN_VALUE(UInt32, isInput ? 1 : 0);
        case kAudioStreamPropertyTerminalType: RETURN_VALUE(UInt32, isInput ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeSpeaker);
        case kAudioStreamPropertyStartingChannel: RETURN_VALUE(UInt32, 1);
        case kAudioStreamPropertyLatency: RETURN_VALUE(UInt32, 0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: {
            AudioStreamBasicDescription f; Describe(&f, s->rate);
            RETURN_VALUE(AudioStreamBasicDescription, f);
        }
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats: {
            UInt32 n = (UInt32)kRateCount;
            if (outData) {
                UInt32 fit = inSize / sizeof(AudioStreamRangedDescription); if (fit > n) fit = n;
                AudioStreamRangedDescription *r = outData;
                for (UInt32 i = 0; i < fit; i++) { Describe(&r[i].mFormat, kRates[i]); r[i].mSampleRateRange.mMinimum = kRates[i]; r[i].mSampleRateRange.mMaximum = kRates[i]; }
                *outSize = fit * sizeof(AudioStreamRangedDescription);
            } else *outSize = n * sizeof(AudioStreamRangedDescription);
            return noErr;
        }
        default: return kAudioHardwareUnknownPropertyError;
        }
    }
    return kAudioHardwareBadObjectError;
}

static Boolean Driver_HasProperty(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *a) {
    UInt32 size = 0;
    return a && Query(object, a, 0, NULL, 0, &size, NULL) == noErr;
}

static OSStatus Driver_IsSettable(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *a, Boolean *out) {
    UInt32 size = 0;
    OSStatus status = Query(object, a, 0, NULL, 0, &size, NULL);
    if (status != noErr) return status;
    *out = (object == kAudioObjectPlugInObject && a->mSelector == kPropertyConfig)
        || a->mSelector == kAudioDevicePropertyNominalSampleRate
        || a->mSelector == kAudioStreamPropertyVirtualFormat
        || a->mSelector == kAudioStreamPropertyPhysicalFormat;
    return noErr;
}

static OSStatus Driver_GetSize(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *a,
                               UInt32 qSize, const void *q, UInt32 *outSize) {
    return Query(object, a, qSize, q, 0, outSize, NULL);
}

static OSStatus Driver_GetData(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *a,
                               UInt32 qSize, const void *q, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (!outData || !outSize) return kAudioHardwareIllegalOperationError;
    return Query(object, a, qSize, q, inSize, outSize, outData);
}

static OSStatus Driver_SetData(AudioServerPlugInDriverRef d, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *a,
                               UInt32 qSize, const void *q, UInt32 inSize, const void *inData) {
    if (object == kAudioObjectPlugInObject && a->mSelector == kPropertyConfig) {
        if (inSize != sizeof(CFPropertyListRef) || !inData) return kAudioHardwareBadPropertySizeError;
        CFPropertyListRef list = *(CFPropertyListRef *)inData;
        if (!list || CFGetTypeID(list) != CFArrayGetTypeID()) return kAudioHardwareIllegalOperationError;
        ApplyConfig(list, true);
        // Kept by the system, so the devices come back by themselves.
        CFDataRef data = CFPropertyListCreateData(kCFAllocatorDefault, list, kCFPropertyListBinaryFormat_v1_0, 0, NULL);
        if (data && gHost) { gHost->WriteToStorage(gHost, kStorageKey, data); }
        if (data) CFRelease(data);
        return noErr;
    }
    Float64 wanted = 0;
    Slot *s = DeviceFor(object);
    if (s && a->mSelector == kAudioDevicePropertyNominalSampleRate) {
        if (inSize != sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        wanted = *(const Float64 *)inData;
    } else {
        bool isInput;
        s = StreamOwner(object, &isInput);
        if (!s) return kAudioHardwareUnknownPropertyError;
        if (a->mSelector != kAudioStreamPropertyVirtualFormat && a->mSelector != kAudioStreamPropertyPhysicalFormat) return kAudioHardwareUnknownPropertyError;
        if (inSize != sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        wanted = ((const AudioStreamBasicDescription *)inData)->mSampleRate;
    }
    bool supported = false;
    for (size_t i = 0; i < kRateCount; i++) if (kRates[i] == wanted) supported = true;
    if (!supported) return kAudioDeviceUnsupportedFormatError;
    if (wanted != s->rate && gHost) gHost->RequestDeviceConfigurationChange(gHost, s->device, (UInt64)wanted, NULL);
    return noErr;
}

// MARK: IO

static OSStatus Driver_StartIO(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 client) {
    Slot *s = DeviceFor(device);
    if (!s) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&s->lock);
    if (s->ioClients == 0) {
        s->hostTicksPerFrame = gHostTicksPerSecond / s->rate;
        s->timeStamps = 0;
        s->anchorHost = mach_absolute_time();
        atomic_store(&s->writtenEnd, 0);
    }
    s->ioClients++;
    pthread_mutex_unlock(&s->lock);
    return noErr;
}

static OSStatus Driver_StopIO(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 client) {
    Slot *s = DeviceFor(device);
    if (!s) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&s->lock);
    if (s->ioClients > 0) s->ioClients--;
    pthread_mutex_unlock(&s->lock);
    return noErr;
}

static OSStatus Driver_ZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 client, Float64 *sampleTime, UInt64 *hostTime, UInt64 *seed) {
    Slot *s = DeviceFor(device);
    if (!s) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&s->lock);
    UInt64 now = mach_absolute_time();
    Float64 ticksPerPeriod = s->hostTicksPerFrame * kZeroTimePeriod;
    while ((Float64)s->anchorHost + (Float64)(s->timeStamps + 1) * ticksPerPeriod <= (Float64)now) s->timeStamps++;
    *sampleTime = (Float64)(s->timeStamps * kZeroTimePeriod);
    *hostTime = s->anchorHost + (UInt64)((Float64)s->timeStamps * ticksPerPeriod);
    *seed = 1;
    pthread_mutex_unlock(&s->lock);
    return noErr;
}

static OSStatus Driver_WillDo(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 client, UInt32 operation, Boolean *willDo, Boolean *inPlace) {
    *willDo = (operation == kAudioServerPlugInIOOperationReadInput || operation == kAudioServerPlugInIOOperationWriteMix);
    *inPlace = true;
    return noErr;
}

static OSStatus Driver_BeginIO(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 client, UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *info) { return noErr; }
static OSStatus Driver_EndIO(AudioServerPlugInDriverRef d, AudioObjectID device, UInt32 client, UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *info) { return noErr; }

static OSStatus Driver_DoIO(AudioServerPlugInDriverRef d, AudioObjectID device, AudioObjectID stream, UInt32 client, UInt32 operation,
                            UInt32 frames, const AudioServerPlugInIOCycleInfo *info, void *main, void *secondary) {
    Slot *s = DeviceFor(device);
    if (!s || !s->ring || !main) return kAudioHardwareBadObjectError;
    float *buffer = main;
    float *ring = s->ring;
    if (operation == kAudioServerPlugInIOOperationWriteMix) {
        int64_t start = (int64_t)info->mOutputTime.mSampleTime;
        for (UInt32 i = 0; i < frames; i++) {
            size_t at = (size_t)((start + i) & (kRingFrames - 1)) * kChannels;
            ring[at] = buffer[i * kChannels];
            ring[at + 1] = buffer[i * kChannels + 1];
        }
        uint64_t end = (uint64_t)(start + frames);
        if (end > atomic_load(&s->writtenEnd)) atomic_store(&s->writtenEnd, end);
    } else if (operation == kAudioServerPlugInIOOperationReadInput) {
        int64_t start = (int64_t)info->mInputTime.mSampleTime;
        int64_t end = (int64_t)atomic_load(&s->writtenEnd);
        for (UInt32 i = 0; i < frames; i++) {
            int64_t at = start + i;
            // Only what was written lately and not yet overwritten; anything else is silence.
            if (at >= 0 && at < end && end - at < kRingFrames) {
                size_t index = (size_t)(at & (kRingFrames - 1)) * kChannels;
                buffer[i * kChannels] = ring[index];
                buffer[i * kChannels + 1] = ring[index + 1];
            } else {
                buffer[i * kChannels] = 0;
                buffer[i * kChannels + 1] = 0;
            }
        }
    }
    return noErr;
}

// MARK: Entry

static AudioServerPlugInDriverInterface gInterface = {
    NULL,
    Driver_QueryInterface, Driver_AddRef, Driver_Release,
    Driver_Initialize, Driver_CreateDevice, Driver_DestroyDevice, Driver_AddDeviceClient, Driver_RemoveDeviceClient,
    Driver_PerformChange, Driver_AbortChange,
    Driver_HasProperty, Driver_IsSettable, Driver_GetSize, Driver_GetData, Driver_SetData,
    Driver_StartIO, Driver_StopIO, Driver_ZeroTimeStamp, Driver_WillDo, Driver_BeginIO, Driver_DoIO, Driver_EndIO
};
static AudioServerPlugInDriverInterface *gInterfacePtr = &gInterface;
static AudioServerPlugInDriverRef gDriverRef = &gInterfacePtr;

static HRESULT Driver_QueryInterface(void *driver, REFIID uuid, LPVOID *out) {
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(NULL, uuid);
    HRESULT result = E_NOINTERFACE;
    if (CFEqual(requested, IUnknownUUID) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID)) {
        gRefCount++;
        *out = gDriverRef;
        result = S_OK;
    } else {
        *out = NULL;
    }
    CFRelease(requested);
    return result;
}

void *CutoutAudio_Create(CFAllocatorRef allocator, CFUUIDRef typeUUID) {
    if (!CFEqual(typeUUID, kAudioServerPlugInTypeUUID)) return NULL;
    return gDriverRef;
}

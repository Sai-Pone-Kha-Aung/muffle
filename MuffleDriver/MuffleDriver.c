/*
 * MuffleDriver.c — Core Audio HAL AudioServerPlugIn for Muffle
 *
 * Exposes two native virtual audio devices to macOS:
 *   1. "Muffle Microphone" (48 kHz Float32 mono input)
 *      Reads denoised mic audio from Muffle.app via POSIX shared memory.
 *   2. "Muffle Speaker" (48 kHz Float32 stereo output)
 *      Captures incoming call audio from Zoom/Meet/Discord, downmixes to mono,
 *      and streams it to Muffle.app via POSIX shared memory for real-time denoising.
 */

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include "../shared/muffle_shm.h"

/* ---- Constants ---- */

#define kMuffleManufacturer        "Muffle"

#define kMuffleMicDeviceName       "Muffle Microphone"
#define kMuffleMicDeviceUID        "com.muffle.driver.microphone"
#define kMuffleMicModelUID         "com.muffle.driver.microphone.model"

#define kMuffleSpkDeviceName       "Muffle Speaker"
#define kMuffleSpkDeviceUID        "com.muffle.driver.speaker"
#define kMuffleSpkModelUID         "com.muffle.driver.speaker.model"

#define kMuffleSampleRate          48000.0
#define kMuffleMicChannels         1u
#define kMuffleSpkChannels         2u
#define kMuffleRingFrameSize       16384u
#define kMuffleHeartbeatTimeoutNs  500000000ULL /* 500 ms */

#define kMuffleVolumeMinDB         (-96.0f)
#define kMuffleVolumeMaxDB         (0.0f)

/* Core Audio Object IDs */
enum {
    kObjectID_PlugIn              = kAudioObjectPlugInObject, /* 1 */

    /* Device 1: Muffle Microphone (Input) */
    kObjectID_MicDevice           = 2,
    kObjectID_MicStream           = 3,
    kObjectID_MicVolume           = 4,
    kObjectID_MicMute             = 5,

    /* Device 2: Muffle Speaker (Output) */
    kObjectID_SpkDevice           = 6,
    kObjectID_SpkStream           = 7,
    kObjectID_SpkVolume           = 8,
    kObjectID_SpkMute             = 9,
};

/* ---- Global Driver State ---- */

static pthread_mutex_t gStateMutex = PTHREAD_MUTEX_INITIALIZER;
static AudioServerPlugInHostRef gPlugInHost = NULL;
static _Atomic uint32_t gPlugInRefCount = 0;

static MuffleShmHandle *gShm = NULL;
static Float64 gHostTicksPerFrame = 0.0;

/* Mic state */
static uint32_t gMicIOClientCount = 0;
static UInt64 gMicAnchorHostTime = 0;
static bool gMicStreamIsActive = true;
static _Atomic float gMicVolumeScalar = 1.0f;
static _Atomic uint32_t gMicMuted = 0;

/* Speaker state */
static uint32_t gSpkIOClientCount = 0;
static UInt64 gSpkAnchorHostTime = 0;
static bool gSpkStreamIsActive = true;
static _Atomic float gSpkVolumeScalar = 1.0f;
static _Atomic uint32_t gSpkMuted = 0;

/* ---- Helper Functions ---- */

static AudioStreamBasicDescription makeStreamFormat(UInt32 channels) {
    AudioStreamBasicDescription desc;
    memset(&desc, 0, sizeof(desc));
    desc.mSampleRate       = kMuffleSampleRate;
    desc.mFormatID         = kAudioFormatLinearPCM;
    desc.mFormatFlags      = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    desc.mBytesPerPacket   = sizeof(float) * channels;
    desc.mFramesPerPacket  = 1;
    desc.mBytesPerFrame    = sizeof(float) * channels;
    desc.mChannelsPerFrame = channels;
    desc.mBitsPerChannel   = 32;
    return desc;
}

static Float32 scalarToDB(Float32 scalar) {
    if (scalar <= 0.0f) return kMuffleVolumeMinDB;
    if (scalar >= 1.0f) return kMuffleVolumeMaxDB;
    return kMuffleVolumeMinDB + scalar * (kMuffleVolumeMaxDB - kMuffleVolumeMinDB);
}

static Float32 dbToScalar(Float32 db) {
    if (db <= kMuffleVolumeMinDB) return 0.0f;
    if (db >= kMuffleVolumeMaxDB) return 1.0f;
    return (db - kMuffleVolumeMinDB) / (kMuffleVolumeMaxDB - kMuffleVolumeMinDB);
}

static float scalarToLinearGain(float scalar) {
    if (scalar <= 0.0001f) return 0.0f;
    if (scalar >= 0.9999f) return 1.0f;
    float db = scalarToDB(scalar);
    return powf(10.0f, db / 20.0f);
}

static void initHostClock(void) {
    struct mach_timebase_info timebase;
    mach_timebase_info(&timebase);
    Float64 hostClockFreq = ((Float64)timebase.denom / (Float64)timebase.numer) * 1000000000.0;
    gHostTicksPerFrame = hostClockFreq / kMuffleSampleRate;
}

/* ---- Forward Declarations ---- */

static HRESULT  Muffle_QueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface);
static ULONG    Muffle_AddRef(void *inDriver);
static ULONG    Muffle_Release(void *inDriver);
static OSStatus Muffle_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost);
static OSStatus Muffle_CreateDevice(AudioServerPlugInDriverRef inDriver, CFDictionaryRef inDescription, const AudioServerPlugInClientInfo *inClientInfo, AudioObjectID *outDeviceObjectID);
static OSStatus Muffle_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID);
static OSStatus Muffle_AddDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo *inClientInfo);
static OSStatus Muffle_RemoveDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo *inClientInfo);
static OSStatus Muffle_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void *inChangeInfo);
static OSStatus Muffle_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void *inChangeInfo);

static Boolean  Muffle_HasProperty(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress);
static OSStatus Muffle_IsPropertySettable(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, Boolean *outIsSettable);
static OSStatus Muffle_GetPropertyDataSize(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 *outDataSize);
static OSStatus Muffle_GetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 inDataSize, UInt32 *outDataSize, void *outData);
static OSStatus Muffle_SetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 inDataSize, const void *inData);

static OSStatus Muffle_StartIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID);
static OSStatus Muffle_StopIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID);
static OSStatus Muffle_GetZeroTimeStamp(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, Float64 *outSampleTime, UInt64 *outHostTime, UInt64 *outSeed);
static OSStatus Muffle_WillDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, Boolean *outWillDo, Boolean *outWillDoInPlace);
static OSStatus Muffle_BeginIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo);
static OSStatus Muffle_DoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, AudioObjectID inStreamObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo, void *ioMainBuffer, void *ioSecondaryBuffer);
static OSStatus Muffle_EndIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo);

static AudioServerPlugInDriverInterface gMuffleDriverInterface = {
    NULL,
    Muffle_QueryInterface,
    Muffle_AddRef,
    Muffle_Release,
    Muffle_Initialize,
    Muffle_CreateDevice,
    Muffle_DestroyDevice,
    Muffle_AddDeviceClient,
    Muffle_RemoveDeviceClient,
    Muffle_PerformDeviceConfigurationChange,
    Muffle_AbortDeviceConfigurationChange,
    Muffle_HasProperty,
    Muffle_IsPropertySettable,
    Muffle_GetPropertyDataSize,
    Muffle_GetPropertyData,
    Muffle_SetPropertyData,
    Muffle_StartIO,
    Muffle_StopIO,
    Muffle_GetZeroTimeStamp,
    Muffle_WillDoIOOperation,
    Muffle_BeginIOOperation,
    Muffle_DoIOOperation,
    Muffle_EndIOOperation
};

static AudioServerPlugInDriverInterface *gMuffleDriverInterfacePtr = &gMuffleDriverInterface;
static AudioServerPlugInDriverRef gMuffleDriverRef = &gMuffleDriverInterfacePtr;

/* ---- Factory Entry Point ---- */

__attribute__((visibility("default")))
void *MuffleDriverCreate(CFAllocatorRef inAllocator, CFUUIDRef inRequestedTypeUUID) {
    (void)inAllocator;
    if (CFEqual(inRequestedTypeUUID, kAudioServerPlugInTypeUUID)) {
        return gMuffleDriverRef;
    }
    return NULL;
}

/* ---- COM / IUnknown ---- */

static HRESULT Muffle_QueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface) {
    if (inDriver != gMuffleDriverRef || outInterface == NULL) {
        return kAudioHardwareBadObjectError;
    }

    CFUUIDRef requestedUUID = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    if (!requestedUUID) return E_NOINTERFACE;

    Boolean match = CFEqual(requestedUUID, IUnknownUUID) ||
                    CFEqual(requestedUUID, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(requestedUUID);

    if (match) {
        Muffle_AddRef(inDriver);
        *outInterface = gMuffleDriverRef;
        return S_OK;
    }

    *outInterface = NULL;
    return E_NOINTERFACE;
}

static ULONG Muffle_AddRef(void *inDriver) {
    (void)inDriver;
    return atomic_fetch_add(&gPlugInRefCount, 1) + 1;
}

static ULONG Muffle_Release(void *inDriver) {
    (void)inDriver;
    uint32_t prev = atomic_fetch_sub(&gPlugInRefCount, 1);
    return prev > 0 ? prev - 1 : 0;
}

/* ---- Basic Lifecycle ---- */

static OSStatus Muffle_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    if (inDriver != gMuffleDriverRef) return kAudioHardwareBadObjectError;

    pthread_mutex_lock(&gStateMutex);
    gPlugInHost = inHost;
    initHostClock();
    if (!gShm) {
        gShm = mf_shm_open(true);
    }
    if (gShm) {
        mf_shm_set_driver_version(gShm, MUFFLE_DRIVER_VERSION);
        mf_shm_set_client_active(gShm, 0);
        mf_shm_spk_set_client_active(gShm, 0);
    }
    pthread_mutex_unlock(&gStateMutex);

    return kAudioHardwareNoError;
}

static OSStatus Muffle_CreateDevice(AudioServerPlugInDriverRef inDriver, CFDictionaryRef inDescription, const AudioServerPlugInClientInfo *inClientInfo, AudioObjectID *outDeviceObjectID) {
    (void)inDriver; (void)inDescription; (void)inClientInfo; (void)outDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Muffle_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID) {
    (void)inDriver; (void)inDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Muffle_AddDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo *inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return kAudioHardwareNoError;
}

static OSStatus Muffle_RemoveDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo *inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return kAudioHardwareNoError;
}

static OSStatus Muffle_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void *inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

static OSStatus Muffle_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void *inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

/* ---- PlugIn Properties ---- */

static Boolean hasPlugInProperty(const AudioObjectPropertyAddress *addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
        case kAudioPlugInPropertyTranslateUIDToDevice:
        case kAudioPlugInPropertyResourceBundle:
            return true;
        default:
            return false;
    }
}

static OSStatus getPlugInPropertySize(const AudioObjectPropertyAddress *addr, UInt32 *outSize) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
        case kAudioPlugInPropertyTranslateUIDToDevice:
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
            *outSize = 2 * sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyManufacturer:
        case kAudioPlugInPropertyResourceBundle:
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus getPlugInPropertyData(const AudioObjectPropertyAddress *addr, UInt32 inQualifierSize, const void *inQualifier, UInt32 inSize, UInt32 *outSize, void *outData) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = kAudioObjectClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = kAudioPlugInClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            if (inSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *((AudioObjectID *)outData) = kAudioObjectUnknown;
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyManufacturer:
            if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *((CFStringRef *)outData) = CFSTR(kMuffleManufacturer);
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList: {
            const AudioObjectID ids[2] = { kObjectID_MicDevice, kObjectID_SpkDevice };
            UInt32 count = inSize / sizeof(AudioObjectID);
            if (count > 2) count = 2;
            memcpy(outData, ids, count * sizeof(AudioObjectID));
            *outSize = count * sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        }
        case kAudioPlugInPropertyTranslateUIDToDevice: {
            if (inSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            if (inQualifierSize < sizeof(CFStringRef) || !inQualifier) return kAudioHardwareBadPropertySizeError;
            CFStringRef uid = *((const CFStringRef *)inQualifier);
            if (uid && CFEqual(uid, CFSTR(kMuffleMicDeviceUID))) {
                *((AudioObjectID *)outData) = kObjectID_MicDevice;
            } else if (uid && CFEqual(uid, CFSTR(kMuffleSpkDeviceUID))) {
                *((AudioObjectID *)outData) = kObjectID_SpkDevice;
            } else {
                *((AudioObjectID *)outData) = kAudioObjectUnknown;
            }
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        }
        case kAudioPlugInPropertyResourceBundle:
            if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *((CFStringRef *)outData) = CFSTR("");
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

/* ---- Device Properties (Mic & Speaker) ---- */

static Boolean hasDeviceProperty(const AudioObjectPropertyAddress *addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioObjectPropertyControlList:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
        case kAudioDevicePropertyTransportType:
        case kAudioDevicePropertyRelatedDevices:
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceIsRunning:
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertyStreams:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyNominalSampleRate:
        case kAudioDevicePropertyAvailableNominalSampleRates:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyZeroTimeStampPeriod:
        case kAudioDevicePropertyPreferredChannelsForStereo:
        case kAudioDevicePropertyPreferredChannelLayout:
            return true;
        default:
            return false;
    }
}

static bool scopeMatchesDevice(AudioObjectID devID, AudioObjectPropertyScope scope) {
    if (scope == kAudioObjectPropertyScopeGlobal) return true;
    if (devID == kObjectID_MicDevice) return scope == kAudioObjectPropertyScopeInput;
    if (devID == kObjectID_SpkDevice) return scope == kAudioObjectPropertyScopeOutput;
    return false;
}

static OSStatus getDevicePropertySize(AudioObjectID devID, const AudioObjectPropertyAddress *addr, UInt32 *outSize) {
    const bool isSpk = (devID == kObjectID_SpkDevice);
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
        case kAudioDevicePropertyRelatedDevices:
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects:
            *outSize = scopeMatchesDevice(devID, addr->mScope) ? (3 * sizeof(AudioObjectID)) : 0;
            return kAudioHardwareNoError;
        case kAudioObjectPropertyControlList:
            *outSize = scopeMatchesDevice(devID, addr->mScope) ? (2 * sizeof(AudioObjectID)) : 0;
            return kAudioHardwareNoError;
        case kAudioDevicePropertyStreams:
            *outSize = scopeMatchesDevice(devID, addr->mScope) ? sizeof(AudioObjectID) : 0;
            return kAudioHardwareNoError;
        case kAudioDevicePropertyTransportType:
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceIsRunning:
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyZeroTimeStampPeriod:
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyNominalSampleRate:
            *outSize = sizeof(Float64);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyAvailableNominalSampleRates:
            *outSize = sizeof(AudioValueRange);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyPreferredChannelsForStereo:
            *outSize = 2 * sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyPreferredChannelLayout:
            *outSize = (UInt32)offsetof(AudioChannelLayout, mChannelDescriptions[isSpk ? 2 : 1]);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus getDevicePropertyData(AudioObjectID devID, const AudioObjectPropertyAddress *addr, UInt32 inSize, UInt32 *outSize, void *outData) {
    const bool isSpk = (devID == kObjectID_SpkDevice);

    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = kAudioObjectClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = kAudioDeviceClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            if (inSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *((AudioObjectID *)outData) = kObjectID_PlugIn;
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
            if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *((CFStringRef *)outData) = isSpk ? CFSTR(kMuffleSpkDeviceName) : CFSTR(kMuffleMicDeviceName);
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyManufacturer:
            if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *((CFStringRef *)outData) = CFSTR(kMuffleManufacturer);
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceUID:
            if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *((CFStringRef *)outData) = isSpk ? CFSTR(kMuffleSpkDeviceUID) : CFSTR(kMuffleMicDeviceUID);
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyModelUID:
            if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *((CFStringRef *)outData) = isSpk ? CFSTR(kMuffleSpkModelUID) : CFSTR(kMuffleMicModelUID);
            *outSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects: {
            if (!scopeMatchesDevice(devID, addr->mScope)) {
                *outSize = 0;
                return kAudioHardwareNoError;
            }
            const AudioObjectID ids[3] = {
                isSpk ? kObjectID_SpkStream : kObjectID_MicStream,
                isSpk ? kObjectID_SpkVolume : kObjectID_MicVolume,
                isSpk ? kObjectID_SpkMute   : kObjectID_MicMute
            };
            UInt32 count = inSize / sizeof(AudioObjectID);
            if (count > 3) count = 3;
            memcpy(outData, ids, count * sizeof(AudioObjectID));
            *outSize = count * sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        }
        case kAudioObjectPropertyControlList: {
            if (!scopeMatchesDevice(devID, addr->mScope)) {
                *outSize = 0;
                return kAudioHardwareNoError;
            }
            const AudioObjectID ids[2] = {
                isSpk ? kObjectID_SpkVolume : kObjectID_MicVolume,
                isSpk ? kObjectID_SpkMute   : kObjectID_MicMute
            };
            UInt32 count = inSize / sizeof(AudioObjectID);
            if (count > 2) count = 2;
            memcpy(outData, ids, count * sizeof(AudioObjectID));
            *outSize = count * sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyStreams: {
            if (!scopeMatchesDevice(devID, addr->mScope) || inSize < sizeof(AudioObjectID)) {
                *outSize = 0;
                return kAudioHardwareNoError;
            }
            *((AudioObjectID *)outData) = isSpk ? kObjectID_SpkStream : kObjectID_MicStream;
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyTransportType:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = kAudioDeviceTransportTypeVirtual;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyRelatedDevices:
            if (inSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *((AudioObjectID *)outData) = devID;
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = 0;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceIsAlive:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = 1;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceIsRunning:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            pthread_mutex_lock(&gStateMutex);
            *((UInt32 *)outData) = (isSpk ? gSpkIOClientCount : gMicIOClientCount) > 0 ? 1u : 0u;
            pthread_mutex_unlock(&gStateMutex);
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = scopeMatchesDevice(devID, addr->mScope) ? 1u : 0u;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyNominalSampleRate:
            if (inSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
            *((Float64 *)outData) = kMuffleSampleRate;
            *outSize = sizeof(Float64);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyAvailableNominalSampleRates: {
            if (inSize < sizeof(AudioValueRange)) return kAudioHardwareBadPropertySizeError;
            AudioValueRange *range = (AudioValueRange *)outData;
            range->mMinimum = kMuffleSampleRate;
            range->mMaximum = kMuffleSampleRate;
            *outSize = sizeof(AudioValueRange);
            return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyZeroTimeStampPeriod:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = kMuffleRingFrameSize;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyPreferredChannelsForStereo:
            if (inSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            ((UInt32 *)outData)[0] = 1;
            ((UInt32 *)outData)[1] = isSpk ? 2 : 1;
            *outSize = 2 * sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyPreferredChannelLayout: {
            UInt32 numCh = isSpk ? 2u : 1u;
            UInt32 needed = (UInt32)offsetof(AudioChannelLayout, mChannelDescriptions[numCh]);
            if (inSize < needed) return kAudioHardwareBadPropertySizeError;
            AudioChannelLayout *layout = (AudioChannelLayout *)outData;
            memset(layout, 0, needed);
            layout->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
            layout->mNumberChannelDescriptions = numCh;
            if (isSpk) {
                layout->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Left;
                layout->mChannelDescriptions[1].mChannelLabel = kAudioChannelLabel_Right;
            } else {
                layout->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Mono;
            }
            *outSize = needed;
            return kAudioHardwareNoError;
        }
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

/* ---- Stream Properties ---- */

static Boolean hasStreamProperty(const AudioObjectPropertyAddress *addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioStreamPropertyIsActive:
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyTerminalType:
        case kAudioStreamPropertyStartingChannel:
        case kAudioStreamPropertyLatency:
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            return true;
        default:
            return false;
    }
}

static OSStatus getStreamPropertySize(const AudioObjectPropertyAddress *addr, UInt32 *outSize) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyIsActive:
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyTerminalType:
        case kAudioStreamPropertyStartingChannel:
        case kAudioStreamPropertyLatency:
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            *outSize = sizeof(AudioStreamBasicDescription);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            *outSize = sizeof(AudioStreamRangedDescription);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus getStreamPropertyData(AudioObjectID streamID, const AudioObjectPropertyAddress *addr, UInt32 inSize, UInt32 *outSize, void *outData) {
    const bool isSpk = (streamID == kObjectID_SpkStream);
    const UInt32 channels = isSpk ? kMuffleSpkChannels : kMuffleMicChannels;

    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = kAudioObjectClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = kAudioStreamClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            if (inSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *((AudioObjectID *)outData) = isSpk ? kObjectID_SpkDevice : kObjectID_MicDevice;
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyIsActive:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            pthread_mutex_lock(&gStateMutex);
            *((UInt32 *)outData) = (isSpk ? gSpkStreamIsActive : gMicStreamIsActive) ? 1u : 0u;
            pthread_mutex_unlock(&gStateMutex);
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyDirection:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = isSpk ? 0u : 1u; /* 0 = output, 1 = input */
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyTerminalType:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = isSpk ? kAudioStreamTerminalTypeSpeaker : kAudioStreamTerminalTypeMicrophone;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyStartingChannel:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = 1u;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyLatency:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = 0u;
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            if (inSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
            *((AudioStreamBasicDescription *)outData) = makeStreamFormat(channels);
            *outSize = sizeof(AudioStreamBasicDescription);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats: {
            if (inSize < sizeof(AudioStreamRangedDescription)) return kAudioHardwareBadPropertySizeError;
            AudioStreamRangedDescription *rd = (AudioStreamRangedDescription *)outData;
            rd->mFormat = makeStreamFormat(channels);
            rd->mSampleRateRange.mMinimum = kMuffleSampleRate;
            rd->mSampleRateRange.mMaximum = kMuffleSampleRate;
            *outSize = sizeof(AudioStreamRangedDescription);
            return kAudioHardwareNoError;
        }
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

/* ---- Control Properties (Volume & Mute for Mic & Speaker) ---- */

static bool isVolumeControl(AudioObjectID objID) {
    return objID == kObjectID_MicVolume || objID == kObjectID_SpkVolume;
}

static bool isMuteControl(AudioObjectID objID) {
    return objID == kObjectID_MicMute || objID == kObjectID_SpkMute;
}

static bool isSpeakerControl(AudioObjectID objID) {
    return objID == kObjectID_SpkVolume || objID == kObjectID_SpkMute;
}

static Boolean hasControlProperty(AudioObjectID objID, const AudioObjectPropertyAddress *addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioControlPropertyScope:
        case kAudioControlPropertyElement:
            return true;
        case kAudioLevelControlPropertyScalarValue:
        case kAudioLevelControlPropertyDecibelValue:
        case kAudioLevelControlPropertyDecibelRange:
        case kAudioLevelControlPropertyConvertScalarToDecibels:
        case kAudioLevelControlPropertyConvertDecibelsToScalar:
            return isVolumeControl(objID);
        case kAudioBooleanControlPropertyValue:
            return isMuteControl(objID);
        default:
            return false;
    }
}

static OSStatus getControlPropertySize(AudioObjectID objID, const AudioObjectPropertyAddress *addr, UInt32 *outSize) {
    (void)objID;
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioControlPropertyScope:
            *outSize = sizeof(AudioObjectPropertyScope);
            return kAudioHardwareNoError;
        case kAudioControlPropertyElement:
            *outSize = sizeof(AudioObjectPropertyElement);
            return kAudioHardwareNoError;
        case kAudioLevelControlPropertyScalarValue:
        case kAudioLevelControlPropertyDecibelValue:
        case kAudioLevelControlPropertyConvertScalarToDecibels:
        case kAudioLevelControlPropertyConvertDecibelsToScalar:
            *outSize = sizeof(Float32);
            return kAudioHardwareNoError;
        case kAudioLevelControlPropertyDecibelRange:
            *outSize = sizeof(AudioValueRange);
            return kAudioHardwareNoError;
        case kAudioBooleanControlPropertyValue:
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus getControlPropertyData(AudioObjectID objID, const AudioObjectPropertyAddress *addr, UInt32 inSize, UInt32 *outSize, void *outData) {
    const bool isVol = isVolumeControl(objID);
    const bool isSpk = isSpeakerControl(objID);

    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = isVol ? kAudioLevelControlClassID : kAudioBooleanControlClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            if (inSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *((AudioClassID *)outData) = isVol ? kAudioVolumeControlClassID : kAudioMuteControlClassID;
            *outSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            if (inSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *((AudioObjectID *)outData) = isSpk ? kObjectID_SpkDevice : kObjectID_MicDevice;
            *outSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioControlPropertyScope:
            if (inSize < sizeof(AudioObjectPropertyScope)) return kAudioHardwareBadPropertySizeError;
            *((AudioObjectPropertyScope *)outData) = isSpk ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
            *outSize = sizeof(AudioObjectPropertyScope);
            return kAudioHardwareNoError;
        case kAudioControlPropertyElement:
            if (inSize < sizeof(AudioObjectPropertyElement)) return kAudioHardwareBadPropertySizeError;
            *((AudioObjectPropertyElement *)outData) = kAudioObjectPropertyElementMain;
            *outSize = sizeof(AudioObjectPropertyElement);
            return kAudioHardwareNoError;
        case kAudioLevelControlPropertyScalarValue:
            if (inSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            *((Float32 *)outData) = atomic_load_explicit(isSpk ? &gSpkVolumeScalar : &gMicVolumeScalar, memory_order_relaxed);
            *outSize = sizeof(Float32);
            return kAudioHardwareNoError;
        case kAudioLevelControlPropertyDecibelValue: {
            if (inSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            Float32 s = atomic_load_explicit(isSpk ? &gSpkVolumeScalar : &gMicVolumeScalar, memory_order_relaxed);
            *((Float32 *)outData) = scalarToDB(s);
            *outSize = sizeof(Float32);
            return kAudioHardwareNoError;
        }
        case kAudioLevelControlPropertyDecibelRange: {
            if (inSize < sizeof(AudioValueRange)) return kAudioHardwareBadPropertySizeError;
            AudioValueRange *r = (AudioValueRange *)outData;
            r->mMinimum = kMuffleVolumeMinDB;
            r->mMaximum = kMuffleVolumeMaxDB;
            *outSize = sizeof(AudioValueRange);
            return kAudioHardwareNoError;
        }
        case kAudioLevelControlPropertyConvertScalarToDecibels:
            if (inSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            *((Float32 *)outData) = scalarToDB(*((Float32 *)outData));
            *outSize = sizeof(Float32);
            return kAudioHardwareNoError;
        case kAudioLevelControlPropertyConvertDecibelsToScalar:
            if (inSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            *((Float32 *)outData) = dbToScalar(*((Float32 *)outData));
            *outSize = sizeof(Float32);
            return kAudioHardwareNoError;
        case kAudioBooleanControlPropertyValue:
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *((UInt32 *)outData) = atomic_load_explicit(isSpk ? &gSpkMuted : &gMicMuted, memory_order_relaxed);
            *outSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

/* ---- Property Dispatch ---- */

static Boolean Muffle_HasProperty(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress) {
    (void)inClientProcessID;
    if (inDriver != gMuffleDriverRef || !inAddress) return false;

    switch (inObjectID) {
        case kObjectID_PlugIn:
            return hasPlugInProperty(inAddress);
        case kObjectID_MicDevice:
        case kObjectID_SpkDevice:
            return hasDeviceProperty(inAddress);
        case kObjectID_MicStream:
        case kObjectID_SpkStream:
            return hasStreamProperty(inAddress);
        case kObjectID_MicVolume:
        case kObjectID_MicMute:
        case kObjectID_SpkVolume:
        case kObjectID_SpkMute:
            return hasControlProperty(inObjectID, inAddress);
        default:
            return false;
    }
}

static OSStatus Muffle_IsPropertySettable(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, Boolean *outIsSettable) {
    (void)inClientProcessID;
    if (inDriver != gMuffleDriverRef || !inAddress || !outIsSettable) {
        return kAudioHardwareBadObjectError;
    }

    *outIsSettable = false;
    switch (inObjectID) {
        case kObjectID_MicDevice:
        case kObjectID_SpkDevice:
            if (inAddress->mSelector == kAudioDevicePropertyNominalSampleRate) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_MicStream:
        case kObjectID_SpkStream:
            if (inAddress->mSelector == kAudioStreamPropertyIsActive ||
                inAddress->mSelector == kAudioStreamPropertyVirtualFormat ||
                inAddress->mSelector == kAudioStreamPropertyPhysicalFormat) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_MicVolume:
        case kObjectID_SpkVolume:
            if (inAddress->mSelector == kAudioLevelControlPropertyScalarValue ||
                inAddress->mSelector == kAudioLevelControlPropertyDecibelValue) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_MicMute:
        case kObjectID_SpkMute:
            if (inAddress->mSelector == kAudioBooleanControlPropertyValue) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareNoError;
    }
}

static OSStatus Muffle_GetPropertyDataSize(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 *outDataSize) {
    (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inDriver != gMuffleDriverRef || !inAddress || !outDataSize) {
        return kAudioHardwareBadObjectError;
    }

    switch (inObjectID) {
        case kObjectID_PlugIn:
            return getPlugInPropertySize(inAddress, outDataSize);
        case kObjectID_MicDevice:
        case kObjectID_SpkDevice:
            return getDevicePropertySize(inObjectID, inAddress, outDataSize);
        case kObjectID_MicStream:
        case kObjectID_SpkStream:
            return getStreamPropertySize(inAddress, outDataSize);
        case kObjectID_MicVolume:
        case kObjectID_MicMute:
        case kObjectID_SpkVolume:
        case kObjectID_SpkMute:
            return getControlPropertySize(inObjectID, inAddress, outDataSize);
        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus Muffle_GetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    (void)inClientProcessID;
    if (inDriver != gMuffleDriverRef || !inAddress || !outDataSize || !outData) {
        return kAudioHardwareBadObjectError;
    }

    switch (inObjectID) {
        case kObjectID_PlugIn:
            return getPlugInPropertyData(inAddress, inQualifierDataSize, inQualifierData, inDataSize, outDataSize, outData);
        case kObjectID_MicDevice:
        case kObjectID_SpkDevice:
            return getDevicePropertyData(inObjectID, inAddress, inDataSize, outDataSize, outData);
        case kObjectID_MicStream:
        case kObjectID_SpkStream:
            return getStreamPropertyData(inObjectID, inAddress, inDataSize, outDataSize, outData);
        case kObjectID_MicVolume:
        case kObjectID_MicMute:
        case kObjectID_SpkVolume:
        case kObjectID_SpkMute:
            return getControlPropertyData(inObjectID, inAddress, inDataSize, outDataSize, outData);
        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus Muffle_SetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 inDataSize, const void *inData) {
    (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inDriver != gMuffleDriverRef || !inAddress || !inData) {
        return kAudioHardwareBadObjectError;
    }

    switch (inObjectID) {
        case kObjectID_MicDevice:
        case kObjectID_SpkDevice:
            if (inAddress->mSelector == kAudioDevicePropertyNominalSampleRate) {
                if (inDataSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
                Float64 rate = *((const Float64 *)inData);
                if (fabs(rate - kMuffleSampleRate) > 1.0) return kAudioDeviceUnsupportedFormatError;
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnsupportedOperationError;

        case kObjectID_MicStream:
        case kObjectID_SpkStream: {
            const bool isSpk = (inObjectID == kObjectID_SpkStream);
            const UInt32 expectedCh = isSpk ? kMuffleSpkChannels : kMuffleMicChannels;
            if (inAddress->mSelector == kAudioStreamPropertyIsActive) {
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                pthread_mutex_lock(&gStateMutex);
                if (isSpk) gSpkStreamIsActive = (*((const UInt32 *)inData) != 0);
                else       gMicStreamIsActive = (*((const UInt32 *)inData) != 0);
                pthread_mutex_unlock(&gStateMutex);
                return kAudioHardwareNoError;
            }
            if (inAddress->mSelector == kAudioStreamPropertyVirtualFormat ||
                inAddress->mSelector == kAudioStreamPropertyPhysicalFormat) {
                if (inDataSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
                const AudioStreamBasicDescription *fmt = (const AudioStreamBasicDescription *)inData;
                if (fabs(fmt->mSampleRate - kMuffleSampleRate) > 1.0 ||
                    fmt->mFormatID != kAudioFormatLinearPCM ||
                    fmt->mChannelsPerFrame != expectedCh) {
                    return kAudioDeviceUnsupportedFormatError;
                }
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnsupportedOperationError;
        }

        case kObjectID_MicVolume:
        case kObjectID_SpkVolume: {
            if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            Float32 val = *((const Float32 *)inData);
            Float32 scalar = (inAddress->mSelector == kAudioLevelControlPropertyDecibelValue)
                ? dbToScalar(val) : val;
            if (scalar < 0.0f) scalar = 0.0f;
            if (scalar > 1.0f) scalar = 1.0f;
            atomic_store_explicit(inObjectID == kObjectID_SpkVolume ? &gSpkVolumeScalar : &gMicVolumeScalar, scalar, memory_order_relaxed);
            return kAudioHardwareNoError;
        }

        case kObjectID_MicMute:
        case kObjectID_SpkMute: {
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            UInt32 muted = (*((const UInt32 *)inData) != 0) ? 1u : 0u;
            atomic_store_explicit(inObjectID == kObjectID_SpkMute ? &gSpkMuted : &gMicMuted, muted, memory_order_relaxed);
            return kAudioHardwareNoError;
        }

        default:
            return kAudioHardwareUnsupportedOperationError;
    }
}

/* ---- Real-Time Audio IO ---- */

static OSStatus Muffle_StartIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inClientID;
    if (inDriver != gMuffleDriverRef) return kAudioHardwareBadObjectError;
    if (inDeviceObjectID != kObjectID_MicDevice && inDeviceObjectID != kObjectID_SpkDevice) {
        return kAudioHardwareBadObjectError;
    }

    pthread_mutex_lock(&gStateMutex);
    if (!gShm) {
        gShm = mf_shm_open(true);
    }

    if (inDeviceObjectID == kObjectID_MicDevice) {
        if (gMicIOClientCount == 0) {
            gMicAnchorHostTime = mach_absolute_time();
            if (gShm) mf_shm_reset_ring(gShm);
        }
        gMicIOClientCount += 1;
        if (gShm) mf_shm_set_client_active(gShm, gMicIOClientCount);
    } else {
        if (gSpkIOClientCount == 0) {
            gSpkAnchorHostTime = mach_absolute_time();
            if (gShm) mf_shm_spk_reset_ring(gShm);
        }
        gSpkIOClientCount += 1;
        if (gShm) mf_shm_spk_set_client_active(gShm, gSpkIOClientCount);
    }
    pthread_mutex_unlock(&gStateMutex);

    return kAudioHardwareNoError;
}

static OSStatus Muffle_StopIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inClientID;
    if (inDriver != gMuffleDriverRef) return kAudioHardwareBadObjectError;
    if (inDeviceObjectID != kObjectID_MicDevice && inDeviceObjectID != kObjectID_SpkDevice) {
        return kAudioHardwareBadObjectError;
    }

    pthread_mutex_lock(&gStateMutex);
    if (inDeviceObjectID == kObjectID_MicDevice) {
        if (gMicIOClientCount > 0) gMicIOClientCount -= 1;
        if (gShm) mf_shm_set_client_active(gShm, gMicIOClientCount);
    } else {
        if (gSpkIOClientCount > 0) gSpkIOClientCount -= 1;
        if (gShm) mf_shm_spk_set_client_active(gShm, gSpkIOClientCount);
    }
    pthread_mutex_unlock(&gStateMutex);

    return kAudioHardwareNoError;
}

static OSStatus Muffle_GetZeroTimeStamp(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, Float64 *outSampleTime, UInt64 *outHostTime, UInt64 *outSeed) {
    (void)inClientID;
    if (inDriver != gMuffleDriverRef) return kAudioHardwareBadObjectError;
    if (inDeviceObjectID != kObjectID_MicDevice && inDeviceObjectID != kObjectID_SpkDevice) {
        return kAudioHardwareBadObjectError;
    }

    UInt64 anchor = (inDeviceObjectID == kObjectID_SpkDevice) ? gSpkAnchorHostTime : gMicAnchorHostTime;
    UInt64 currentHostTime = mach_absolute_time();
    Float64 ticksPerRing = gHostTicksPerFrame * (Float64)kMuffleRingFrameSize;

    UInt64 elapsed = (currentHostTime >= anchor) ? (currentHostTime - anchor) : 0;
    UInt64 numTimeStamps = (ticksPerRing > 0.0) ? (UInt64)((Float64)elapsed / ticksPerRing) : 0;

    *outSampleTime = (Float64)(numTimeStamps * kMuffleRingFrameSize);
    *outHostTime   = anchor + (UInt64)((Float64)numTimeStamps * ticksPerRing);
    *outSeed       = 1;

    return kAudioHardwareNoError;
}

static OSStatus Muffle_WillDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, Boolean *outWillDo, Boolean *outWillDoInPlace) {
    (void)inClientID;
    if (inDriver != gMuffleDriverRef) return kAudioHardwareBadObjectError;

    if (inDeviceObjectID == kObjectID_MicDevice) {
        *outWillDo = (inOperationID == kAudioServerPlugInIOOperationReadInput);
        *outWillDoInPlace = true;
        return kAudioHardwareNoError;
    }
    if (inDeviceObjectID == kObjectID_SpkDevice) {
        *outWillDo = (inOperationID == kAudioServerPlugInIOOperationWriteMix);
        *outWillDoInPlace = true;
        return kAudioHardwareNoError;
    }
    return kAudioHardwareBadObjectError;
}

static OSStatus Muffle_BeginIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

static OSStatus Muffle_DoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, AudioObjectID inStreamObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo, void *ioMainBuffer, void *ioSecondaryBuffer) {
    (void)inStreamObjectID; (void)inClientID; (void)inIOCycleInfo; (void)ioSecondaryBuffer;
    if (inDriver != gMuffleDriverRef) return kAudioHardwareBadObjectError;
    if (!ioMainBuffer || inIOBufferFrameSize == 0) return kAudioHardwareNoError;

    MuffleShmHandle *shm = gShm;
    const size_t frames = (size_t)inIOBufferFrameSize;

    /* ---- Muffle Microphone (ReadInput: SHM -> Client App) ---- */
    if (inDeviceObjectID == kObjectID_MicDevice && inOperationID == kAudioServerPlugInIOOperationReadInput) {
        float *outBuf = (float *)ioMainBuffer;

        if (!shm || !mf_shm_is_app_active(shm)) {
            memset(outBuf, 0, frames * sizeof(float));
            return kAudioHardwareNoError;
        }

        uint64_t nowNs = mf_shm_now_ns();
        uint64_t lastHb = mf_shm_get_heartbeat(shm);
        if (lastHb == 0 || (nowNs > lastHb && (nowNs - lastHb) > kMuffleHeartbeatTimeoutNs)) {
            memset(outBuf, 0, frames * sizeof(float));
            return kAudioHardwareNoError;
        }

        size_t readCount = mf_shm_read(shm, outBuf, frames);
        if (readCount < frames) {
            memset(outBuf + readCount, 0, (frames - readCount) * sizeof(float));
        }

        if (atomic_load_explicit(&gMicMuted, memory_order_relaxed) != 0u) {
            memset(outBuf, 0, frames * sizeof(float));
        } else {
            float scalar = atomic_load_explicit(&gMicVolumeScalar, memory_order_relaxed);
            if (scalar < 0.9999f) {
                float gain = scalarToLinearGain(scalar);
                for (size_t i = 0; i < frames; ++i) {
                    outBuf[i] *= gain;
                }
            }
        }
        return kAudioHardwareNoError;
    }

    /* ---- Muffle Speaker (WriteMix: Client App -> SHM) ---- */
    if (inDeviceObjectID == kObjectID_SpkDevice && inOperationID == kAudioServerPlugInIOOperationWriteMix) {
        if (!shm || !mf_shm_spk_is_app_active(shm)) {
            return kAudioHardwareNoError;
        }

        const float *inStereo = (const float *)ioMainBuffer;
        const bool muted = (atomic_load_explicit(&gSpkMuted, memory_order_relaxed) != 0u);
        const float gain = muted ? 0.0f : scalarToLinearGain(atomic_load_explicit(&gSpkVolumeScalar, memory_order_relaxed));

        /* Downmix interleaved stereo Float32 -> mono in stack chunks (zero allocations). */
        float monoChunk[256];
        size_t offset = 0;
        while (offset < frames) {
            size_t chunk = frames - offset;
            if (chunk > 256) chunk = 256;

            if (gain <= 0.0f) {
                memset(monoChunk, 0, chunk * sizeof(float));
            } else {
                const float halfGain = 0.5f * gain;
                for (size_t i = 0; i < chunk; ++i) {
                    size_t idx = (offset + i) * 2;
                    monoChunk[i] = (inStereo[idx] + inStereo[idx + 1]) * halfGain;
                }
            }

            (void)mf_shm_spk_write(shm, monoChunk, chunk);
            offset += chunk;
        }
        mf_shm_spk_update_heartbeat(shm, mf_shm_now_ns());
        return kAudioHardwareNoError;
    }

    return kAudioHardwareNoError;
}

static OSStatus Muffle_EndIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

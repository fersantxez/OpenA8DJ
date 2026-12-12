#import "OpenA8DJUSB.h"

#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/AppleUSBDefinitions.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>
#import <IOUSBHost/AppleUSBDescriptorParsing.h>
#import <IOUSBHost/IOUSBHost.h>
#import <CoreMIDI/CoreMIDI.h>
#import <libkern/OSByteOrder.h>
#import <dispatch/dispatch.h>
#import <mach/mach_time.h>

#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
#include "OpenA8DJPreparedRuntimeBridge.h"
#endif

#include <math.h>
#include <os/log.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <poll.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

typedef void (^OpenA8DJIsoCompletionHandler)(IOReturn status,
                                             IOUSBHostIsochronousTransaction *transactionList);

#ifndef OPENA8DJ_ENABLE_TRACE
#define OPENA8DJ_ENABLE_TRACE 0
#endif

#ifndef OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
#define OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE 0
#endif

#ifndef OPENA8DJ_OUTPUT_START_BYTE
#define OPENA8DJ_OUTPUT_START_BYTE (kBytesPerSample + 1)
#endif

#ifndef OPENA8DJ_OUTPUT_CHECK_OFFSET
#define OPENA8DJ_OUTPUT_CHECK_OFFSET (kStreams * kChannelsPerStream)
#endif

#ifndef OPENA8DJ_OUTPUT_GAIN
#define OPENA8DJ_OUTPUT_GAIN 1.0f
#endif

#ifndef OPENA8DJ_OUTPUT_PREFETCH_FRAMES
#define OPENA8DJ_OUTPUT_PREFETCH_FRAMES 256
#endif

#ifndef OPENA8DJ_ENABLE_INPUT_DECODE
#define OPENA8DJ_ENABLE_INPUT_DECODE 1
#endif

#ifndef OPENA8DJ_TIMECODE_INPUT_GAIN
#define OPENA8DJ_TIMECODE_INPUT_GAIN 1.0f
#endif

#ifndef OPENA8DJ_TIMECODE_INPUT_GATE_THRESHOLD
#define OPENA8DJ_TIMECODE_INPUT_GATE_THRESHOLD 0.0f
#endif

#ifndef OPENA8DJ_TIMECODE_INPUT_GATE_HOLD_FRAMES
#define OPENA8DJ_TIMECODE_INPUT_GATE_HOLD_FRAMES 4096
#endif

#ifndef OPENA8DJ_INPUT_SPSC_RING
#define OPENA8DJ_INPUT_SPSC_RING 0
#endif

#ifndef OPENA8DJ_ENABLE_INPUT_CHECKS
#define OPENA8DJ_ENABLE_INPUT_CHECKS 1
#endif

#ifndef OPENA8DJ_INPUT_DECODE_ACTIVE_GATING
#define OPENA8DJ_INPUT_DECODE_ACTIVE_GATING 0
#endif

#ifndef OPENA8DJ_INPUT_MAX_LATENCY_FRAMES
#define OPENA8DJ_INPUT_MAX_LATENCY_FRAMES 0
#endif

#ifndef OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC
#define OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC 0
#endif

#ifndef OPENA8DJ_ENABLE_OUTPUT_FIFO
#define OPENA8DJ_ENABLE_OUTPUT_FIFO 0
#endif

#ifndef OPENA8DJ_OUTPUT_NATIVE_I24
#define OPENA8DJ_OUTPUT_NATIVE_I24 0
#endif

#ifndef OPENA8DJ_FAST_OUTPUT_QUANTIZER
#define OPENA8DJ_FAST_OUTPUT_QUANTIZER 0
#endif

#ifndef OPENA8DJ_ISO_FRAMES_PER_TRANSFER
#define OPENA8DJ_ISO_FRAMES_PER_TRANSFER 8
#endif

#ifndef OPENA8DJ_PLAYBACK_ISO_FRAMES_PER_TRANSFER
#define OPENA8DJ_PLAYBACK_ISO_FRAMES_PER_TRANSFER OPENA8DJ_ISO_FRAMES_PER_TRANSFER
#endif

#ifndef OPENA8DJ_CAPTURE_ISO_FRAMES_PER_TRANSFER
#define OPENA8DJ_CAPTURE_ISO_FRAMES_PER_TRANSFER OPENA8DJ_ISO_FRAMES_PER_TRANSFER
#endif

#ifndef OPENA8DJ_CAPTURE_QUEUE_DEPTH
#define OPENA8DJ_CAPTURE_QUEUE_DEPTH 64
#endif

#ifndef OPENA8DJ_PLAYBACK_QUEUE_TARGET
#define OPENA8DJ_PLAYBACK_QUEUE_TARGET 64
#endif

#ifndef OPENA8DJ_PLAYBACK_CAPTURE_PACED
#define OPENA8DJ_PLAYBACK_CAPTURE_PACED 1
#endif

#ifndef OPENA8DJ_CAPTURE_PACED_OUT_LEAD
#define OPENA8DJ_CAPTURE_PACED_OUT_LEAD 1
#endif

#ifndef OPENA8DJ_VALID_CAPTURE_OUT_LAYOUT
#define OPENA8DJ_VALID_CAPTURE_OUT_LAYOUT 0
#endif

#ifndef OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
#define OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL 0
#endif

#ifndef OPENA8DJ_PLAYBACK_COALESCE_TRANSFERS
#define OPENA8DJ_PLAYBACK_COALESCE_TRANSFERS 1
#endif

#ifndef OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
#define OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME 0
#endif

#ifndef OPENA8DJ_HAL_PREPARED_USB_PLAYBACK_ONLY_RUNTIME
#define OPENA8DJ_HAL_PREPARED_USB_PLAYBACK_ONLY_RUNTIME 0
#endif

#ifndef OPENA8DJ_HAL_PREPARED_USB_SLOTS_PER_SUBMIT
#define OPENA8DJ_HAL_PREPARED_USB_SLOTS_PER_SUBMIT 8
#endif

#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
#if OPENA8DJ_HAL_PREPARED_USB_SLOTS_PER_SUBMIT < 2
#error OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME requires at least 2 slots per submit
#endif
#if !OPENA8DJ_HAL_PREPARED_USB_PLAYBACK_ONLY_RUNTIME && \
    OPENA8DJ_CAPTURE_ISO_FRAMES_PER_TRANSFER != \
    (OPENA8DJ_ISO_FRAMES_PER_TRANSFER * OPENA8DJ_HAL_PREPARED_USB_SLOTS_PER_SUBMIT)
#error prepared capture runtime must batch physical capture transfers over logical ISO frames
#endif
#if OPENA8DJ_HAL_PREPARED_USB_PLAYBACK_ONLY_RUNTIME && \
    OPENA8DJ_CAPTURE_ISO_FRAMES_PER_TRANSFER != OPENA8DJ_ISO_FRAMES_PER_TRANSFER
#error playback-only prepared runtime must preserve capture ISO geometry
#endif
#if (OPENA8DJ_PLAYBACK_ISO_FRAMES_PER_TRANSFER * OPENA8DJ_PLAYBACK_COALESCE_TRANSFERS) != \
    (OPENA8DJ_ISO_FRAMES_PER_TRANSFER * OPENA8DJ_HAL_PREPARED_USB_SLOTS_PER_SUBMIT)
#error prepared playback runtime must batch physical playback transfers over logical ISO frames
#endif
#endif

#ifndef OPENA8DJ_QUEUE_PLAYBACK_BEFORE_CAPTURE_REQUEUE
#define OPENA8DJ_QUEUE_PLAYBACK_BEFORE_CAPTURE_REQUEUE 0
#endif

#ifndef OPENA8DJ_ENABLE_USB_CLOCK_ANCHOR
#define OPENA8DJ_ENABLE_USB_CLOCK_ANCHOR 1
#endif

#ifndef OPENA8DJ_ENABLE_USB_STABLE_FRAME_POLL
#define OPENA8DJ_ENABLE_USB_STABLE_FRAME_POLL 0
#endif

#ifndef OPENA8DJ_USB_ANCHOR_FILTER
#define OPENA8DJ_USB_ANCHOR_FILTER 1
#endif

#ifndef OPENA8DJ_ENABLE_EXPLICIT_ISOC_SCHEDULING
#define OPENA8DJ_ENABLE_EXPLICIT_ISOC_SCHEDULING 0
#endif
#ifndef OPENA8DJ_EXPLICIT_SCHED_FALLBACK_ON_QUEUE_FAILURE
#define OPENA8DJ_EXPLICIT_SCHED_FALLBACK_ON_QUEUE_FAILURE 0
#endif

#ifndef OPENA8DJ_ENABLE_ELASTIC_OUTPUT
#define OPENA8DJ_ENABLE_ELASTIC_OUTPUT 1
#endif

#ifndef OPENA8DJ_ENABLE_TRANSFER_POOL
#define OPENA8DJ_ENABLE_TRANSFER_POOL 0
#endif

#ifndef OPENA8DJ_FAST_ISO_TRANSFER_CONFIG
#define OPENA8DJ_FAST_ISO_TRANSFER_CONFIG 0
#endif

#ifndef OPENA8DJ_STRICT_TRANSFER_POOL
#define OPENA8DJ_STRICT_TRANSFER_POOL 0
#endif

#ifndef OPENA8DJ_TRANSFER_POOL_CURSOR
#define OPENA8DJ_TRANSFER_POOL_CURSOR 0
#endif

#ifndef OPENA8DJ_REUSE_ISOC_COMPLETION_HANDLERS
#define OPENA8DJ_REUSE_ISOC_COMPLETION_HANDLERS 0
#endif

#ifndef OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
#define OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS 0
#endif

#ifndef OPENA8DJ_ENABLE_LEGACY_OUT_SLOTS
#define OPENA8DJ_ENABLE_LEGACY_OUT_SLOTS 0
#endif

#ifndef OPENA8DJ_USB_QUEUE_QOS
#define OPENA8DJ_USB_QUEUE_QOS 0
#endif

#ifndef OPENA8DJ_ENABLE_OUTPUT_SAMPLE_TIME_FOLLOWER
#define OPENA8DJ_ENABLE_OUTPUT_SAMPLE_TIME_FOLLOWER 1
#endif

#ifndef OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
#define OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC 0
#endif

#ifndef OPENA8DJ_ENABLE_STREAM_KEEPALIVE
#define OPENA8DJ_ENABLE_STREAM_KEEPALIVE 1
#endif

#ifndef OPENA8DJ_STRICT_IDLE_SILENCE
#define OPENA8DJ_STRICT_IDLE_SILENCE 0
#endif

#ifndef OPENA8DJ_IDLE_PLAYBACK_GATE
#define OPENA8DJ_IDLE_PLAYBACK_GATE 0
#endif

#ifndef OPENA8DJ_IDLE_PLAYBACK_GATE_THRESHOLD
#define OPENA8DJ_IDLE_PLAYBACK_GATE_THRESHOLD 0.000001f
#endif

#ifndef OPENA8DJ_IDLE_PLAYBACK_GATE_HOLD_FRAMES
#define OPENA8DJ_IDLE_PLAYBACK_GATE_HOLD_FRAMES 0
#endif

#ifndef OPENA8DJ_OUTPUT_ZERO_FLOOR
#define OPENA8DJ_OUTPUT_ZERO_FLOOR 0.0f
#endif

#ifndef OPENA8DJ_OUTPUT_START_LATENCY_FRAMES
#define OPENA8DJ_OUTPUT_START_LATENCY_FRAMES 8192
#endif

#ifndef OPENA8DJ_OUTPUT_RESTART_LATENCY_FRAMES
#define OPENA8DJ_OUTPUT_RESTART_LATENCY_FRAMES 4096
#endif

#ifndef OPENA8DJ_OUTPUT_TARGET_LATENCY_FRAMES
#define OPENA8DJ_OUTPUT_TARGET_LATENCY_FRAMES 8192
#endif

#ifndef OPENA8DJ_OUTPUT_ELASTIC_HIGH_WATER_FRAMES
#define OPENA8DJ_OUTPUT_ELASTIC_HIGH_WATER_FRAMES 24576
#endif

#ifndef OPENA8DJ_ENABLE_OUTPUT_AMPLITUDE_STATS
#define OPENA8DJ_ENABLE_OUTPUT_AMPLITUDE_STATS 0
#endif

#ifndef OPENA8DJ_FAST_OUTPUT_PREFETCH_CLEAR
#define OPENA8DJ_FAST_OUTPUT_PREFETCH_CLEAR 0
#endif

#ifndef OPENA8DJ_ENABLE_UNROLLED_OUTPUT_PACK
#define OPENA8DJ_ENABLE_UNROLLED_OUTPUT_PACK 0
#endif

#ifndef OPENA8DJ_ENABLE_OUTPUT_WRITE_STATS
#define OPENA8DJ_ENABLE_OUTPUT_WRITE_STATS 1
#endif

#ifndef OPENA8DJ_ENABLE_HOT_STREAM_STATS
#define OPENA8DJ_ENABLE_HOT_STREAM_STATS 1
#endif

#ifndef OPENA8DJ_ENABLE_HOT_PATH_TIMING
#define OPENA8DJ_ENABLE_HOT_PATH_TIMING 0
#endif

#ifndef OPENA8DJ_HOT_STREAM_STATS_INTERVAL
#define OPENA8DJ_HOT_STREAM_STATS_INTERVAL 1
#endif

#ifndef OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
#define OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS 0
#endif

#ifndef OPENA8DJ_RESET_AUDIO_PARAMS_BEFORE_STREAM
#define OPENA8DJ_RESET_AUDIO_PARAMS_BEFORE_STREAM 1
#endif
#ifndef OPENA8DJ_AUDIO_PARAMS_RESET_WAIT_FOR_REPLY
#define OPENA8DJ_AUDIO_PARAMS_RESET_WAIT_FOR_REPLY 1
#endif
#ifndef OPENA8DJ_AUDIO_PARAMS_RESET_SETTLE_USEC
#define OPENA8DJ_AUDIO_PARAMS_RESET_SETTLE_USEC 0
#endif

#ifndef OPENA8DJ_CLOCK_DRIFT_TOLERANCE
#define OPENA8DJ_CLOCK_DRIFT_TOLERANCE 5
#endif

#ifndef OPENA8DJ_ENABLE_TRANSFER_LEDGER
#define OPENA8DJ_ENABLE_TRANSFER_LEDGER 0
#endif

#ifndef OPENA8DJ_ENABLE_PLAYBACK_PAYLOAD_GUARD
#define OPENA8DJ_ENABLE_PLAYBACK_PAYLOAD_GUARD 0
#endif

#ifndef OPENA8DJ_SELECT_ALT0_BEFORE_ALT1
#define OPENA8DJ_SELECT_ALT0_BEFORE_ALT1 0
#endif

static const uint16_t kVendorID = 0x17cc;
static const uint16_t kProductID = 0x1978;
static const uint8_t kEndpointControlOut = 0x01;
static const uint8_t kEndpointControlIn = 0x81;
static const uint8_t kEndpointIsoCapture = 0x82;
static const uint8_t kEndpointIsoPlayback = 0x06;
static const uint8_t kCommandGetDeviceInfo = 0x01;
static const uint8_t kCommandReadIO = 0x04;
static const uint8_t kCommandWriteIO = 0x05;
static const uint8_t kCommandAudioParams = 0x09;
static const uint8_t kCommandMidiRead = 0x06;
static const uint8_t kCommandMidiWrite = 0x07;
static const uint8_t kCommandAutoMsg = 0x0b;
static const uint8_t kInterfaceNumber = 0;
static const uint8_t kConfigurationValue = 1;
static const uint8_t kAlternateSetting = 1;
enum {
    kChannels = 8,
    kStreams = 4,
    kChannelsPerStream = 2,
    kBytesPerSample = 3,
    kBytesPerSampleUSB = 4,
    kOutputUSBBytesPerFrame = kStreams * kBytesPerSampleUSB * kChannelsPerStream,
    kIsoFramesPerTransfer = OPENA8DJ_ISO_FRAMES_PER_TRANSFER,
    kPlaybackBaseIsoFramesPerTransfer = OPENA8DJ_PLAYBACK_ISO_FRAMES_PER_TRANSFER,
    kPlaybackCoalesceTransfers = OPENA8DJ_PLAYBACK_COALESCE_TRANSFERS < 1 ? 1 : OPENA8DJ_PLAYBACK_COALESCE_TRANSFERS,
    kPlaybackIsoFramesPerTransfer = kPlaybackBaseIsoFramesPerTransfer * kPlaybackCoalesceTransfers,
    kCaptureIsoFramesPerTransfer = OPENA8DJ_CAPTURE_ISO_FRAMES_PER_TRANSFER,
    kPreparedUsbSlotsPerSubmit = OPENA8DJ_HAL_PREPARED_USB_SLOTS_PER_SUBMIT,
    kPreparedRuntimeEnabled = OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME ? 1 : 0,
    kPreparedRuntimeCaptureGeometry =
        kCaptureIsoFramesPerTransfer == (kIsoFramesPerTransfer * kPreparedUsbSlotsPerSubmit) ? 1 : 0,
    kPreparedRuntimePlaybackGeometry =
        kPlaybackIsoFramesPerTransfer == (kIsoFramesPerTransfer * kPreparedUsbSlotsPerSubmit) ? 1 : 0,
    kPreparedRuntimeGeometrySupported =
        kPreparedRuntimeEnabled && kPreparedRuntimeCaptureGeometry && kPreparedRuntimePlaybackGeometry,
    kPreparedRuntimeCaptureEnabled =
        kPreparedRuntimeEnabled && !OPENA8DJ_HAL_PREPARED_USB_PLAYBACK_ONLY_RUNTIME &&
        kPreparedRuntimeCaptureGeometry,
    kPreparedRuntimePlaybackEnabled =
        kPreparedRuntimeEnabled && kPreparedRuntimePlaybackGeometry,
    kIsoBytesPerFrame = 512,
    kUSBMicroframesPerSecond = 8000,
    kCaptureQueueDepth = OPENA8DJ_CAPTURE_QUEUE_DEPTH,
    kPlaybackQueueTarget = OPENA8DJ_PLAYBACK_QUEUE_TARGET,
    kPlaybackQueueMax = OPENA8DJ_PLAYBACK_QUEUE_TARGET * 2,
    kCapturePacedOutputLead = OPENA8DJ_CAPTURE_PACED_OUT_LEAD,
    kInputMaxLatencyFrames = OPENA8DJ_INPUT_MAX_LATENCY_FRAMES,
    kIdlePlaybackGateHoldFrames = OPENA8DJ_IDLE_PLAYBACK_GATE_HOLD_FRAMES,
    kRingFrames = 32768,
    kOutputPrefetchFrames = OPENA8DJ_OUTPUT_PREFETCH_FRAMES,
    kOutputStartLatencyFrames = OPENA8DJ_OUTPUT_START_LATENCY_FRAMES,
    kOutputRestartLatencyFrames = OPENA8DJ_OUTPUT_RESTART_LATENCY_FRAMES,
    kOutputTargetLatencyFrames = OPENA8DJ_OUTPUT_TARGET_LATENCY_FRAMES,
    kOutputElasticHighWaterFrames = OPENA8DJ_OUTPUT_ELASTIC_HIGH_WATER_FRAMES,
    kOutputReplayHoldFrames = 8,
    kOutputMaxReplayFrames = 192,
    kOutputStatsFlushTransferInterval = 16,
    kTransferLedgerCapacity = 131072,
    kOutputSampleTimeJitterToleranceFrames = 1024,
    kPlaybackScheduleLeadFrames = 100,
    kPlaybackScheduleMaxLeadFrames = kPlaybackScheduleLeadFrames + (kPlaybackQueueTarget * kPlaybackIsoFramesPerTransfer) + 64,
    kPlaybackScheduleFallbackThreshold = 64,
    kClockDriftTolerance = OPENA8DJ_CLOCK_DRIFT_TOLERANCE,
    kA8DJControlStateBytes = 6
};

enum {
    kInputTransformPairMask = 0x0f
};

static const uint32_t kInputSourceIdentityMap = 0x3210;
static const uint8_t kInputMode2LeftFirstStreamMask = (1u << 1) | (1u << 3);

static const char *kIPCSocketPath = "/tmp/opena8dj-control.sock";
#if OPENA8DJ_ENABLE_STREAM_KEEPALIVE
static const uint64_t kStreamKeepaliveIntervalNsec = 250000000ull;
static const uint64_t kStreamKeepaliveLeewayNsec = 50000000ull;
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
enum {
    kDiagnosticCaptureMaxFrames = 1200000,
    kDiagnosticEventMaxCount = 262144
};
static const uint64_t kDiagnosticPackedMaxBytes = (uint64_t)kDiagnosticCaptureMaxFrames * kStreams * kBytesPerSampleUSB;
#ifndef OPENA8DJ_DIAGNOSTIC_DIR_DEFAULT
#define OPENA8DJ_DIAGNOSTIC_DIR_DEFAULT "/tmp"
#endif
static const char *kDefaultDiagnosticDir = OPENA8DJ_DIAGNOSTIC_DIR_DEFAULT;
#endif

enum {
    kIPCVersion = 1,
    kIPCMagic = 0x4a443841, /* "A8DJ" little-endian */
    kIPCTypeHello = 1,
    kIPCTypeMidiToDevice = 2,
    kIPCTypeMidiFromDevice = 3,
    kIPCTypeControlGet = 4,
    kIPCTypeControlSet = 5,
    kIPCTypeControlState = 6,
    kIPCTypeStatus = 7,
    kIPCTypeInputStatsGet = 8,
    kIPCTypeInputStats = 9,
    kIPCTypeStreamStatsGet = 10,
    kIPCTypeStreamStats = 11,
    kIPCTypeTransferLedgerGet = 12,
    kIPCTypeTransferLedger = 13
};

typedef struct OpenA8DJIPCHeader {
    uint32_t magic;
    uint8_t version;
    uint8_t type;
    uint16_t length;
} __attribute__((packed)) OpenA8DJIPCHeader;

static dispatch_queue_attr_t OpenA8DJUSBQueueAttributes(void)
{
#if OPENA8DJ_USB_QUEUE_QOS >= 2
    return dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                   QOS_CLASS_USER_INTERACTIVE,
                                                   0);
#elif OPENA8DJ_USB_QUEUE_QOS == 1
    return dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                   QOS_CLASS_USER_INITIATED,
                                                   0);
#else
    return DISPATCH_QUEUE_SERIAL;
#endif
}

typedef struct OpenA8DJControlPayload {
    uint8_t inputMode;
    uint8_t gndLiftTCVinyl;
    uint8_t gndLiftTCCDLine;
    uint8_t gndLiftPhono;
    uint8_t softwareLock;
    uint8_t inputSwapMask;
    uint8_t inputInvertLeftMask;
    uint8_t inputInvertRightMask;
    uint8_t inputSource[kStreams];
    uint8_t inputDecodeEnabled;
} __attribute__((packed)) OpenA8DJControlPayload;

typedef struct OpenA8DJInputTransformConfig {
    uint8_t swapMask;
    uint8_t invertLeftMask;
    uint8_t invertRightMask;
    uint8_t inputMode;
    uint32_t sourceMap;
} OpenA8DJInputTransformConfig;

typedef struct OpenA8DJInputStatsPayload {
    uint64_t frames[kStreams];
    double leftSquare[kStreams];
    double rightSquare[kStreams];
    double cross[kStreams];
    double leftPeak[kStreams];
    double rightPeak[kStreams];
} __attribute__((packed)) OpenA8DJInputStatsPayload;

static void InputStatsAddSample(OpenA8DJInputStatsPayload *stats,
                                uint32_t stream,
                                float left,
                                float right)
{
    if (stats == NULL || stream >= kStreams) {
        return;
    }
    double l = left;
    double r = right;
    double la = fabs(l);
    double ra = fabs(r);
    stats->frames[stream]++;
    stats->leftSquare[stream] += l * l;
    stats->rightSquare[stream] += r * r;
    stats->cross[stream] += l * r;
    if (la > stats->leftPeak[stream]) {
        stats->leftPeak[stream] = la;
    }
    if (ra > stats->rightPeak[stream]) {
        stats->rightPeak[stream] = ra;
    }
}

static float OpenA8DJClampInputSample(float sample)
{
    if (sample > 1.0f) {
        return 1.0f;
    }
    if (sample < -1.0f) {
        return -1.0f;
    }
    return sample;
}

static float OpenA8DJAbsInputSample(float sample)
{
    return sample < 0.0f ? -sample : sample;
}

static bool InputStatsHasSamples(const OpenA8DJInputStatsPayload *stats)
{
    if (stats == NULL) {
        return false;
    }
    for (uint32_t stream = 0; stream < kStreams; stream++) {
        if (stats->frames[stream] > 0) {
            return true;
        }
    }
    return false;
}

static void InputStatsMerge(OpenA8DJInputStatsPayload *dst,
                            const OpenA8DJInputStatsPayload *src)
{
    if (dst == NULL || src == NULL) {
        return;
    }
    for (uint32_t stream = 0; stream < kStreams; stream++) {
        dst->frames[stream] += src->frames[stream];
        dst->leftSquare[stream] += src->leftSquare[stream];
        dst->rightSquare[stream] += src->rightSquare[stream];
        dst->cross[stream] += src->cross[stream];
        if (src->leftPeak[stream] > dst->leftPeak[stream]) {
            dst->leftPeak[stream] = src->leftPeak[stream];
        }
        if (src->rightPeak[stream] > dst->rightPeak[stream]) {
            dst->rightPeak[stream] = src->rightPeak[stream];
        }
    }
}

typedef struct OpenA8DJStreamStatsPayload {
    uint8_t streaming;
    uint8_t clockAnchorValid;
    uint8_t playbackExplicitScheduling;
    uint8_t reserved;
    uint32_t outputRingFrames;
    uint32_t outputTargetLatencyFrames;
    uint32_t outputByteInFrame;
    uint32_t playbackLeadFrames;
    uint32_t logicalIsoFramesPerTransfer;
    uint32_t captureIsoFramesPerTransfer;
    uint32_t playbackBaseIsoFramesPerTransfer;
    uint32_t playbackIsoFramesPerTransfer;
    uint32_t playbackCoalesceTransfers;
    uint32_t captureQueueDepth;
    uint32_t playbackQueueTarget;
    uint32_t playbackTransfersInFlight;
    double sampleRate;
    double clockSampleTime;
    uint64_t clockHostTime;
    uint64_t clockUSBTime;
    uint64_t clockUSBFrameNumber;
    uint64_t clockUSBFrameHostTime;
    double clockHostTicksPerUSBFrame;
    uint64_t clockUSBFrameSamples;
    uint64_t clockUSBFrameResyncs;
    uint64_t clockSeed;
    uint64_t clockFramesObserved;
    uint64_t clockAcceptedAnchors;
    uint64_t clockRejectedAnchors;
    uint64_t clockAnchorResets;
    uint64_t captureTransfers;
    uint64_t playbackTransfers;
    uint64_t captureTransactions;
    uint64_t playbackTransactions;
    uint64_t captureBytes;
    uint64_t playbackBytes;
    uint64_t captureTransactionFailures;
    uint64_t playbackTransactionFailures;
    uint64_t captureShortTransfers;
    uint64_t playbackShortTransfers;
    uint64_t filteredCaptureTransactions;
    uint64_t captureQueueFailures;
    uint64_t playbackQueueFailures;
    uint64_t outputFramesWritten;
    uint64_t outputFramesRead;
    uint64_t outputUnderruns;
    uint64_t outputActiveUnderruns;
    uint64_t outputStartupSilenceFrames;
    uint64_t outputRingOverruns;
    uint64_t outputElasticDrops;
    uint64_t outputElasticReplays;
    uint64_t outputTimelineResets;
    uint64_t playbackReschedules;
    uint64_t playbackNextFrameNumber;
    uint64_t playbackScheduleResets;
    uint64_t playbackScheduleTooOld;
    uint64_t playbackScheduleTooNew;
    uint64_t playbackScheduleOutOfWindow;
    uint64_t playbackScheduleFallbacks;
    uint64_t playbackQueueFailureLastStatus;
    uint64_t playbackQueueFailureNoError;
    uint64_t playbackQueueFailureTooOld;
    uint64_t playbackQueueFailureTooNew;
    uint64_t playbackQueueFailureOther;
    uint64_t playbackQueueFailureExplicit;
    uint64_t playbackQueueFailureConsumedFrames;
    uint64_t playbackQueueFailureStartupSilenceFrames;
    uint64_t inputCheckErrors;
    uint64_t outputPanicFlags;
    double outputPeak;
    uint64_t outputNearClipSamples;
    uint64_t outputClippedSamples;
    uint64_t captureStatusFailures;
    uint64_t captureZeroCompleteTransactions;
    uint64_t captureExpectedTransactions;
    uint64_t captureOtherByteCountTransactions;
    uint64_t captureCompletionDeltaMin;
    uint64_t captureCompletionDeltaMax;
    uint64_t captureCompletionDeltaSum;
    uint64_t captureCompletionDeltaSamples;
    uint64_t playbackCompletionDeltaMin;
    uint64_t playbackCompletionDeltaMax;
    uint64_t playbackCompletionDeltaSum;
    uint64_t playbackCompletionDeltaSamples;
    uint64_t captureToPlaybackQueueDeltaMin;
    uint64_t captureToPlaybackQueueDeltaMax;
    uint64_t captureToPlaybackQueueDeltaSum;
    uint64_t captureToPlaybackQueueDeltaSamples;
    uint64_t cadenceExpectedTransferTicks;
    uint64_t captureCompletionDeltaOutliers;
    uint64_t captureCompletionDeltaOutlierMax;
    uint64_t captureCompletionDeltaOutlierSum;
    uint64_t playbackCompletionDeltaOutliers;
    uint64_t playbackCompletionDeltaOutlierMax;
    uint64_t playbackCompletionDeltaOutlierSum;
    uint64_t captureToPlaybackQueueDeltaOutliers;
    uint64_t captureToPlaybackQueueDeltaOutlierMax;
    uint64_t captureToPlaybackQueueDeltaOutlierSum;
    uint64_t captureUSBTimestampDeltaMin;
    uint64_t captureUSBTimestampDeltaMax;
    uint64_t captureUSBTimestampDeltaSum;
    uint64_t captureUSBTimestampDeltaSamples;
    uint64_t captureUSBTimestampOutOfOrder;
    uint64_t captureUSBTimestampRepeated;
    uint64_t captureUSBTimestampZero;
    uint64_t captureRequestCountMin;
    uint64_t captureRequestCountMax;
    uint64_t captureRequestCountSum;
    uint64_t captureRequestCountSamples;
    uint64_t captureCompleteCountMin;
    uint64_t captureCompleteCountMax;
    uint64_t captureCompleteCountSum;
    uint64_t captureCompleteCountSamples;
    uint64_t captureOffsetMin;
    uint64_t captureOffsetMax;
    uint64_t captureOffsetSum;
    uint64_t captureOffsetSamples;
    uint64_t captureLayoutSignatureSum;
    uint64_t playbackQueueAttempts;
    uint64_t playbackQueueBytesMin;
    uint64_t playbackQueueBytesMax;
    uint64_t playbackQueueBytesSum;
    uint64_t playbackQueueBytesSamples;
    uint64_t playbackQueueTransactionsMin;
    uint64_t playbackQueueTransactionsMax;
    uint64_t playbackQueueTransactionsSum;
    uint64_t playbackQueueTransactionsSamples;
    uint64_t playbackQueueRequestCountMin;
    uint64_t playbackQueueRequestCountMax;
    uint64_t playbackQueueRequestCountSum;
    uint64_t playbackQueueRequestCountSamples;
    uint64_t playbackQueueLayoutSignatureSum;
    uint64_t playbackInFlightAtQueueMin;
    uint64_t playbackInFlightAtQueueMax;
    uint64_t playbackInFlightAtQueueSum;
    uint64_t playbackInFlightAtQueueSamples;
    uint64_t playbackInFlightAtCompletionMin;
    uint64_t playbackInFlightAtCompletionMax;
    uint64_t playbackInFlightAtCompletionSum;
    uint64_t playbackInFlightAtCompletionSamples;
    uint64_t playbackCompleteCountMin;
    uint64_t playbackCompleteCountMax;
    uint64_t playbackCompleteCountSum;
    uint64_t playbackCompleteCountSamples;
    uint64_t playbackRequestCountMin;
    uint64_t playbackRequestCountMax;
    uint64_t playbackRequestCountSum;
    uint64_t playbackRequestCountSamples;
    uint64_t playbackZeroCompleteTransactions;
    uint64_t playbackLayoutSignatureSum;
    uint64_t outputLateWriteFrames;
    uint64_t outputLateWriteBatches;
    uint64_t captureTransferPoolFallbackAllocations;
    uint64_t playbackTransferPoolFallbackAllocations;
    uint64_t transferLedgerCapacity;
    uint64_t transferLedgerEntriesWritten;
    uint64_t transferLedgerEntriesOverwritten;
    uint64_t transferLedgerCaptureQueueEntries;
    uint64_t transferLedgerCaptureCompleteEntries;
    uint64_t transferLedgerPlaybackQueueEntries;
    uint64_t transferLedgerPlaybackCompleteEntries;
    uint64_t transferLedgerPlaybackImplicitFirstFrameNumbers;
    uint64_t transferLedgerPlaybackFirstFrameMin;
    uint64_t transferLedgerPlaybackFirstFrameMax;
    uint64_t transferLedgerOutputReadFrames;
    uint64_t transferLedgerOutputStartupSilenceFrames;
    uint64_t transferLedgerOutputActiveUnderrunFrames;
    uint64_t transferLedgerOutputElasticDropFrames;
    uint64_t transferLedgerOutputElasticReplayFrames;
    uint64_t playbackPayloadGuardChecks;
    uint64_t playbackPayloadGuardMismatches;
    uint64_t playbackTransfersSubmitted;
    uint64_t playbackTransfersCompletedRaw;
    uint64_t captureTransfersCompletedRaw;
    uint64_t hotPathCaptureHandlerTicksMin;
    uint64_t hotPathCaptureHandlerTicksMax;
    uint64_t hotPathCaptureHandlerTicksSum;
    uint64_t hotPathCaptureHandlerTicksSamples;
    uint64_t hotPathCaptureDecodeTicksMin;
    uint64_t hotPathCaptureDecodeTicksMax;
    uint64_t hotPathCaptureDecodeTicksSum;
    uint64_t hotPathCaptureDecodeTicksSamples;
    uint64_t hotPathCaptureRequeueTicksMin;
    uint64_t hotPathCaptureRequeueTicksMax;
    uint64_t hotPathCaptureRequeueTicksSum;
    uint64_t hotPathCaptureRequeueTicksSamples;
    uint64_t hotPathCaptureEnqueueTicksMin;
    uint64_t hotPathCaptureEnqueueTicksMax;
    uint64_t hotPathCaptureEnqueueTicksSum;
    uint64_t hotPathCaptureEnqueueTicksSamples;
    uint64_t hotPathPlaybackQueueTicksMin;
    uint64_t hotPathPlaybackQueueTicksMax;
    uint64_t hotPathPlaybackQueueTicksSum;
    uint64_t hotPathPlaybackQueueTicksSamples;
    uint64_t hotPathPlaybackFillTicksMin;
    uint64_t hotPathPlaybackFillTicksMax;
    uint64_t hotPathPlaybackFillTicksSum;
    uint64_t hotPathPlaybackFillTicksSamples;
    uint64_t hotPathPlaybackEnqueueTicksMin;
    uint64_t hotPathPlaybackEnqueueTicksMax;
    uint64_t hotPathPlaybackEnqueueTicksSum;
    uint64_t hotPathPlaybackEnqueueTicksSamples;
    uint64_t hotPathPlaybackCompletionTicksMin;
    uint64_t hotPathPlaybackCompletionTicksMax;
    uint64_t hotPathPlaybackCompletionTicksSum;
    uint64_t hotPathPlaybackCompletionTicksSamples;
    uint64_t captureTransfersSubmitted;
    uint64_t captureSubmitAttempts;
    uint64_t playbackSubmitAttempts;
    uint64_t preparedRuntimeSubmitCalls;
    uint64_t preparedRuntimeCaptureSubmitCalls;
    uint64_t preparedRuntimePlaybackSubmitCalls;
    uint64_t preparedRuntimeCompletionCalls;
    uint64_t preparedRuntimeCaptureCompletionCalls;
    uint64_t preparedRuntimePlaybackCompletionCalls;
    uint64_t preparedRuntimeCancelCalls;
    uint64_t preparedRuntimeSubmitFailures;
    uint64_t preparedRuntimeLiveLimitFailures;
    uint64_t preparedRuntimeDescriptorMismatches;
    uint64_t preparedRuntimeFallbackAllocations;
    uint64_t preparedRuntimeInvalidCompletions;
    uint64_t preparedRuntimeStaleCompletions;
    uint64_t preparedRuntimeLateCompletionsAfterCancel;
    uint64_t preparedRuntimeLiveRequests;
    uint64_t preparedRuntimeMaxLiveRequests;
    uint64_t preparedRuntimeSubmittedFrames;
    uint64_t preparedRuntimeCompletedFrames;
    uint64_t preparedRuntimeCancelledFrames;
    uint64_t preparedRuntimeSubmittedBytes;
    uint64_t preparedRuntimeCompletedBytes;
    uint64_t preparedRuntimeCancelledBytes;
    uint64_t preparedPlaybackRejectBridgeNull;
    uint64_t preparedPlaybackRejectTransactionCount;
    uint64_t preparedPlaybackRejectModulo;
    uint64_t preparedPlaybackRejectTransactionCountSum;
    uint64_t preparedPlaybackRejectDataBytesSum;
    uint64_t captureRingWriteCalls;
    uint64_t captureRingDroppedFrames;
    uint64_t captureRingShortReadFrames;
    uint64_t captureRingDepthAtRead;
    uint64_t captureRingPeakDepthAtRead;
    uint64_t captureRingTimedReads;
    uint64_t captureRingAgeTicks;
    uint64_t captureRingPeakAgeTicks;
    double captureRingTicksPerSecond;
    uint64_t captureNominalSizeTransactions;
    uint64_t captureAlternateSizeTransactions;
    uint64_t captureRejectedSizeTransactions;
} __attribute__((packed)) OpenA8DJStreamStatsPayload;

typedef struct OpenA8DJOutputFillStats {
    uint64_t framesRead;
    uint64_t underruns;
    uint64_t activeUnderruns;
    uint64_t startupSilenceFrames;
    uint64_t elasticDrops;
    uint64_t elasticReplays;
    double peak;
    uint64_t nearClipSamples;
    uint64_t clippedSamples;
} OpenA8DJOutputFillStats;

typedef enum OpenA8DJTransferLedgerEvent {
    kTransferLedgerCaptureQueue = 1,
    kTransferLedgerCaptureComplete = 2,
    kTransferLedgerPlaybackQueue = 3,
    kTransferLedgerPlaybackComplete = 4
} OpenA8DJTransferLedgerEvent;

typedef struct OpenA8DJTransferLedgerEntry {
    uint64_t sequence;
    uint64_t hostTime;
    uint64_t firstFrameNumber;
    uint64_t outputReadStartFrame;
    uint64_t outputReadEndFrame;
    uint64_t transferBytes;
    uint64_t completedBytes;
    uint64_t failedTransactions;
    uint64_t shortTransactions;
    uint64_t outputFramesRead;
    uint64_t outputStartupSilenceFrames;
    uint64_t outputActiveUnderrunFrames;
    uint64_t outputElasticDropFrames;
    uint64_t outputElasticReplayFrames;
    uint32_t event;
    uint32_t transactionCount;
    uint32_t inFlight;
    uint32_t status;
    uint32_t pooled;
    uint32_t reserved;
} OpenA8DJTransferLedgerEntry;

typedef struct OpenA8DJTransferLedgerSnapshot {
    uint64_t sequence;
    uint64_t overwritten;
    uint64_t captureQueueEntries;
    uint64_t captureCompleteEntries;
    uint64_t playbackQueueEntries;
    uint64_t playbackCompleteEntries;
    uint64_t playbackImplicitFirstFrameNumbers;
    uint64_t playbackFirstFrameMin;
    uint64_t playbackFirstFrameMax;
    uint64_t outputReadFrames;
    uint64_t outputStartupSilenceFrames;
    uint64_t outputActiveUnderrunFrames;
    uint64_t outputElasticDropFrames;
    uint64_t outputElasticReplayFrames;
} OpenA8DJTransferLedgerSnapshot;

typedef struct OpenA8DJTransferLedgerRequest {
    uint32_t maxEntries;
    uint32_t reserved;
    uint64_t startSequence;
} __attribute__((packed)) OpenA8DJTransferLedgerRequest;

typedef struct OpenA8DJTransferLedgerDumpHeader {
    uint64_t latestSequence;
    uint64_t overwritten;
    uint64_t startSequence;
    uint32_t capacity;
    uint32_t count;
    uint32_t entrySize;
    uint32_t reserved;
} __attribute__((packed)) OpenA8DJTransferLedgerDumpHeader;

enum {
    kTransferLedgerIPCMaxPayloadBytes = 4096,
    kTransferLedgerIPCMaxEntries =
        (kTransferLedgerIPCMaxPayloadBytes - (int)sizeof(OpenA8DJTransferLedgerDumpHeader)) /
        (int)sizeof(OpenA8DJTransferLedgerEntry)
};

#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
typedef struct OpenA8DJDiagnosticEvent {
    uint64_t hostTime;
    int64_t frameNumber;
    uint32_t count;
    uint16_t type;
    uint16_t flags;
    uint32_t value;
    uint32_t extra;
} __attribute__((packed)) OpenA8DJDiagnosticEvent;

enum {
    kDiagnosticEventWrite = 1,
    kDiagnosticEventReadAnomaly = 2,
    kDiagnosticEventPackedTransfer = 3
};

enum {
    kDiagnosticFlagSampleTimeValid = 1u << 0,
    kDiagnosticFlagTimelineReset = 1u << 1,
    kDiagnosticFlagDropped = 1u << 2,
    kDiagnosticFlagHaveFrame = 1u << 3,
    kDiagnosticFlagStartupSilence = 1u << 4,
    kDiagnosticFlagReplayedFrame = 1u << 5,
    kDiagnosticFlagExplicitSchedule = 1u << 6
};

static const char *DiagnosticEventName(uint16_t type)
{
    switch (type) {
        case kDiagnosticEventWrite:
            return "write";
        case kDiagnosticEventReadAnomaly:
            return "read-anomaly";
        case kDiagnosticEventPackedTransfer:
            return "packed-transfer";
        default:
            return "unknown";
    }
}

static const char *DiagnosticEventTimelineName(const OpenA8DJDiagnosticEvent *event)
{
    if (event == NULL) {
        return "unknown";
    }
    switch (event->type) {
        case kDiagnosticEventWrite:
            return "core-audio-sample-time";
        case kDiagnosticEventReadAnomaly:
            return "output-served-frame";
        case kDiagnosticEventPackedTransfer:
            return (event->flags & kDiagnosticFlagExplicitSchedule) ?
                "usb-frame-number" : "unscheduled-transfer";
        default:
            return "unknown";
    }
}
#endif

typedef struct CaiaqDeviceSpec {
    uint16_t fwVersion;
    uint8_t hwSubtype;
    uint8_t numErp;
    uint8_t numAnalogIn;
    uint8_t numDigitalIn;
    uint8_t numDigitalOut;
    uint8_t numAnalogAudioOut;
    uint8_t numAnalogAudioIn;
    uint8_t numDigitalAudioOut;
    uint8_t numDigitalAudioIn;
    uint8_t numMidiOut;
    uint8_t numMidiIn;
    uint8_t dataAlignment;
} __attribute__((packed)) CaiaqDeviceSpec;

typedef struct CaptureRingStats {
    uint64_t writeCalls;
    uint64_t droppedFrames;
    uint64_t shortReadFrames;
    uint64_t depthAtRead;
    uint64_t peakDepthAtRead;
    uint64_t timedReads;
    uint64_t ageTicks;
    uint64_t peakAgeTicks;
} CaptureRingStats;

typedef struct FloatRing {
    pthread_mutex_t mutex;
    float *data;
    uint32_t capacityFrames;
    uint32_t channels;
    uint32_t readFrame;
    uint32_t writeFrame;
    uint32_t availableFrames;
#if !OPENA8DJ_INPUT_SPSC_RING
    uint64_t *captureTimestamps;
    CaptureRingStats captureStats;
#endif
#if OPENA8DJ_INPUT_SPSC_RING
    atomic_uint_fast64_t readCounter;
    atomic_uint_fast64_t writeCounter;
#endif
} FloatRing;

typedef struct OutputTimelineRing {
    pthread_mutex_t mutex;
    float *data;
    int64_t *frameNumbers;
    uint32_t capacityFrames;
    uint32_t channels;
    int64_t readFrame;
    int64_t firstWrittenFrame;
    int64_t maxWrittenFrame;
    bool hasWritten;
} OutputTimelineRing;

static void USBTrace(const char *format, ...)
{
#if OPENA8DJ_ENABLE_TRACE
    FILE *file = fopen("/tmp/opena8dj-usb.log", "a");
    if (file == NULL) {
        return;
    }
    va_list args;
    va_start(args, format);
    vfprintf(file, format, args);
    va_end(args);
    fputc('\n', file);
    fclose(file);
#else
    (void)format;
#endif
}

static const char *NSErrorText(NSError *error)
{
    const char *text = error.localizedDescription.UTF8String;
    return text != NULL ? text : "";
}

static double MachTicksPerSecond(void)
{
    static mach_timebase_info_data_t timebase;
    if (timebase.denom == 0) {
        (void)mach_timebase_info(&timebase);
    }
    if (timebase.numer == 0) {
        return 0.0;
    }
    return 1000000000.0 * (double)timebase.denom / (double)timebase.numer;
}

static uint64_t ExpectedIsoTransferTicksForFrames(uint32_t isoFrames)
{
    double ticksPerSecond = MachTicksPerSecond();
    double ticks = (ticksPerSecond * (double)isoFrames) / 8000.0;
    return ticks > 0.0 ? (uint64_t)llround(ticks) : 0;
}

static uint64_t ExpectedCaptureIsoTransferTicks(void)
{
    return ExpectedIsoTransferTicksForFrames(kCaptureIsoFramesPerTransfer);
}

static uint64_t __attribute__((unused)) ExpectedPlaybackIsoTransferTicks(void)
{
    return ExpectedIsoTransferTicksForFrames(kPlaybackIsoFramesPerTransfer);
}

#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
static void AtomicMaxValue(atomic_uint_fast64_t *value, uint64_t candidate)
{
    uint_fast64_t current = atomic_load_explicit(value, memory_order_relaxed);
    while (candidate > current &&
           !atomic_compare_exchange_weak_explicit(value,
                                                  &current,
                                                  candidate,
                                                  memory_order_relaxed,
                                                  memory_order_relaxed)) {
    }
}

static void AtomicMinObservedValue(atomic_uint_fast64_t *value,
                                   atomic_uint_fast64_t *samples,
                                   uint64_t candidate)
{
    uint_fast64_t oldSamples = atomic_fetch_add_explicit(samples, 1, memory_order_relaxed);
    if (oldSamples == 0) {
        atomic_store_explicit(value, candidate, memory_order_relaxed);
        return;
    }
    uint_fast64_t current = atomic_load_explicit(value, memory_order_relaxed);
    while (candidate < current &&
           !atomic_compare_exchange_weak_explicit(value,
                                                  &current,
                                                  candidate,
                                                  memory_order_relaxed,
                                                  memory_order_relaxed)) {
    }
}
#endif

#if OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
typedef struct OpenA8DJAtomicTimingStats {
    atomic_uint_fast64_t min;
    atomic_uint_fast64_t max;
    atomic_uint_fast64_t sum;
    atomic_uint_fast64_t samples;
} OpenA8DJAtomicTimingStats;

typedef struct OpenA8DJAtomicTimingSnapshot {
    uint64_t min;
    uint64_t max;
    uint64_t sum;
    uint64_t samples;
} OpenA8DJAtomicTimingSnapshot;

typedef struct OpenA8DJAtomicStreamStats {
    atomic_uint_fast64_t captureTransfers;
    atomic_uint_fast64_t playbackTransfers;
    atomic_uint_fast64_t captureTransactions;
    atomic_uint_fast64_t playbackTransactions;
    atomic_uint_fast64_t captureBytes;
    atomic_uint_fast64_t playbackBytes;
    atomic_uint_fast64_t captureTransactionFailures;
    atomic_uint_fast64_t playbackTransactionFailures;
    atomic_uint_fast64_t captureShortTransfers;
    atomic_uint_fast64_t playbackShortTransfers;
    atomic_uint_fast64_t filteredCaptureTransactions;
    atomic_uint_fast64_t captureStatusFailures;
    atomic_uint_fast64_t captureZeroCompleteTransactions;
    atomic_uint_fast64_t captureExpectedTransactions;
    atomic_uint_fast64_t captureOtherByteCountTransactions;
    OpenA8DJAtomicTimingStats captureCompletionDelta;
    OpenA8DJAtomicTimingStats playbackCompletionDelta;
    OpenA8DJAtomicTimingStats captureToPlaybackQueueDelta;
} OpenA8DJAtomicStreamStats;

static void AtomicTimingReset(OpenA8DJAtomicTimingStats *timing)
{
    atomic_store_explicit(&timing->min, 0, memory_order_relaxed);
    atomic_store_explicit(&timing->max, 0, memory_order_relaxed);
    atomic_store_explicit(&timing->sum, 0, memory_order_relaxed);
    atomic_store_explicit(&timing->samples, 0, memory_order_relaxed);
}

static void AtomicTimingRecord(OpenA8DJAtomicTimingStats *timing, uint64_t value)
{
    uint_fast64_t oldSamples = atomic_fetch_add_explicit(&timing->samples,
                                                         1,
                                                         memory_order_relaxed);
    if (oldSamples == 0) {
        atomic_store_explicit(&timing->min, value, memory_order_relaxed);
    } else {
        uint_fast64_t currentMin = atomic_load_explicit(&timing->min, memory_order_relaxed);
        while (value < currentMin &&
               !atomic_compare_exchange_weak_explicit(&timing->min,
                                                      &currentMin,
                                                      value,
                                                      memory_order_relaxed,
                                                      memory_order_relaxed)) {
        }
    }
    uint_fast64_t currentMax = atomic_load_explicit(&timing->max, memory_order_relaxed);
    while (value > currentMax &&
           !atomic_compare_exchange_weak_explicit(&timing->max,
                                                  &currentMax,
                                                  value,
                                                  memory_order_relaxed,
                                                  memory_order_relaxed)) {
    }
    atomic_fetch_add_explicit(&timing->sum, value, memory_order_relaxed);
}

static OpenA8DJAtomicTimingSnapshot AtomicTimingSnapshot(const OpenA8DJAtomicTimingStats *timing)
{
    OpenA8DJAtomicTimingSnapshot snapshot;
    snapshot.min = atomic_load_explicit(&timing->min, memory_order_relaxed);
    snapshot.max = atomic_load_explicit(&timing->max, memory_order_relaxed);
    snapshot.sum = atomic_load_explicit(&timing->sum, memory_order_relaxed);
    snapshot.samples = atomic_load_explicit(&timing->samples, memory_order_relaxed);
    return snapshot;
}

static void AtomicStreamStatsReset(OpenA8DJAtomicStreamStats *stats)
{
    atomic_store_explicit(&stats->captureTransfers, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->playbackTransfers, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureTransactions, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->playbackTransactions, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureBytes, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->playbackBytes, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureTransactionFailures, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->playbackTransactionFailures, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureShortTransfers, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->playbackShortTransfers, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->filteredCaptureTransactions, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureStatusFailures, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureZeroCompleteTransactions, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureExpectedTransactions, 0, memory_order_relaxed);
    atomic_store_explicit(&stats->captureOtherByteCountTransactions, 0, memory_order_relaxed);
    AtomicTimingReset(&stats->captureCompletionDelta);
    AtomicTimingReset(&stats->playbackCompletionDelta);
    AtomicTimingReset(&stats->captureToPlaybackQueueDelta);
}

static void AtomicStreamStatsApplySnapshot(OpenA8DJStreamStatsPayload *payload,
                                           const OpenA8DJAtomicStreamStats *stats)
{
    payload->captureTransfers =
        atomic_load_explicit(&stats->captureTransfers, memory_order_relaxed);
    payload->playbackTransfers =
        atomic_load_explicit(&stats->playbackTransfers, memory_order_relaxed);
    payload->captureTransactions =
        atomic_load_explicit(&stats->captureTransactions, memory_order_relaxed);
    payload->playbackTransactions =
        atomic_load_explicit(&stats->playbackTransactions, memory_order_relaxed);
    payload->captureBytes = atomic_load_explicit(&stats->captureBytes, memory_order_relaxed);
    payload->playbackBytes = atomic_load_explicit(&stats->playbackBytes, memory_order_relaxed);
    payload->captureTransactionFailures =
        atomic_load_explicit(&stats->captureTransactionFailures, memory_order_relaxed);
    payload->playbackTransactionFailures =
        atomic_load_explicit(&stats->playbackTransactionFailures, memory_order_relaxed);
    payload->captureShortTransfers =
        atomic_load_explicit(&stats->captureShortTransfers, memory_order_relaxed);
    payload->playbackShortTransfers =
        atomic_load_explicit(&stats->playbackShortTransfers, memory_order_relaxed);
    payload->filteredCaptureTransactions =
        atomic_load_explicit(&stats->filteredCaptureTransactions, memory_order_relaxed);
    payload->captureStatusFailures =
        atomic_load_explicit(&stats->captureStatusFailures, memory_order_relaxed);
    payload->captureZeroCompleteTransactions =
        atomic_load_explicit(&stats->captureZeroCompleteTransactions, memory_order_relaxed);
    payload->captureExpectedTransactions =
        atomic_load_explicit(&stats->captureExpectedTransactions, memory_order_relaxed);
    payload->captureOtherByteCountTransactions =
        atomic_load_explicit(&stats->captureOtherByteCountTransactions, memory_order_relaxed);
    OpenA8DJAtomicTimingSnapshot timing =
        AtomicTimingSnapshot(&stats->captureCompletionDelta);
    payload->captureCompletionDeltaMin = timing.min;
    payload->captureCompletionDeltaMax = timing.max;
    payload->captureCompletionDeltaSum = timing.sum;
    payload->captureCompletionDeltaSamples = timing.samples;
    timing = AtomicTimingSnapshot(&stats->playbackCompletionDelta);
    payload->playbackCompletionDeltaMin = timing.min;
    payload->playbackCompletionDeltaMax = timing.max;
    payload->playbackCompletionDeltaSum = timing.sum;
    payload->playbackCompletionDeltaSamples = timing.samples;
    timing = AtomicTimingSnapshot(&stats->captureToPlaybackQueueDelta);
    payload->captureToPlaybackQueueDeltaMin = timing.min;
    payload->captureToPlaybackQueueDeltaMax = timing.max;
    payload->captureToPlaybackQueueDeltaSum = timing.sum;
    payload->captureToPlaybackQueueDeltaSamples = timing.samples;
}
#endif

#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
static uint64_t CadenceOutlierThresholdTicks(uint64_t expected)
{
    return expected > 0 ? expected * 2 : 0;
}

typedef struct OpenA8DJCadenceRange {
    atomic_uint_fast64_t min;
    atomic_uint_fast64_t max;
    atomic_uint_fast64_t sum;
    atomic_uint_fast64_t samples;
} OpenA8DJCadenceRange;

typedef struct OpenA8DJCadenceRangeSnapshot {
    uint64_t min;
    uint64_t max;
    uint64_t sum;
    uint64_t samples;
} OpenA8DJCadenceRangeSnapshot;

typedef struct OpenA8DJCadenceDiagnostics {
    OpenA8DJCadenceRange captureUSBTimestampDelta;
    OpenA8DJCadenceRange captureRequestCount;
    OpenA8DJCadenceRange captureCompleteCount;
    OpenA8DJCadenceRange captureOffset;
    OpenA8DJCadenceRange playbackQueueBytes;
    OpenA8DJCadenceRange playbackQueueTransactions;
    OpenA8DJCadenceRange playbackQueueRequestCount;
    OpenA8DJCadenceRange playbackInFlightAtQueue;
    OpenA8DJCadenceRange playbackInFlightAtCompletion;
    OpenA8DJCadenceRange playbackCompleteCount;
    OpenA8DJCadenceRange playbackRequestCount;
    atomic_uint_fast64_t captureCompletionDeltaOutliers;
    atomic_uint_fast64_t captureCompletionDeltaOutlierMax;
    atomic_uint_fast64_t captureCompletionDeltaOutlierSum;
    atomic_uint_fast64_t playbackCompletionDeltaOutliers;
    atomic_uint_fast64_t playbackCompletionDeltaOutlierMax;
    atomic_uint_fast64_t playbackCompletionDeltaOutlierSum;
    atomic_uint_fast64_t captureToPlaybackQueueDeltaOutliers;
    atomic_uint_fast64_t captureToPlaybackQueueDeltaOutlierMax;
    atomic_uint_fast64_t captureToPlaybackQueueDeltaOutlierSum;
    atomic_uint_fast64_t captureUSBTimestampOutOfOrder;
    atomic_uint_fast64_t captureUSBTimestampRepeated;
    atomic_uint_fast64_t captureUSBTimestampZero;
    atomic_uint_fast64_t captureLayoutSignatureSum;
    atomic_uint_fast64_t playbackQueueAttempts;
    atomic_uint_fast64_t playbackQueueLayoutSignatureSum;
    atomic_uint_fast64_t playbackZeroCompleteTransactions;
    atomic_uint_fast64_t playbackLayoutSignatureSum;
} OpenA8DJCadenceDiagnostics;

static void CadenceResetRange(OpenA8DJCadenceRange *range)
{
    atomic_store(&range->min, 0);
    atomic_store(&range->max, 0);
    atomic_store(&range->sum, 0);
    atomic_store(&range->samples, 0);
}

static void CadenceReset(OpenA8DJCadenceDiagnostics *diagnostics)
{
    CadenceResetRange(&diagnostics->captureUSBTimestampDelta);
    CadenceResetRange(&diagnostics->captureRequestCount);
    CadenceResetRange(&diagnostics->captureCompleteCount);
    CadenceResetRange(&diagnostics->captureOffset);
    CadenceResetRange(&diagnostics->playbackQueueBytes);
    CadenceResetRange(&diagnostics->playbackQueueTransactions);
    CadenceResetRange(&diagnostics->playbackQueueRequestCount);
    CadenceResetRange(&diagnostics->playbackInFlightAtQueue);
    CadenceResetRange(&diagnostics->playbackInFlightAtCompletion);
    CadenceResetRange(&diagnostics->playbackCompleteCount);
    CadenceResetRange(&diagnostics->playbackRequestCount);
    atomic_store(&diagnostics->captureCompletionDeltaOutliers, 0);
    atomic_store(&diagnostics->captureCompletionDeltaOutlierMax, 0);
    atomic_store(&diagnostics->captureCompletionDeltaOutlierSum, 0);
    atomic_store(&diagnostics->playbackCompletionDeltaOutliers, 0);
    atomic_store(&diagnostics->playbackCompletionDeltaOutlierMax, 0);
    atomic_store(&diagnostics->playbackCompletionDeltaOutlierSum, 0);
    atomic_store(&diagnostics->captureToPlaybackQueueDeltaOutliers, 0);
    atomic_store(&diagnostics->captureToPlaybackQueueDeltaOutlierMax, 0);
    atomic_store(&diagnostics->captureToPlaybackQueueDeltaOutlierSum, 0);
    atomic_store(&diagnostics->captureUSBTimestampOutOfOrder, 0);
    atomic_store(&diagnostics->captureUSBTimestampRepeated, 0);
    atomic_store(&diagnostics->captureUSBTimestampZero, 0);
    atomic_store(&diagnostics->captureLayoutSignatureSum, 0);
    atomic_store(&diagnostics->playbackQueueAttempts, 0);
    atomic_store(&diagnostics->playbackQueueLayoutSignatureSum, 0);
    atomic_store(&diagnostics->playbackZeroCompleteTransactions, 0);
    atomic_store(&diagnostics->playbackLayoutSignatureSum, 0);
}

static void CadenceRecordRange(OpenA8DJCadenceRange *range, uint64_t value)
{
    uint_fast64_t currentMin = atomic_load(&range->min);
    while ((currentMin == 0 || value < currentMin) &&
           !atomic_compare_exchange_weak(&range->min, &currentMin, value)) {
    }
    uint_fast64_t currentMax = atomic_load(&range->max);
    while (value > currentMax &&
           !atomic_compare_exchange_weak(&range->max, &currentMax, value)) {
    }
    atomic_fetch_add(&range->sum, value);
    atomic_fetch_add(&range->samples, 1);
}

static OpenA8DJCadenceRangeSnapshot CadenceSnapshotRange(OpenA8DJCadenceRange *range)
{
    OpenA8DJCadenceRangeSnapshot snapshot;
    snapshot.min = atomic_load(&range->min);
    snapshot.max = atomic_load(&range->max);
    snapshot.sum = atomic_load(&range->sum);
    snapshot.samples = atomic_load(&range->samples);
    return snapshot;
}

static void CadenceRecordOutlier(atomic_uint_fast64_t *count,
                                 atomic_uint_fast64_t *maxValue,
                                 atomic_uint_fast64_t *sumValue,
                                 uint64_t delta,
                                 uint64_t expected)
{
    uint64_t threshold = CadenceOutlierThresholdTicks(expected);
    if (threshold == 0 || delta <= threshold) {
        return;
    }
    atomic_fetch_add(count, 1);
    atomic_fetch_add(sumValue, delta);
    uint_fast64_t currentMax = atomic_load(maxValue);
    while (delta > currentMax &&
           !atomic_compare_exchange_weak(maxValue, &currentMax, delta)) {
    }
}

static uint64_t LayoutSignatureStep(uint64_t signature, uint64_t a, uint64_t b, uint64_t c)
{
    signature ^= a + 0x9e3779b97f4a7c15ULL + (signature << 6) + (signature >> 2);
    signature ^= b + 0x9e3779b97f4a7c15ULL + (signature << 6) + (signature >> 2);
    signature ^= c + 0x9e3779b97f4a7c15ULL + (signature << 6) + (signature >> 2);
    return signature;
}
#endif

#if OPENA8DJ_ENABLE_USB_CLOCK_ANCHOR
static double MachTicksPerFrame(double sampleRate)
{
    double ticksPerSecond = MachTicksPerSecond();
    if (sampleRate <= 0.0 || ticksPerSecond <= 0.0) {
        return 0.0;
    }
    return ticksPerSecond / sampleRate;
}

static bool HostTimeLooksLikeMachTime(uint64_t hostTime)
{
    double ticksPerSecond = MachTicksPerSecond();
    if (hostTime == 0 || ticksPerSecond <= 0.0) {
        return false;
    }
    uint64_t now = mach_absolute_time();
    uint64_t delta = hostTime > now ? hostTime - now : now - hostTime;
    return (double)delta < ticksPerSecond * 5.0;
}

static uint64_t JitterFilter(uint64_t weight, uint64_t previous, uint64_t current)
{
    if (weight == 0) {
        return current;
    }
    return (current + ((weight - 1) * previous) + (weight / 2)) / weight;
}
#endif

static void RingInit(FloatRing *ring, uint32_t capacityFrames, uint32_t channels,
                     bool trackCapture)
{
    memset(ring, 0, sizeof(*ring));
    pthread_mutex_init(&ring->mutex, NULL);
    ring->capacityFrames = capacityFrames;
    ring->channels = channels;
    ring->data = calloc((size_t)capacityFrames * channels, sizeof(float));
#if OPENA8DJ_INPUT_SPSC_RING
    atomic_init(&ring->readCounter, 0);
    atomic_init(&ring->writeCounter, 0);
    (void)trackCapture;
#else
    if (trackCapture) {
        ring->captureTimestamps = calloc(capacityFrames, sizeof(*ring->captureTimestamps));
    }
#endif
}

static void RingDestroy(FloatRing *ring)
{
    pthread_mutex_destroy(&ring->mutex);
#if !OPENA8DJ_INPUT_SPSC_RING
    free(ring->captureTimestamps);
#endif
    free(ring->data);
    memset(ring, 0, sizeof(*ring));
}

static void RingClear(FloatRing *ring)
{
#if OPENA8DJ_INPUT_SPSC_RING
    uint_fast64_t write = atomic_load_explicit(&ring->writeCounter, memory_order_acquire);
    atomic_store_explicit(&ring->readCounter, write, memory_order_release);
    ring->readFrame = (uint32_t)(write % ring->capacityFrames);
    ring->writeFrame = (uint32_t)(write % ring->capacityFrames);
    ring->availableFrames = 0;
    if (ring->data != NULL) {
        memset(ring->data, 0, (size_t)ring->capacityFrames * ring->channels * sizeof(float));
    }
#else
    pthread_mutex_lock(&ring->mutex);
    ring->readFrame = 0;
    ring->writeFrame = 0;
    ring->availableFrames = 0;
    ring->captureStats = (CaptureRingStats){0};
    if (ring->data != NULL) {
        memset(ring->data, 0, (size_t)ring->capacityFrames * ring->channels * sizeof(float));
    }
    pthread_mutex_unlock(&ring->mutex);
#endif
}

static void RingTrimToLatest(FloatRing *ring, uint32_t maxFrames)
{
    if (ring == NULL || maxFrames == 0) {
        return;
    }
#if OPENA8DJ_INPUT_SPSC_RING
    uint_fast64_t read = atomic_load_explicit(&ring->readCounter, memory_order_relaxed);
    uint_fast64_t write = atomic_load_explicit(&ring->writeCounter, memory_order_acquire);
    uint_fast64_t available = write >= read ? write - read : 0;
    if (available > maxFrames) {
        read = write - maxFrames;
        atomic_store_explicit(&ring->readCounter, read, memory_order_release);
        ring->readFrame = (uint32_t)(read % ring->capacityFrames);
        ring->availableFrames = maxFrames;
    }
#else
    pthread_mutex_lock(&ring->mutex);
    if (ring->availableFrames > maxFrames) {
        uint32_t dropFrames = ring->availableFrames - maxFrames;
        ring->readFrame = (ring->readFrame + dropFrames) % ring->capacityFrames;
        ring->availableFrames = maxFrames;
    }
    pthread_mutex_unlock(&ring->mutex);
#endif
}

static uint32_t RingWriteWithDropped(FloatRing *ring,
                                     const float *frames,
                                     uint32_t frameCount,
                                     uint32_t *droppedFrames,
                                     uint64_t captureTimestamp)
{
    if (ring->data == NULL || ring->capacityFrames == 0 || frames == NULL || frameCount == 0) {
        return 0;
    }
#if OPENA8DJ_INPUT_SPSC_RING
    (void)captureTimestamp;
    uint_fast64_t read = atomic_load_explicit(&ring->readCounter, memory_order_acquire);
    uint_fast64_t write = atomic_load_explicit(&ring->writeCounter, memory_order_relaxed);
    uint_fast64_t available = write >= read ? write - read : 0;
    if (available > ring->capacityFrames) {
        available = ring->capacityFrames;
    }
    uint32_t writable = ring->capacityFrames - (uint32_t)available;
    uint32_t written = frameCount < writable ? frameCount : writable;
    uint32_t dropped = frameCount - written;
    for (uint32_t frame = 0; frame < written; frame++) {
        uint32_t index = (uint32_t)((write + frame) % ring->capacityFrames);
        memcpy(&ring->data[(size_t)index * ring->channels],
               &frames[(size_t)frame * ring->channels],
               (size_t)ring->channels * sizeof(float));
    }
    if (written > 0) {
        write += written;
        atomic_store_explicit(&ring->writeCounter, write, memory_order_release);
        ring->writeFrame = (uint32_t)(write % ring->capacityFrames);
    }
    ring->availableFrames = (uint32_t)((write >= read ? write - read : 0) > ring->capacityFrames
                                           ? ring->capacityFrames
                                           : (write >= read ? write - read : 0));
    if (droppedFrames != NULL) {
        *droppedFrames = dropped;
    }
    return written;
#else
    pthread_mutex_lock(&ring->mutex);
    uint32_t capacity = ring->capacityFrames;
    uint64_t total = (uint64_t)ring->availableFrames + frameCount;
    uint32_t dropped = total > capacity ? (uint32_t)(total - capacity) : 0;
    uint32_t kept = frameCount > capacity ? capacity : frameCount;
    uint32_t skipped = frameCount - kept;
    uint32_t start = (uint32_t)(((uint64_t)ring->writeFrame + skipped) % capacity);
    uint32_t first = kept < capacity - start ? kept : capacity - start;
    uint32_t second = kept - first;
    size_t frameBytes = (size_t)ring->channels * sizeof(float);
    memcpy(ring->data + (size_t)start * ring->channels,
           frames + (size_t)skipped * ring->channels, first * frameBytes);
    if (second != 0) {
        memcpy(ring->data, frames + ((size_t)skipped + first) * ring->channels,
               second * frameBytes);
    }
    if (ring->captureTimestamps != NULL) {
        for (uint32_t frame = 0; frame < first; frame++) {
            ring->captureTimestamps[start + frame] = captureTimestamp;
        }
        for (uint32_t frame = 0; frame < second; frame++) {
            ring->captureTimestamps[frame] = captureTimestamp;
        }
        ring->captureStats.writeCalls++;
        ring->captureStats.droppedFrames += dropped;
    }
    ring->writeFrame = (uint32_t)(((uint64_t)start + kept) % capacity);
    if (dropped != 0) {
        ring->readFrame = (uint32_t)(((uint64_t)ring->readFrame + dropped) % capacity);
    }
    ring->availableFrames = total > capacity ? capacity : (uint32_t)total;
    pthread_mutex_unlock(&ring->mutex);
    if (droppedFrames != NULL) {
        *droppedFrames = dropped;
    }
    return frameCount;
#endif
}

static uint32_t RingRead(FloatRing *ring, float *frames, uint32_t frameCount, bool zeroFill)
{
    if (frames == NULL || frameCount == 0) {
        return 0;
    }
    uint32_t read = 0;
#if OPENA8DJ_INPUT_SPSC_RING
    uint_fast64_t readCounter = atomic_load_explicit(&ring->readCounter, memory_order_relaxed);
    uint_fast64_t writeCounter = atomic_load_explicit(&ring->writeCounter, memory_order_acquire);
    uint_fast64_t available = writeCounter >= readCounter ? writeCounter - readCounter : 0;
    uint_fast64_t trimmed = 0;
    if (available > ring->capacityFrames) {
        trimmed = available - ring->capacityFrames;
        readCounter += trimmed;
        available = ring->capacityFrames;
    }
    read = frameCount < (uint32_t)available ? frameCount : (uint32_t)available;
    for (uint32_t frame = 0; frame < read; frame++) {
        uint32_t index = (uint32_t)((readCounter + frame) % ring->capacityFrames);
        memcpy(&frames[(size_t)frame * ring->channels],
               &ring->data[(size_t)index * ring->channels],
               (size_t)ring->channels * sizeof(float));
    }
    if (read > 0 || trimmed > 0) {
        readCounter += read;
        atomic_store_explicit(&ring->readCounter, readCounter, memory_order_release);
        ring->readFrame = (uint32_t)(readCounter % ring->capacityFrames);
    }
    ring->availableFrames = (uint32_t)(writeCounter >= readCounter
                                           ? writeCounter - readCounter
                                           : 0);
#else
    pthread_mutex_lock(&ring->mutex);
    if (ring->captureTimestamps != NULL) {
        CaptureRingStats *stats = &ring->captureStats;
        uint32_t depth = ring->availableFrames;
        stats->depthAtRead = depth;
        if (depth > stats->peakDepthAtRead) {
            stats->peakDepthAtRead = depth;
        }
        if (depth < frameCount) {
            stats->shortReadFrames += frameCount - depth;
        }
        stats->ageTicks = 0;
        if (depth > 0) {
            uint64_t timestamp = ring->captureTimestamps[ring->readFrame];
            uint64_t now = mach_absolute_time();
            if (timestamp != 0 && now >= timestamp) {
                uint64_t age = now - timestamp;
                stats->timedReads++;
                stats->ageTicks = age;
                if (age > stats->peakAgeTicks) {
                    stats->peakAgeTicks = age;
                }
            }
        }
    }
    read = frameCount < ring->availableFrames ? frameCount : ring->availableFrames;
    if (read != 0) {
        uint32_t start = ring->readFrame;
        uint32_t tail = ring->capacityFrames - start;
        uint32_t first = read < tail ? read : tail;
        size_t frameBytes = (size_t)ring->channels * sizeof(float);
        memcpy(frames, ring->data + (size_t)start * ring->channels, first * frameBytes);
        if (first < read) {
            memcpy(frames + (size_t)first * ring->channels, ring->data,
                   (read - first) * frameBytes);
        }
        ring->readFrame = first == tail ? read - first : start + first;
        ring->availableFrames -= read;
    }
    pthread_mutex_unlock(&ring->mutex);
#endif
    if (zeroFill && read < frameCount) {
        memset(&frames[(size_t)read * ring->channels],
               0,
               (size_t)(frameCount - read) * ring->channels * sizeof(float));
    }
    return read;
}

static uint32_t TimelineIndexForFrame(int64_t frameNumber, uint32_t capacityFrames)
{
    int64_t index = frameNumber % (int64_t)capacityFrames;
    if (index < 0) {
        index += capacityFrames;
    }
    return (uint32_t)index;
}

static void OutputTimelineInit(OutputTimelineRing *ring, uint32_t capacityFrames, uint32_t channels)
{
    memset(ring, 0, sizeof(*ring));
    pthread_mutex_init(&ring->mutex, NULL);
    ring->capacityFrames = capacityFrames;
    ring->channels = channels;
    ring->data = calloc((size_t)capacityFrames * channels, sizeof(float));
    ring->frameNumbers = malloc((size_t)capacityFrames * sizeof(int64_t));
    if (ring->frameNumbers != NULL) {
        for (uint32_t i = 0; i < capacityFrames; i++) {
            ring->frameNumbers[i] = INT64_MIN;
        }
    }
}

static void OutputTimelineDestroy(OutputTimelineRing *ring)
{
    pthread_mutex_destroy(&ring->mutex);
    free(ring->data);
    free(ring->frameNumbers);
    memset(ring, 0, sizeof(*ring));
}

static void OutputTimelineInvalidateLocked(OutputTimelineRing *ring)
{
    // Reads only copy PCM from slots whose frame number matches.
    if (ring->frameNumbers != NULL) {
        for (uint32_t i = 0; i < ring->capacityFrames; i++) {
            ring->frameNumbers[i] = INT64_MIN;
        }
    }
}

static void OutputTimelineClear(OutputTimelineRing *ring)
{
    pthread_mutex_lock(&ring->mutex);
    ring->readFrame = 0;
    ring->firstWrittenFrame = 0;
    ring->maxWrittenFrame = 0;
    // No slot is readable until the next write invalidates the frame numbers.
    ring->hasWritten = false;
    pthread_mutex_unlock(&ring->mutex);
}

static void OutputTimelineResetLocked(OutputTimelineRing *ring, int64_t startFrame, uint32_t prerollFrames)
{
    OutputTimelineInvalidateLocked(ring);
    ring->readFrame = startFrame - (int64_t)prerollFrames;
    ring->firstWrittenFrame = startFrame;
    ring->maxWrittenFrame = startFrame - 1;
    ring->hasWritten = true;
}

static uint32_t OutputTimelineAvailable(OutputTimelineRing *ring)
{
    uint32_t available = 0;
    pthread_mutex_lock(&ring->mutex);
    if (ring->hasWritten && ring->maxWrittenFrame >= ring->readFrame) {
        int64_t frames = ring->maxWrittenFrame - ring->readFrame + 1;
        available = frames > (int64_t)ring->capacityFrames ? ring->capacityFrames : (uint32_t)frames;
    }
    pthread_mutex_unlock(&ring->mutex);
    return available;
}

static uint32_t OutputTimelineWrite(OutputTimelineRing *ring,
                                    const float *frames,
                                    uint32_t frameCount,
                                    double sampleTime,
                                    bool sampleTimeValid,
                                    uint32_t startLatencyFrames,
                                    uint32_t restartLatencyFrames,
                                    uint32_t targetLatencyFrames,
                                    int64_t *outStartFrame,
                                    uint32_t *outResetCount,
                                    uint32_t *outLateWriteFrames)
{
    if (ring->data == NULL || ring->frameNumbers == NULL || frameCount == 0) {
        return 0;
    }

    const bool writeSilence = frames == NULL;
    uint32_t dropped = 0;
    uint32_t resetCount = 0;
    uint32_t lateWriteFrames = 0;
    pthread_mutex_lock(&ring->mutex);
    int64_t startFrame = 0;
    if (sampleTimeValid && isfinite(sampleTime)) {
        startFrame = (int64_t)llround(sampleTime);
#if OPENA8DJ_ENABLE_OUTPUT_SAMPLE_TIME_FOLLOWER
        if (ring->hasWritten) {
            int64_t continuousFrame = ring->maxWrittenFrame + 1;
            int64_t delta = startFrame - continuousFrame;
            if (delta < 0) {
                delta = -delta;
            }
            if (delta <= (int64_t)kOutputSampleTimeJitterToleranceFrames) {
                startFrame = continuousFrame;
            }
        }
#endif
    } else if (ring->hasWritten) {
        startFrame = ring->maxWrittenFrame + 1;
    } else {
        startFrame = (int64_t)startLatencyFrames;
    }

    if (!ring->hasWritten) {
        OutputTimelineResetLocked(ring, startFrame, startLatencyFrames);
    } else {
        int64_t continuousFrame = ring->maxWrittenFrame + 1;
        bool continuousWrite = startFrame == continuousFrame;
        int64_t lastFrame = startFrame + (int64_t)frameCount - 1;
        int64_t staleGap = ring->readFrame - lastFrame;
        int64_t futureGap = startFrame - ring->readFrame;
        if (staleGap > 0 ||
            (!continuousWrite && futureGap > (int64_t)ring->capacityFrames / 2)) {
            uint32_t preroll = restartLatencyFrames > 0 ? restartLatencyFrames : startLatencyFrames;
            OutputTimelineResetLocked(ring, startFrame, preroll);
            resetCount = 1;
        }
    }

    for (uint32_t frame = 0; frame < frameCount; frame++) {
        int64_t frameNumber = startFrame + (int64_t)frame;
        if (frameNumber < ring->readFrame) {
            lateWriteFrames++;
            continue;
        }
        uint32_t index = TimelineIndexForFrame(frameNumber, ring->capacityFrames);
        float *destination = &ring->data[(size_t)index * ring->channels];
        if (writeSilence) {
            memset(destination, 0, (size_t)ring->channels * sizeof(float));
        } else {
            memcpy(destination,
                   &frames[(size_t)frame * ring->channels],
                   (size_t)ring->channels * sizeof(float));
        }
        ring->frameNumbers[index] = frameNumber;
        if (frameNumber > ring->maxWrittenFrame) {
            ring->maxWrittenFrame = frameNumber;
        }
    }

    if (ring->maxWrittenFrame - ring->readFrame >= (int64_t)ring->capacityFrames) {
        int64_t newReadFrame = ring->maxWrittenFrame - (int64_t)targetLatencyFrames;
        if (newReadFrame > ring->readFrame) {
            dropped = (uint32_t)(newReadFrame - ring->readFrame);
            ring->readFrame = newReadFrame;
        }
    }
    pthread_mutex_unlock(&ring->mutex);
    if (outResetCount != NULL) {
        *outResetCount = resetCount;
    }
    if (outLateWriteFrames != NULL) {
        *outLateWriteFrames = lateWriteFrames;
    }
    if (outStartFrame != NULL) {
        *outStartFrame = startFrame;
    }
    return dropped;
}

static uint32_t OutputTimelineReadFrames(OutputTimelineRing *ring,
                                         float *frames,
                                         uint32_t frameCount,
                                         uint32_t channels,
                                         bool *outHaveFrame,
                                         bool *outStartupSilence,
                                         uint32_t *outElasticDropFrames)
{
    if (frames == NULL || frameCount == 0 || channels == 0) {
        return 0;
    }

#if !OPENA8DJ_FAST_OUTPUT_PREFETCH_CLEAR
    memset(frames, 0, (size_t)frameCount * channels * sizeof(float));
    if (outHaveFrame != NULL) {
        memset(outHaveFrame, 0, (size_t)frameCount * sizeof(bool));
    }
    if (outStartupSilence != NULL) {
        memset(outStartupSilence, 0, (size_t)frameCount * sizeof(bool));
    }
    if (outElasticDropFrames != NULL) {
        memset(outElasticDropFrames, 0, (size_t)frameCount * sizeof(uint32_t));
    }
#endif

    pthread_mutex_lock(&ring->mutex);
    for (uint32_t frameIndex = 0; frameIndex < frameCount; frameIndex++) {
        bool haveFrame = false;
        bool startupSilence = false;
        uint32_t elasticDrops = 0;
        float *frame = &frames[(size_t)frameIndex * channels];

        if (!ring->hasWritten) {
            startupSilence = true;
        } else {
            if (ring->maxWrittenFrame - ring->readFrame > (int64_t)kOutputElasticHighWaterFrames) {
                int64_t newReadFrame = ring->maxWrittenFrame - (int64_t)kOutputTargetLatencyFrames;
                if (newReadFrame > ring->readFrame) {
                    elasticDrops = (uint32_t)(newReadFrame - ring->readFrame);
                    ring->readFrame = newReadFrame;
                }
            }

            uint32_t index = TimelineIndexForFrame(ring->readFrame, ring->capacityFrames);
            if (ring->frameNumbers != NULL &&
                ring->frameNumbers[index] == ring->readFrame &&
                ring->data != NULL) {
                memcpy(frame,
                       &ring->data[(size_t)index * ring->channels],
                       (size_t)channels * sizeof(float));
                haveFrame = true;
            } else if (ring->readFrame < ring->firstWrittenFrame) {
                startupSilence = true;
            }
            ring->readFrame++;
        }

#if OPENA8DJ_FAST_OUTPUT_PREFETCH_CLEAR
        if (!haveFrame) {
            memset(frame, 0, (size_t)channels * sizeof(float));
        }
#endif
        if (outHaveFrame != NULL) {
            outHaveFrame[frameIndex] = haveFrame;
        }
        if (outStartupSilence != NULL) {
            outStartupSilence[frameIndex] = startupSilence;
        }
        if (outElasticDropFrames != NULL) {
            outElasticDropFrames[frameIndex] = elasticDrops;
        }
    }
    pthread_mutex_unlock(&ring->mutex);

    return frameCount;
}
static CFMutableDictionaryRef CreateDeviceMatchingDictionary(void)
{
    return [IOUSBHostDevice createMatchingDictionaryWithVendorID:@(kVendorID)
                                                       productID:@(kProductID)
                                                       bcdDevice:nil
                                                     deviceClass:nil
                                                  deviceSubclass:nil
                                                  deviceProtocol:nil
                                                           speed:nil
                                                  productIDArray:nil];
}

static CFMutableDictionaryRef CreateInterfaceMatchingDictionary(void)
{
    return [IOUSBHostInterface createMatchingDictionaryWithVendorID:@(kVendorID)
                                                          productID:@(kProductID)
                                                          bcdDevice:nil
                                                    interfaceNumber:@(kInterfaceNumber)
                                                 configurationValue:@(kConfigurationValue)
                                                     interfaceClass:nil
                                                  interfaceSubclass:nil
                                                  interfaceProtocol:nil
                                                              speed:nil
                                                     productIDArray:nil];
}

static io_service_t FindDeviceService(void)
{
    CFMutableDictionaryRef matching = CreateDeviceMatchingDictionary();
    io_iterator_t iterator = IO_OBJECT_NULL;
    if (matching == NULL ||
        IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) != KERN_SUCCESS ||
        iterator == IO_OBJECT_NULL) {
        return IO_OBJECT_NULL;
    }
    io_service_t service = IOIteratorNext(iterator);
    IOObjectRelease(iterator);
    return service;
}

static io_service_t FindInterfaceServiceWithRetry(NSTimeInterval timeout)
{
    const useconds_t stepUsec = 100000;
    int attempts = (int)((timeout * 1000000.0) / (double)stepUsec);
    if (attempts < 1) {
        attempts = 1;
    }

    for (int attempt = 0; attempt < attempts; attempt++) {
        CFMutableDictionaryRef matching = CreateInterfaceMatchingDictionary();
        io_iterator_t iterator = IO_OBJECT_NULL;
        if (matching != NULL &&
            IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS &&
            iterator != IO_OBJECT_NULL) {
            io_service_t service = IOIteratorNext(iterator);
            IOObjectRelease(iterator);
            if (service != IO_OBJECT_NULL) {
                return service;
            }
        } else if (iterator != IO_OBJECT_NULL) {
            IOObjectRelease(iterator);
        }
        usleep(stepUsec);
    }

    return IO_OBJECT_NULL;
}

static uint16_t le16(uint16_t value)
{
    return OSSwapLittleToHostInt16(value);
}

static int SampleRateCode(double sampleRate)
{
    if (sampleRate == 44100.0) return 0;
    if (sampleRate == 48000.0) return 1;
    if (sampleRate == 96000.0) return 2;
    if (sampleRate == 88200.0) return 4;
    return -1;
}

static uint8_t MaxU8(uint8_t a, uint8_t b)
{
    return a > b ? a : b;
}

static bool ReadFull(int fd, void *buffer, size_t length)
{
    uint8_t *bytes = buffer;
    size_t offset = 0;
    while (offset < length) {
        ssize_t count = read(fd, bytes + offset, length - offset);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            return false;
        }
        offset += (size_t)count;
    }
    return true;
}

static bool SendNonblockingFull(int fd, const void *buffer, size_t length)
{
    const uint8_t *bytes = buffer;
    size_t offset = 0;
    while (offset < length) {
        ssize_t count = send(fd, bytes + offset, length - offset, MSG_DONTWAIT);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            return false;
        }
        offset += (size_t)count;
    }
    return true;
}

static bool SendBoundedFull(int fd, const void *buffer, size_t length)
{
    const uint8_t *bytes = buffer;
    size_t offset = 0;
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || timebase.denom == 0) {
        return false;
    }
    const uint64_t deadline = mach_absolute_time() +
        (50000000ULL * timebase.denom + timebase.numer - 1) / timebase.numer;
    while (offset < length) {
        uint64_t now = mach_absolute_time();
        if (now >= deadline) {
            return false;
        }
        uint64_t remainingNanos = (deadline - now) * timebase.numer / timebase.denom;
        int timeoutMillis = (int)((remainingNanos + 999999ULL) / 1000000ULL);
        struct pollfd writable = {.fd = fd, .events = POLLOUT};
        int pollResult;
        do {
            pollResult = poll(&writable, 1, timeoutMillis);
        } while (pollResult < 0 && errno == EINTR && mach_absolute_time() < deadline);
        if (pollResult <= 0 || (writable.revents & (POLLERR | POLLHUP | POLLNVAL)) != 0) {
            return false;
        }
        ssize_t count = send(fd, bytes + offset, length - offset, MSG_DONTWAIT);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            return false;
        }
        offset += (size_t)count;
    }
    return true;
}

static bool IPCSendNonblocking(int fd, uint8_t type, const void *payload, uint16_t length)
{
    OpenA8DJIPCHeader header = {
        .magic = kIPCMagic,
        .version = kIPCVersion,
        .type = type,
        .length = length
    };
    return SendNonblockingFull(fd, &header, sizeof(header)) &&
           (length == 0 || SendNonblockingFull(fd, payload, length));
}

static bool IPCSendBounded(int fd, uint8_t type, const void *payload, uint16_t length)
{
    OpenA8DJIPCHeader header = {
        .magic = kIPCMagic,
        .version = kIPCVersion,
        .type = type,
        .length = length
    };
    return SendBoundedFull(fd, &header, sizeof(header)) &&
           (length == 0 || SendBoundedFull(fd, payload, length));
}

static bool UnlinkOwnedIPCSocketPath(const char *path, dev_t expectedDevice, ino_t expectedInode)
{
    struct stat current;
    if (lstat(path, &current) != 0) {
        return errno == ENOENT;
    }
    if (!S_ISSOCK(current.st_mode) || current.st_dev != expectedDevice ||
        current.st_ino != expectedInode) {
        return false;
    }
    return unlink(path) == 0 || errno == ENOENT;
}

static bool RemoveStaleIPCSocket(const struct sockaddr_un *address)
{
    struct stat existing;
    if (lstat(address->sun_path, &existing) != 0) {
        return errno == ENOENT;
    }
    if (!S_ISSOCK(existing.st_mode) || existing.st_uid != geteuid()) {
        return false;
    }

    int probe = socket(AF_UNIX, SOCK_STREAM, 0);
    if (probe < 0) {
        return false;
    }
    bool refused = fcntl(probe, F_SETFL, O_NONBLOCK) == 0 &&
        connect(probe, (const struct sockaddr *)address, sizeof(*address)) != 0 &&
        errno == ECONNREFUSED;
    close(probe);
    return refused && UnlinkOwnedIPCSocketPath(address->sun_path, existing.st_dev, existing.st_ino);
}

static int AudioStreamCount(const CaiaqDeviceSpec *spec)
{
    uint8_t inputChannels = MaxU8(spec->numAnalogAudioIn, spec->numDigitalAudioIn);
    uint8_t outputChannels = MaxU8(spec->numAnalogAudioOut, spec->numDigitalAudioOut);
    int inputStreams = inputChannels / kChannelsPerStream;
    int outputStreams = outputChannels / kChannelsPerStream;
    int streams = inputStreams > outputStreams ? inputStreams : outputStreams;
    return streams > 0 ? streams : 1;
}

static uint32_t PacketBytesPerAudioFrame(const CaiaqDeviceSpec *spec)
{
    uint32_t bytesPerSample = kBytesPerSample + (spec->dataAlignment >= 2);
    return bytesPerSample * kChannelsPerStream * (uint32_t)AudioStreamCount(spec);
}

static bool HasFractionalCaptureCadence(const CaiaqDeviceSpec *spec, uint32_t rate)
{
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && !OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL && !OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC && !OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    return spec->dataAlignment == 2 && kClockDriftTolerance == 0 &&
           rate % kUSBMicroframesPerSecond != 0;
#else
    (void)spec;
    (void)rate;
    return false;
#endif
}

static uint16_t CalculateBytesPerPacket(const CaiaqDeviceSpec *spec, double sampleRate)
{
    uint32_t rate = (uint32_t)sampleRate;
    uint32_t frames = rate / kUSBMicroframesPerSecond + kClockDriftTolerance;
    if (HasFractionalCaptureCadence(spec, rate)) {
        // The firmware needs space for the longer microframes in the cadence.
        frames++;
    }
    uint32_t bytes = frames * PacketBytesPerAudioFrame(spec);
    return (uint16_t)(bytes > kIsoBytesPerFrame ? kIsoBytesPerFrame : bytes);
}

static uint32_t AlternateCapturePacketBytes(const CaiaqDeviceSpec *spec, double sampleRate)
{
    uint32_t rate = (uint32_t)sampleRate;
    if (!HasFractionalCaptureCadence(spec, rate)) {
        return 0;
    }
    return (rate / kUSBMicroframesPerSecond) * PacketBytesPerAudioFrame(spec);
}

static int32_t S24BEToS32(const uint8_t *bytes)
{
    int32_t value = ((int32_t)bytes[0] << 16) | ((int32_t)bytes[1] << 8) | (int32_t)bytes[2];
    if (value & 0x00800000) {
        value |= (int32_t)0xff000000;
    }
    return value;
}

static void FloatToOutputI24(float sample, uint8_t *bytes)
{
    if (!isfinite(sample)) {
        sample = 0.0f;
    }
    sample *= OPENA8DJ_OUTPUT_GAIN;
    if (fabsf(sample) <= OPENA8DJ_OUTPUT_ZERO_FLOOR) {
        sample = 0.0f;
    }
    if (sample > 1.0f) sample = 1.0f;
    if (sample < -1.0f) sample = -1.0f;
    int32_t value;
    if (sample >= 1.0f) {
        value = INT32_MAX;
    } else if (sample <= -1.0f) {
        value = INT32_MIN;
    } else {
        value = (int32_t)lrintf(sample * 2147483647.0f);
    }
    int32_t sample24 = value >> 8;
#if OPENA8DJ_OUTPUT_NATIVE_I24
    bytes[0] = (uint8_t)(sample24 & 0xff);
    bytes[1] = (uint8_t)((sample24 >> 8) & 0xff);
    bytes[2] = (uint8_t)((sample24 >> 16) & 0xff);
#else
    bytes[0] = (uint8_t)((sample24 >> 16) & 0xff);
    bytes[1] = (uint8_t)((sample24 >> 8) & 0xff);
    bytes[2] = (uint8_t)(sample24 & 0xff);
#endif
}

#if OPENA8DJ_ENABLE_OUTPUT_AMPLITUDE_STATS
static void OutputFillStatsAccumulateAmplitude(OpenA8DJOutputFillStats *stats, const float *frame)
{
    if (stats == NULL || frame == NULL) {
        return;
    }
    double peak = 0.0;
    uint64_t nearClipSamples = 0;
    uint64_t clippedSamples = 0;
    for (uint32_t channel = 0; channel < kChannels; channel++) {
        double scaled = fabs((double)frame[channel] * (double)OPENA8DJ_OUTPUT_GAIN);
        if (scaled > peak) {
            peak = scaled;
        }
        if (scaled >= 0.98) {
            nearClipSamples++;
        }
        if (scaled > 1.0) {
            clippedSamples++;
        }
    }
    if (peak > stats->peak) {
        stats->peak = peak;
    }
    stats->nearClipSamples += nearClipSamples;
    stats->clippedSamples += clippedSamples;
}
#endif

static void __attribute__((unused)) StreamStatsAddTimingLocked(OpenA8DJStreamStatsPayload *stats,
                                                               size_t minOffset,
                                                               size_t maxOffset,
                                                               size_t sumOffset,
                                                               size_t samplesOffset,
                                                               uint64_t delta)
{
    if (stats == NULL || delta == 0) {
        return;
    }
    uint64_t *minValue = (uint64_t *)((uint8_t *)stats + minOffset);
    uint64_t *maxValue = (uint64_t *)((uint8_t *)stats + maxOffset);
    uint64_t *sumValue = (uint64_t *)((uint8_t *)stats + sumOffset);
    uint64_t *samplesValue = (uint64_t *)((uint8_t *)stats + samplesOffset);
    if (*samplesValue == 0 || delta < *minValue) {
        *minValue = delta;
    }
    if (delta > *maxValue) {
        *maxValue = delta;
    }
    *sumValue += delta;
    *samplesValue += 1;
}

static uint8_t Mode2CheckByte(uint32_t stream, NSUInteger byteIndex)
{
    NSUInteger group = byteIndex / (kStreams * kBytesPerSampleUSB);
    return (uint8_t)((stream << 1) | ((~group) & 1));
}

static atomic_bool gInputDecodeEnabledPreference = ATOMIC_VAR_INIT(true);

@class OpenA8DJIsoTransfer;

@interface OpenA8DJUSBEngine : NSObject
@property(nonatomic, readonly) double sampleRate;
- (instancetype)initWithSampleRate:(double)sampleRate;
- (BOOL)start;
- (BOOL)configureIdleSampleRate:(double)sampleRate;
- (BOOL)ensureOpen;
- (BOOL)stop;
- (BOOL)close;
- (uint32_t)readInput:(float *)outInterleaved frames:(uint32_t)frames channels:(uint32_t)channels;
- (void)setInputDecodeEnabled:(BOOL)enabled;
- (void)setInputDecodeActive:(BOOL)active;
- (void)writeOutput:(const float *)inInterleaved frames:(uint32_t)frames channels:(uint32_t)channels;
- (void)writeOutput:(const float *)inInterleaved
              frames:(uint32_t)frames
            channels:(uint32_t)channels
          sampleTime:(double)sampleTime
     sampleTimeValid:(BOOL)sampleTimeValid;
- (void)handleMIDIPacketList:(const MIDIPacketList *)packetList;
- (BOOL)sendCommandNoReply:(uint8_t)command payload:(const uint8_t *)payload payloadLength:(NSUInteger)payloadLength;
- (BOOL)sendAudioParamsWithRateCode:(uint8_t)rateCode
                               depth:(uint8_t)depth
                      bytesPerPacket:(uint16_t)bpp
                                name:(const char *)name;
- (void)resetAudioParamsBeforeStream;
- (void)startIPCServer;
- (void)stopIPCServer;
- (BOOL)addIPCClient:(int)fd generation:(uint64_t *)generation;
- (BOOL)addAcceptedIPCClient:(int)fd generation:(uint64_t *)generation;
- (BOOL)registerIPCClient:(int)fd generation:(uint64_t *)generation requireRunning:(BOOL)requireRunning;
#if OPENA8DJ_LIFECYCLE_AUDIT
- (void)setIPCAdmissionForAuditRunning:(BOOL)running;
#endif
- (void)removeIPCClient:(int)fd generation:(uint64_t)generation;
- (void)handleIPCClient:(int)fd generation:(uint64_t)generation;
- (BOOL)waitForQueueRetirement:(dispatch_queue_t)queue name:(const char *)name;
- (BOOL)sendIPCType:(uint8_t)type bytes:(const void *)bytes length:(uint16_t)length clientFD:(int)fd;
- (void)broadcastIPCType:(uint8_t)type bytes:(const uint8_t *)bytes length:(NSUInteger)length;
- (BOOL)getClockAnchor:(OpenA8DJUSBClockAnchor *)outAnchor;
- (BOOL)getDiagnostics:(OpenA8DJUSBDiagnostics *)outDiagnostics;
- (BOOL)sampleStableUSBFrame:(uint64_t *)outFrame hostTime:(uint64_t *)outHostTime;
- (void)updateUSBFrameClockWithFrame:(uint64_t)frameNumber hostTime:(uint64_t)hostTime;
- (void)queueCaptureTransfer;
- (void)queueInitialCaptureTransfers;
- (void)scheduleCaptureRetry;
- (BOOL)captureISOEnabled;
- (BOOL)submitCaptureTransfer:(OpenA8DJIsoTransfer *)transfer
                  transactions:(IOUSBHostIsochronousTransaction *)transactions
             completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                          error:(NSError **)error;
- (BOOL)enqueuePreparedCaptureSubmitWithTransfer:(OpenA8DJIsoTransfer *)transfer
                                    transactions:(IOUSBHostIsochronousTransaction *)transactions
                               completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                                            error:(NSError **)error;
- (void)handleCaptureTransfer:(OpenA8DJIsoTransfer *)transfer
                        status:(IOReturn)status
                  transactions:(IOUSBHostIsochronousTransaction *)transactions;
- (void)fillPlaybackQueue;
- (BOOL)queuePlaybackTransfer;
- (BOOL)queueCapturePacedPlaybackWithRequests:(const uint32_t *)requests count:(NSUInteger)count;
- (BOOL)queuePlaybackWithRequests:(const uint32_t *)requests count:(NSUInteger)count;
- (BOOL)submitPlaybackTransfer:(OpenA8DJIsoTransfer *)transfer
                   transactions:(IOUSBHostIsochronousTransaction *)transactions
               firstFrameNumber:(uint64_t)firstFrameNumber
              completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                           error:(NSError **)error;
- (BOOL)enqueuePreparedPlaybackSubmitWithTransfer:(OpenA8DJIsoTransfer *)transfer
                                     transactions:(IOUSBHostIsochronousTransaction *)transactions
                                 firstFrameNumber:(uint64_t)firstFrameNumber
                                completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                                             error:(NSError **)error;
- (void)recordPlaybackQueueFailureStatus:(IOReturn)status
                              outputStats:(const OpenA8DJOutputFillStats *)outputStats;
- (OpenA8DJIsoTransfer *)checkoutTransferFromPool:(NSMutableArray<OpenA8DJIsoTransfer *> *)pool
                                         requests:(const uint32_t *)requests
                                            count:(NSUInteger)count
                                        nextIndex:(NSUInteger *)nextIndex
                                   fallbackOffset:(size_t)fallbackOffset;
- (void)releasePooledTransfer:(OpenA8DJIsoTransfer *)transfer;
- (void)resyncPlaybackSchedule;
- (void)handlePlaybackTransfer:(OpenA8DJIsoTransfer *)transfer
                         status:(IOReturn)status
                   transactions:(IOUSBHostIsochronousTransaction *)transactions;
- (void)addTimingMinOffset:(size_t)minOffset
                 maxOffset:(size_t)maxOffset
                 sumOffset:(size_t)sumOffset
             samplesOffset:(size_t)samplesOffset
                     delta:(uint64_t)delta;
- (void)addHotPathTimingMinOffset:(size_t)minOffset
                         maxOffset:(size_t)maxOffset
                         sumOffset:(size_t)sumOffset
                     samplesOffset:(size_t)samplesOffset
                             delta:(uint64_t)delta;
- (void)addTimingMinOffset:(size_t)minOffset
                 maxOffset:(size_t)maxOffset
                 sumOffset:(size_t)sumOffset
             samplesOffset:(size_t)samplesOffset
             outlierOffset:(size_t)outlierOffset
                     delta:(uint64_t)delta
                  threshold:(uint64_t)threshold;
- (void)accumulateOutputFillStats:(const OpenA8DJOutputFillStats *)stats force:(BOOL)force;
- (void)resetTransferLedger;
- (uint64_t)recordTransferLedgerEvent:(OpenA8DJTransferLedgerEvent)event
                              transfer:(OpenA8DJIsoTransfer *)transfer
                      firstFrameNumber:(uint64_t)firstFrameNumber
                               inFlight:(uint32_t)inFlight
                            statusValue:(uint32_t)statusValue
                         transferBytes:(uint64_t)transferBytes
                        completedBytes:(uint64_t)completedBytes
                    failedTransactions:(uint64_t)failedTransactions
                     shortTransactions:(uint64_t)shortTransactions
                            outputStats:(const OpenA8DJOutputFillStats *)outputStats;
- (OpenA8DJTransferLedgerSnapshot)transferLedgerSnapshot;
@end

@interface OpenA8DJIsoTransfer : NSObject
@property(nonatomic, strong) NSMutableData *data;
@property(nonatomic, strong) NSMutableData *transactions;
@property(nonatomic) NSUInteger transactionCount;
@property(nonatomic) NSUInteger capacityBytes;
@property(nonatomic) NSUInteger capacityTransactions;
@property(nonatomic) BOOL configured;
@property(nonatomic) uint64_t layoutSignature;
@property(nonatomic) BOOL pooled;
@property(nonatomic) BOOL inUse;
@property(nonatomic) NSUInteger slotIndex;
@property(nonatomic) uint64_t slotGeneration;
@property(nonatomic) uint64_t ledgerSequence;
@property(nonatomic) uint64_t ledgerFirstFrameNumber;
@property(nonatomic) uint64_t playbackPayloadDigest;
@property(nonatomic) NSUInteger playbackPayloadLength;
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
@property(nonatomic) BOOL preparedRuntimeHandleValid;
@property(nonatomic) OpenA8DJPreparedRuntimeHandle preparedRuntimeHandle;
#endif
@property(nonatomic, copy) OpenA8DJIsoCompletionHandler captureCompletionHandler;
@property(nonatomic, copy) OpenA8DJIsoCompletionHandler playbackCompletionHandler;
@end

@implementation OpenA8DJIsoTransfer
@end

static uint64_t IsoTransferLayoutSignature(const uint32_t *requests,
                                           NSUInteger count,
                                           NSUInteger *dataLengthOut)
{
    uint64_t signature = 1469598103934665603ull ^ (uint64_t)count;
    NSUInteger dataLength = 0;
    for (NSUInteger index = 0; index < count; index++) {
        uint32_t request = requests[index];
        signature ^= ((uint64_t)request << 32) ^ (uint64_t)index ^ (uint64_t)dataLength;
        signature *= 1099511628211ull;
        dataLength += request;
    }
    if (dataLengthOut != NULL) {
        *dataLengthOut = dataLength;
    }
    return signature;
}

static BOOL ConfigureIsoTransfer(OpenA8DJIsoTransfer *transfer, const uint32_t *requests, NSUInteger count)
{
    if (transfer == nil || requests == NULL || count == 0 || count > transfer.capacityTransactions) {
        return NO;
    }

    NSUInteger dataLength = 0;
    uint64_t layoutSignature = IsoTransferLayoutSignature(requests, count, &dataLength);
    if (dataLength > transfer.capacityBytes) {
        return NO;
    }

    IOUSBHostIsochronousTransaction *transactions = transfer.transactions.mutableBytes;
#if OPENA8DJ_FAST_ISO_TRANSFER_CONFIG
    BOOL sameLayout = transfer.transactionCount == count &&
        transfer.data.length == dataLength &&
        transfer.transactions.length == sizeof(IOUSBHostIsochronousTransaction) * count &&
        transfer.layoutSignature == layoutSignature;
    if (transfer.configured && sameLayout) {
        for (NSUInteger index = 0; index < count; index++) {
            transactions[index].status = kIOReturnInvalid;
            transactions[index].completeCount = 0;
            transactions[index].timeStamp = 0;
            transactions[index].options = IOUSBHostIsochronousTransactionOptionsNone;
        }
        return YES;
    }
#endif

    transfer.data.length = dataLength;
    transfer.transactions.length = sizeof(IOUSBHostIsochronousTransaction) * count;
    transfer.transactionCount = count;
    transactions = transfer.transactions.mutableBytes;

    uint32_t offset = 0;
    for (NSUInteger index = 0; index < count; index++) {
        transactions[index].status = kIOReturnInvalid;
        transactions[index].requestCount = requests[index];
        transactions[index].offset = offset;
        transactions[index].completeCount = 0;
        transactions[index].timeStamp = 0;
        transactions[index].options = IOUSBHostIsochronousTransactionOptionsNone;
        offset += requests[index];
    }
    transfer.layoutSignature = layoutSignature;
    transfer.configured = YES;

    return YES;
}

static OpenA8DJIsoTransfer *CreateIsoTransferWithCapacity(NSUInteger maxTransactions, NSUInteger maxBytes)
{
    if (maxTransactions == 0 || maxBytes == 0) {
        return nil;
    }
    OpenA8DJIsoTransfer *transfer = [OpenA8DJIsoTransfer new];
    transfer.data = [NSMutableData dataWithLength:maxBytes];
    transfer.transactions = [NSMutableData dataWithLength:sizeof(IOUSBHostIsochronousTransaction) * maxTransactions];
    transfer.capacityBytes = maxBytes;
    transfer.capacityTransactions = maxTransactions;
    transfer.transactionCount = maxTransactions;
    return transfer;
}

static OpenA8DJIsoTransfer *CreateIsoTransfer(const uint32_t *requests, NSUInteger count)
{
    if (requests == NULL || count == 0) {
        return nil;
    }

    NSUInteger dataLength = 0;
    for (NSUInteger index = 0; index < count; index++) {
        dataLength += requests[index];
    }

    OpenA8DJIsoTransfer *transfer = CreateIsoTransferWithCapacity(count, dataLength);
    if (!ConfigureIsoTransfer(transfer, requests, count)) {
        return nil;
    }
    return transfer;
}

#if OPENA8DJ_ENABLE_PLAYBACK_PAYLOAD_GUARD
static uint64_t PlaybackPayloadDigest(const void *bytes, NSUInteger length)
{
    const uint8_t *cursor = bytes;
    uint64_t hash = 1469598103934665603ull;
    for (NSUInteger index = 0; index < length; index++) {
        hash ^= cursor[index];
        hash *= 1099511628211ull;
    }
    return hash;
}
#endif

@implementation OpenA8DJUSBEngine {
    _Atomic double _sampleRate;
    dispatch_group_t _ep1Reads;
    dispatch_queue_t _queue;
    dispatch_queue_t _ep1Queue;
    dispatch_queue_t _ipcQueue;
    IOUSBHostDevice *_device;
    IOUSBHostInterface *_interface;
    IOUSBHostPipe *_bulkOutPipe;
    IOUSBHostPipe *_bulkInPipe;
    IOUSBHostPipe *_capturePipe;
    IOUSBHostPipe *_playbackPipe;
    CaiaqDeviceSpec _spec;
    FloatRing _inputRing;
    FloatRing _outputFifo;
    OutputTimelineRing _outputTimeline;
    OpenA8DJStreamStatsPayload _streamStats;
    pthread_mutex_t _streamStatsMutex;
    atomic_uint_fast64_t _outputFramesWrittenAtomic;
#if OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
    OpenA8DJAtomicStreamStats _atomicStreamStats;
#endif
    OpenA8DJUSBClockAnchor _clockAnchor;
    pthread_mutex_t _clockAnchorMutex;
    uint64_t _clockAnchorResets;
    uint64_t _inputMode2Index;
    uint8_t _inputBytes[kStreams][kChannelsPerStream * kBytesPerSample];
    uint8_t _inputByteCount[kStreams];
    uint32_t _timecodeSignalHoldFrames[kStreams];
    float _pendingInput[kChannels];
    uint8_t _pendingInputMask;
    OpenA8DJInputStatsPayload _inputStats;
    pthread_mutex_t _inputStatsMutex;
    atomic_uint _inputSwapMask;
    atomic_uint _inputInvertLeftMask;
    atomic_uint _inputInvertRightMask;
    atomic_uint _inputSourceMap;
    atomic_bool _inputDecodeEnabled;
    atomic_bool _inputDecodeActive;
    uint8_t _outputFrameBytes[kStreams][kChannelsPerStream * kBytesPerSample];
    uint8_t _outputByteInFrame;
    atomic_uchar _publishedOutputByteInFrame;
    bool _outputFrameLoaded;
    bool _outputPlaybackPrimed;
    bool _outputHasStartedPlayback;
    atomic_bool _idlePlaybackGateActive;
    atomic_bool _idlePlaybackResetPending;
    uint64_t _idlePlaybackSilentFrames;
    uint64_t _outputFramesServed;
    float _outputLastFrame[kChannels];
    bool _outputLastFrameValid;
    uint32_t _outputReplayRunFrames;
    uint32_t _outputElasticCorrectionCountdown;
    float _outputPrefetch[kOutputPrefetchFrames * kChannels];
    bool _outputPrefetchHaveFrame[kOutputPrefetchFrames];
    bool _outputPrefetchStartupSilence[kOutputPrefetchFrames];
    uint32_t _outputPrefetchElasticDrops[kOutputPrefetchFrames];
    uint32_t _outputPrefetchIndex;
    uint32_t _outputPrefetchCount;
    OpenA8DJOutputFillStats _pendingOutputFillStats;
    uint32_t _pendingOutputFillTransferCount;
    bool _playbackScheduleValid;
    atomic_uint_fast64_t _nextPlaybackFrameNumber;
    uint32_t _pendingPlaybackRequests[kPlaybackIsoFramesPerTransfer];
    NSUInteger _pendingPlaybackRequestCount;
    atomic_bool _playbackUseExplicitScheduling;
    atomic_uint _playbackScheduleFailureStreak;
    atomic_uint _playbackTransfersInFlight;
    atomic_uint_fast64_t _captureSubmitAttemptsAtomic;
    atomic_uint_fast64_t _playbackSubmitAttemptsAtomic;
    atomic_uint_fast64_t _captureTransfersSubmittedAtomic;
    atomic_uint_fast64_t _playbackTransfersSubmittedAtomic;
    atomic_uint_fast64_t _playbackTransfersCompletedAtomic;
    atomic_uint_fast64_t _captureTransfersCompletedAtomic;
    atomic_uint_fast64_t _captureNominalSizeTransactions;
    atomic_uint_fast64_t _captureAlternateSizeTransactions;
    atomic_uint_fast64_t _captureRejectedSizeTransactions;
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    OpenA8DJPreparedRuntimeBridgeRef _preparedRuntimeBridge;
    atomic_uint_fast64_t _preparedPlaybackSequenceAtomic;
#endif
    uint64_t _lastCaptureCompletionHostTime;
    uint64_t _lastPlaybackCompletionHostTime;
    uint64_t _lastCaptureTransactionUSBTime;
    atomic_ullong _captureHotStreamStatsCounter;
    atomic_ullong _playbackHotStreamStatsCounter;
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    OpenA8DJTransferLedgerEntry _transferLedger[kTransferLedgerCapacity];
    atomic_uint_fast64_t _transferLedgerSequence;
    atomic_uint_fast64_t _transferLedgerCaptureQueueEntries;
    atomic_uint_fast64_t _transferLedgerCaptureCompleteEntries;
    atomic_uint_fast64_t _transferLedgerPlaybackQueueEntries;
    atomic_uint_fast64_t _transferLedgerPlaybackCompleteEntries;
    atomic_uint_fast64_t _transferLedgerPlaybackImplicitFirstFrameNumbers;
    atomic_uint_fast64_t _transferLedgerPlaybackFirstFrameMin;
    atomic_uint_fast64_t _transferLedgerPlaybackFirstFrameSamples;
    atomic_uint_fast64_t _transferLedgerPlaybackFirstFrameMax;
    atomic_uint_fast64_t _transferLedgerOutputReadFrames;
    atomic_uint_fast64_t _transferLedgerOutputStartupSilenceFrames;
    atomic_uint_fast64_t _transferLedgerOutputActiveUnderrunFrames;
    atomic_uint_fast64_t _transferLedgerOutputElasticDropFrames;
    atomic_uint_fast64_t _transferLedgerOutputElasticReplayFrames;
#endif
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    OpenA8DJCadenceDiagnostics _cadenceDiagnostics;
#endif
    NSMutableArray<OpenA8DJIsoTransfer *> *_captureTransferPool;
    NSMutableArray<OpenA8DJIsoTransfer *> *_playbackTransferPool;
    NSUInteger _captureTransferPoolCursor;
    NSUInteger _playbackTransferPoolCursor;
    pthread_mutex_t _transferPoolMutex;
#if OPENA8DJ_ENABLE_TRACE
    uint64_t _debugCaptureCheckGroups;
    uint64_t _debugInputCheckErrors;
    uint64_t _debugOutputPanicFlags;
    uint64_t _debugOutputFramesWritten;
    uint64_t _debugOutputFramesRead;
    uint64_t _debugOutputUnderruns;
    float _debugOutputPeak;
    uint64_t _debugCaptureTransfers;
    uint64_t _debugPlaybackTransfers;
    uint64_t _debugPlaybackTransactionFailures;
    uint64_t _debugPlaybackShortTransfers;
    uint64_t _debugPlaybackBytes;
    uint64_t _debugCaptureQueueFailures;
    uint64_t _debugPlaybackQueueFailures;
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    pthread_mutex_t _diagnosticMutex;
    float *_diagnosticWrittenBuffer;
    float *_diagnosticConsumedBuffer;
    float *_diagnosticInputBuffer;
    uint8_t *_diagnosticPackedInputBuffer;
    uint8_t *_diagnosticPackedOutputBuffer;
    OpenA8DJDiagnosticEvent *_diagnosticEvents;
    uint64_t _diagnosticWrittenFrames;
    uint64_t _diagnosticConsumedFrames;
    uint64_t _diagnosticInputFrames;
    uint64_t _diagnosticPackedInputBytes;
    uint64_t _diagnosticPackedInputDroppedBytes;
    uint64_t _diagnosticPackedOutputBytes;
    uint64_t _diagnosticPackedOutputDroppedBytes;
    atomic_ullong _diagnosticEventCount;
#endif
    atomic_bool _running;
    atomic_bool _streaming;
    atomic_bool _retirementUnsafe;
    atomic_uint_fast64_t _streamGeneration;
    atomic_uint _captureTransfersInFlight;
    BOOL _captureRetryScheduled;
    uint32_t _captureRetryDelayMs;
    pthread_mutex_t _bulkOutMutex;
    pthread_mutex_t _ep1Mutex;
    pthread_cond_t _ep1Cond;
    uint8_t _pendingCommand;
    bool _pendingActive;
    bool _pendingReady;
    bool _ep1ChannelInvalid;
    NSData *_pendingReply;
    uint8_t _controlState[256];
    atomic_uchar _inputMode;
    uint8_t _lastAudioParamsResetRateCode;
    uint8_t _lastAudioParamsResetDepth;
    uint8_t _lastAudioParamsResetOk;
    uint8_t _lastAudioParamsStreamRateCode;
    uint8_t _lastAudioParamsStreamDepth;
    uint8_t _lastAudioParamsStreamOk;
    uint16_t _lastAudioParamsResetBytesPerPacket;
    uint16_t _lastAudioParamsStreamBytesPerPacket;
    pthread_mutex_t _ipcClientsMutex;
    pthread_mutex_t _ipcWriterMutex[16];
    int _ipcListenFd;
    dev_t _ipcSocketPathDevice;
    ino_t _ipcSocketPathInode;
    BOOL _ipcSocketPathOwned;
    int _ipcClients[16];
    uint64_t _ipcClientGenerations[16];
    uint64_t _ipcNextGeneration;
    size_t _ipcClientCount;
    atomic_uint _ipcActiveHandlers;
    dispatch_source_t _streamKeepaliveTimer;
    MIDIClientRef _midiClient;
    MIDIEndpointRef _midiSource;
    MIDIEndpointRef _midiDestination;
}

- (instancetype)initWithSampleRate:(double)sampleRate
{
    self = [super init];
    if (self != nil) {
        atomic_init(&_sampleRate, sampleRate);
        _ep1Reads = dispatch_group_create();
        atomic_init(&_running, false);
        atomic_init(&_streaming, false);
        atomic_init(&_retirementUnsafe, false);
        atomic_init(&_streamGeneration, 0);
        atomic_init(&_captureTransfersInFlight, 0);
        atomic_init(&_ipcActiveHandlers, 0);
        atomic_init(&_inputMode, 0);
        atomic_init(&_inputSwapMask, 0);
        atomic_init(&_inputInvertLeftMask, 0);
        atomic_init(&_inputInvertRightMask, 0);
        atomic_init(&_inputSourceMap, kInputSourceIdentityMap);
        atomic_init(&_inputDecodeEnabled, atomic_load(&gInputDecodeEnabledPreference));
        atomic_init(&_inputDecodeActive, false);
        atomic_init(&_idlePlaybackGateActive, true);
        atomic_init(&_idlePlaybackResetPending, false);
        atomic_init(&_publishedOutputByteInFrame, OPENA8DJ_OUTPUT_START_BYTE);
        atomic_init(&_nextPlaybackFrameNumber, 0);
        _idlePlaybackSilentFrames = 0;
        atomic_init(&_playbackUseExplicitScheduling, true);
        atomic_init(&_playbackScheduleFailureStreak, 0);
        atomic_init(&_playbackTransfersInFlight, 0);
        atomic_init(&_captureSubmitAttemptsAtomic, 0);
        atomic_init(&_playbackSubmitAttemptsAtomic, 0);
        atomic_init(&_captureTransfersSubmittedAtomic, 0);
        atomic_init(&_playbackTransfersSubmittedAtomic, 0);
        atomic_init(&_playbackTransfersCompletedAtomic, 0);
        atomic_init(&_captureTransfersCompletedAtomic, 0);
        atomic_init(&_captureNominalSizeTransactions, 0);
        atomic_init(&_captureAlternateSizeTransactions, 0);
        atomic_init(&_captureRejectedSizeTransactions, 0);
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
        _preparedRuntimeBridge = NULL;
        atomic_init(&_preparedPlaybackSequenceAtomic, 0);
#endif
        atomic_init(&_outputFramesWrittenAtomic, 0);
#if OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
        AtomicStreamStatsReset(&_atomicStreamStats);
#endif
        atomic_init(&_captureHotStreamStatsCounter, 0);
        atomic_init(&_playbackHotStreamStatsCounter, 0);
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
        atomic_init(&_transferLedgerSequence, 0);
        atomic_init(&_transferLedgerCaptureQueueEntries, 0);
        atomic_init(&_transferLedgerCaptureCompleteEntries, 0);
        atomic_init(&_transferLedgerPlaybackQueueEntries, 0);
        atomic_init(&_transferLedgerPlaybackCompleteEntries, 0);
        atomic_init(&_transferLedgerPlaybackImplicitFirstFrameNumbers, 0);
        atomic_init(&_transferLedgerPlaybackFirstFrameMin, 0);
        atomic_init(&_transferLedgerPlaybackFirstFrameSamples, 0);
        atomic_init(&_transferLedgerPlaybackFirstFrameMax, 0);
        atomic_init(&_transferLedgerOutputReadFrames, 0);
        atomic_init(&_transferLedgerOutputStartupSilenceFrames, 0);
        atomic_init(&_transferLedgerOutputActiveUnderrunFrames, 0);
        atomic_init(&_transferLedgerOutputElasticDropFrames, 0);
        atomic_init(&_transferLedgerOutputElasticReplayFrames, 0);
        memset(_transferLedger, 0, sizeof(_transferLedger));
#endif
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
        CadenceReset(&_cadenceDiagnostics);
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
        pthread_mutex_init(&_diagnosticMutex, NULL);
        atomic_init(&_diagnosticEventCount, 0);
#endif
        _queue = dispatch_queue_create("org.opena8dj.driver.usb", OpenA8DJUSBQueueAttributes());
        _ep1Queue = dispatch_queue_create("org.opena8dj.driver.ep1", DISPATCH_QUEUE_SERIAL);
        _ipcQueue = dispatch_queue_create("org.opena8dj.driver.ipc", DISPATCH_QUEUE_SERIAL);
        pthread_mutex_init(&_bulkOutMutex, NULL);
        pthread_mutex_init(&_ep1Mutex, NULL);
        pthread_cond_init(&_ep1Cond, NULL);
        pthread_mutex_init(&_inputStatsMutex, NULL);
        pthread_mutex_init(&_streamStatsMutex, NULL);
        pthread_mutex_init(&_clockAnchorMutex, NULL);
        pthread_mutex_init(&_transferPoolMutex, NULL);
        pthread_mutex_init(&_ipcClientsMutex, NULL);
        _ipcListenFd = -1;
        _ipcSocketPathDevice = 0;
        _ipcSocketPathInode = 0;
        _ipcSocketPathOwned = NO;
        for (size_t i = 0; i < sizeof(_ipcClients) / sizeof(_ipcClients[0]); i++) {
            _ipcClients[i] = -1;
            _ipcClientGenerations[i] = 0;
            pthread_mutex_init(&_ipcWriterMutex[i], NULL);
        }
        _ipcNextGeneration = 1;
        RingInit(&_inputRing, kRingFrames, kChannels, true);
        RingInit(&_outputFifo, kRingFrames, kChannels, false);
        OutputTimelineInit(&_outputTimeline, kRingFrames, kChannels);
#if OPENA8DJ_ENABLE_TRANSFER_POOL
        _captureTransferPool = [NSMutableArray arrayWithCapacity:kCaptureQueueDepth];
        _playbackTransferPool = [NSMutableArray arrayWithCapacity:kPlaybackQueueMax];
#if OPENA8DJ_REUSE_ISOC_COMPLETION_HANDLERS
#if OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
        __unsafe_unretained OpenA8DJUSBEngine *rawSelf = self;
#else
        __weak OpenA8DJUSBEngine *weakSelf = self;
#endif
#endif
        for (uint32_t i = 0; i < kCaptureQueueDepth; i++) {
            OpenA8DJIsoTransfer *transfer =
                CreateIsoTransferWithCapacity(kCaptureIsoFramesPerTransfer,
                                              (NSUInteger)kCaptureIsoFramesPerTransfer * kIsoBytesPerFrame);
            if (transfer != nil) {
                transfer.pooled = YES;
#if OPENA8DJ_REUSE_ISOC_COMPLETION_HANDLERS
                __unsafe_unretained OpenA8DJIsoTransfer *rawTransfer = transfer;
                transfer.captureCompletionHandler =
                    ^(IOReturn status, IOUSBHostIsochronousTransaction *transactionList) {
#if OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
                        OpenA8DJUSBEngine *engine = rawSelf;
                        if (engine != nil) {
                            [engine handleCaptureTransfer:rawTransfer
                                                  status:status
                                            transactions:transactionList];
                        }
#else
                        OpenA8DJUSBEngine *strongSelf = weakSelf;
                        if (strongSelf != nil) {
                            [strongSelf handleCaptureTransfer:rawTransfer
                                                       status:status
                                                 transactions:transactionList];
                        }
#endif
                    };
#endif
                [_captureTransferPool addObject:transfer];
            }
        }
        for (uint32_t i = 0; i < kPlaybackQueueMax; i++) {
            OpenA8DJIsoTransfer *transfer =
                CreateIsoTransferWithCapacity(kPlaybackIsoFramesPerTransfer,
                                              (NSUInteger)kPlaybackIsoFramesPerTransfer * kIsoBytesPerFrame);
            if (transfer != nil) {
                transfer.pooled = YES;
                transfer.slotIndex = i;
#if OPENA8DJ_REUSE_ISOC_COMPLETION_HANDLERS
                __unsafe_unretained OpenA8DJIsoTransfer *rawTransfer = transfer;
                transfer.playbackCompletionHandler =
                    ^(IOReturn status, IOUSBHostIsochronousTransaction *transactionList) {
#if OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
                        OpenA8DJUSBEngine *engine = rawSelf;
                        if (engine != nil) {
                            [engine handlePlaybackTransfer:rawTransfer
                                                   status:status
                                             transactions:transactionList];
                        }
#else
                        OpenA8DJUSBEngine *strongSelf = weakSelf;
                        if (strongSelf != nil) {
                            [strongSelf handlePlaybackTransfer:rawTransfer
                                                        status:status
                                                  transactions:transactionList];
                        }
#endif
                    };
#endif
                [_playbackTransferPool addObject:transfer];
            }
        }
#endif
    }
    return self;
}

- (double)sampleRate
{
    return atomic_load(&_sampleRate);
}

- (void)dealloc
{
    [self close];
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    OpenA8DJPreparedRuntimeBridgeDestroy(_preparedRuntimeBridge);
    _preparedRuntimeBridge = NULL;
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    pthread_mutex_lock(&_diagnosticMutex);
    free(_diagnosticWrittenBuffer);
    free(_diagnosticConsumedBuffer);
    free(_diagnosticInputBuffer);
    free(_diagnosticPackedInputBuffer);
    free(_diagnosticPackedOutputBuffer);
    free(_diagnosticEvents);
    pthread_mutex_unlock(&_diagnosticMutex);
    pthread_mutex_destroy(&_diagnosticMutex);
#endif
    pthread_mutex_destroy(&_ipcClientsMutex);
    for (size_t i = 0; i < sizeof(_ipcWriterMutex) / sizeof(_ipcWriterMutex[0]); i++) {
        pthread_mutex_destroy(&_ipcWriterMutex[i]);
    }
    pthread_mutex_destroy(&_clockAnchorMutex);
    pthread_mutex_destroy(&_streamStatsMutex);
    pthread_mutex_destroy(&_inputStatsMutex);
    pthread_mutex_destroy(&_transferPoolMutex);
    pthread_cond_destroy(&_ep1Cond);
    pthread_mutex_destroy(&_ep1Mutex);
    pthread_mutex_destroy(&_bulkOutMutex);
    RingDestroy(&_inputRing);
    RingDestroy(&_outputFifo);
    OutputTimelineDestroy(&_outputTimeline);
}

#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
static const char *OpenA8DJDiagnosticDir(void)
{
    const char *dir = getenv("OPENA8DJ_DIAGNOSTIC_DIR");
    if (dir != NULL && dir[0] != '\0') {
        return dir;
    }
    return kDefaultDiagnosticDir;
}

static bool OpenA8DJDiagnosticPath(char *buffer, size_t bufferSize, const char *filename)
{
    if (buffer == NULL || bufferSize == 0 || filename == NULL) {
        return false;
    }
    const char *dir = OpenA8DJDiagnosticDir();
    const int written = snprintf(buffer, bufferSize, "%s/%s", dir, filename);
    return written > 0 && (size_t)written < bufferSize;
}

- (void)openDiagnosticCapture
{
    pthread_mutex_lock(&_diagnosticMutex);
    free(_diagnosticWrittenBuffer);
    free(_diagnosticConsumedBuffer);
    free(_diagnosticInputBuffer);
    free(_diagnosticPackedInputBuffer);
    free(_diagnosticPackedOutputBuffer);
    free(_diagnosticEvents);
    _diagnosticWrittenBuffer = calloc((size_t)kDiagnosticCaptureMaxFrames * kChannels, sizeof(float));
    _diagnosticConsumedBuffer = calloc((size_t)kDiagnosticCaptureMaxFrames * kChannels, sizeof(float));
    _diagnosticInputBuffer = calloc((size_t)kDiagnosticCaptureMaxFrames * kChannels, sizeof(float));
    _diagnosticPackedInputBuffer = calloc((size_t)kDiagnosticPackedMaxBytes, sizeof(uint8_t));
    _diagnosticPackedOutputBuffer = calloc((size_t)kDiagnosticPackedMaxBytes, sizeof(uint8_t));
    _diagnosticEvents = calloc(kDiagnosticEventMaxCount, sizeof(OpenA8DJDiagnosticEvent));
    _diagnosticWrittenFrames = 0;
    _diagnosticConsumedFrames = 0;
    _diagnosticInputFrames = 0;
    _diagnosticPackedInputBytes = 0;
    _diagnosticPackedInputDroppedBytes = 0;
    _diagnosticPackedOutputBytes = 0;
    _diagnosticPackedOutputDroppedBytes = 0;
    atomic_store(&_diagnosticEventCount, 0);
    (void)mkdir(OpenA8DJDiagnosticDir(), 0755);
    char metaPath[1024];
    char inputLoopbackPath[1024];
    char inputPackedPath[1024];
    char outputPackedPath[1024];
    char eventsPath[1024];
    const bool pathsReady =
        OpenA8DJDiagnosticPath(metaPath, sizeof(metaPath), "opena8dj-output-capture.txt") &&
        OpenA8DJDiagnosticPath(inputLoopbackPath, sizeof(inputLoopbackPath), "opena8dj-input-loopback-f32.raw") &&
        OpenA8DJDiagnosticPath(inputPackedPath, sizeof(inputPackedPath), "opena8dj-input-packed-usb.raw") &&
        OpenA8DJDiagnosticPath(outputPackedPath, sizeof(outputPackedPath), "opena8dj-output-packed-usb.raw") &&
        OpenA8DJDiagnosticPath(eventsPath, sizeof(eventsPath), "opena8dj-output-events.tsv");
    FILE *meta = pathsReady ? fopen(metaPath, "w") : NULL;
    if (meta != NULL) {
        fprintf(meta,
                "sample_rate=%.0f\nchannels=%u\nformat=f32le-interleaved\n"
                "input_loopback_file=%s\n"
                "input_packed_usb_file=%s\n"
                "packed_usb_file=%s\n"
                "events_file=%s\n",
                _sampleRate,
                (unsigned)kChannels,
                inputLoopbackPath,
                inputPackedPath,
                outputPackedPath,
                eventsPath);
        fclose(meta);
    }
    pthread_mutex_unlock(&_diagnosticMutex);
}

- (void)appendDiagnosticFrames:(float **)bufferPtr counter:(uint64_t *)counter frames:(const float *)frames count:(uint32_t)count
{
    pthread_mutex_lock(&_diagnosticMutex);
    float *buffer = bufferPtr != NULL ? *bufferPtr : NULL;
    if (buffer == NULL || counter == NULL || frames == NULL || count == 0) {
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    uint64_t current = *counter;
    if (current >= kDiagnosticCaptureMaxFrames) {
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    uint32_t writable = count;
    if (current + writable > kDiagnosticCaptureMaxFrames) {
        writable = (uint32_t)(kDiagnosticCaptureMaxFrames - current);
    }
    memcpy(&buffer[(size_t)current * kChannels],
           frames,
           (size_t)writable * kChannels * sizeof(float));
    *counter = current + writable;
    pthread_mutex_unlock(&_diagnosticMutex);
}

- (void)appendDiagnosticPackedBytes:(const uint8_t *)bytes length:(NSUInteger)length
{
    pthread_mutex_lock(&_diagnosticMutex);
    if (_diagnosticPackedOutputBuffer == NULL || bytes == NULL || length == 0) {
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    uint64_t current = _diagnosticPackedOutputBytes;
    if (current >= kDiagnosticPackedMaxBytes) {
        _diagnosticPackedOutputDroppedBytes += length;
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    uint64_t writable = (uint64_t)length;
    if (current + writable > kDiagnosticPackedMaxBytes) {
        writable = kDiagnosticPackedMaxBytes - current;
        _diagnosticPackedOutputDroppedBytes += (uint64_t)length - writable;
    }
    memcpy(_diagnosticPackedOutputBuffer + current, bytes, (size_t)writable);
    _diagnosticPackedOutputBytes = current + writable;
    pthread_mutex_unlock(&_diagnosticMutex);
}

- (void)appendDiagnosticPackedInputBytes:(const uint8_t *)bytes length:(NSUInteger)length
{
    pthread_mutex_lock(&_diagnosticMutex);
    if (_diagnosticPackedInputBuffer == NULL || bytes == NULL || length == 0) {
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    uint64_t current = _diagnosticPackedInputBytes;
    if (current >= kDiagnosticPackedMaxBytes) {
        _diagnosticPackedInputDroppedBytes += length;
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    uint64_t writable = (uint64_t)length;
    if (current + writable > kDiagnosticPackedMaxBytes) {
        writable = kDiagnosticPackedMaxBytes - current;
        _diagnosticPackedInputDroppedBytes += (uint64_t)length - writable;
    }
    memcpy(_diagnosticPackedInputBuffer + current, bytes, (size_t)writable);
    _diagnosticPackedInputBytes = current + writable;
    pthread_mutex_unlock(&_diagnosticMutex);
}

- (void)appendDiagnosticEventType:(uint16_t)type
                      frameNumber:(int64_t)frameNumber
                            count:(uint32_t)count
                            flags:(uint16_t)flags
                            value:(uint32_t)value
                            extra:(uint32_t)extra
{
    pthread_mutex_lock(&_diagnosticMutex);
    if (_diagnosticEvents == NULL) {
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    unsigned long long index = atomic_fetch_add(&_diagnosticEventCount, 1);
    if (index >= kDiagnosticEventMaxCount) {
        pthread_mutex_unlock(&_diagnosticMutex);
        return;
    }
    OpenA8DJDiagnosticEvent *event = &_diagnosticEvents[index];
    event->hostTime = mach_absolute_time();
    event->frameNumber = frameNumber;
    event->count = count;
    event->type = type;
    event->flags = flags;
    event->value = value;
    event->extra = extra;
    pthread_mutex_unlock(&_diagnosticMutex);
}

- (void)closeDiagnosticCapture
{
    pthread_mutex_lock(&_diagnosticMutex);
    if (_diagnosticWrittenBuffer != NULL) {
        char path[1024];
        FILE *file = OpenA8DJDiagnosticPath(path, sizeof(path), "opena8dj-output-written-f32.raw") ? fopen(path, "wb") : NULL;
        if (file != NULL) {
            fwrite(_diagnosticWrittenBuffer,
                   sizeof(float) * kChannels,
                   (size_t)_diagnosticWrittenFrames,
                   file);
            fclose(file);
        }
        free(_diagnosticWrittenBuffer);
        _diagnosticWrittenBuffer = NULL;
    }
    if (_diagnosticConsumedBuffer != NULL) {
        char path[1024];
        FILE *file = OpenA8DJDiagnosticPath(path, sizeof(path), "opena8dj-output-consumed-f32.raw") ? fopen(path, "wb") : NULL;
        if (file != NULL) {
            fwrite(_diagnosticConsumedBuffer,
                   sizeof(float) * kChannels,
                   (size_t)_diagnosticConsumedFrames,
                   file);
            fclose(file);
        }
        free(_diagnosticConsumedBuffer);
        _diagnosticConsumedBuffer = NULL;
    }
    if (_diagnosticInputBuffer != NULL) {
        char path[1024];
        FILE *file = OpenA8DJDiagnosticPath(path, sizeof(path), "opena8dj-input-loopback-f32.raw") ? fopen(path, "wb") : NULL;
        if (file != NULL) {
            fwrite(_diagnosticInputBuffer,
                   sizeof(float) * kChannels,
                   (size_t)_diagnosticInputFrames,
                   file);
            fclose(file);
        }
        free(_diagnosticInputBuffer);
        _diagnosticInputBuffer = NULL;
    }
    if (_diagnosticPackedInputBuffer != NULL) {
        char path[1024];
        FILE *file = OpenA8DJDiagnosticPath(path, sizeof(path), "opena8dj-input-packed-usb.raw") ? fopen(path, "wb") : NULL;
        if (file != NULL) {
            fwrite(_diagnosticPackedInputBuffer,
                   sizeof(uint8_t),
                   (size_t)_diagnosticPackedInputBytes,
                   file);
            fclose(file);
        }
        free(_diagnosticPackedInputBuffer);
        _diagnosticPackedInputBuffer = NULL;
    }
    if (_diagnosticPackedOutputBuffer != NULL) {
        char path[1024];
        FILE *file = OpenA8DJDiagnosticPath(path, sizeof(path), "opena8dj-output-packed-usb.raw") ? fopen(path, "wb") : NULL;
        if (file != NULL) {
            fwrite(_diagnosticPackedOutputBuffer,
                   sizeof(uint8_t),
                   (size_t)_diagnosticPackedOutputBytes,
                   file);
            fclose(file);
        }
        free(_diagnosticPackedOutputBuffer);
        _diagnosticPackedOutputBuffer = NULL;
    }
    unsigned long long eventCount = atomic_load(&_diagnosticEventCount);
    unsigned long long eventWriteCount = eventCount;
    if (eventWriteCount > kDiagnosticEventMaxCount) {
        eventWriteCount = kDiagnosticEventMaxCount;
    }
    if (_diagnosticEvents != NULL) {
        char path[1024];
        FILE *file = OpenA8DJDiagnosticPath(path, sizeof(path), "opena8dj-output-events.tsv") ? fopen(path, "w") : NULL;
        if (file != NULL) {
            fprintf(file, "index\ttype\ttimeline\thost_time\tframe_number\tcount\tflags\tvalue\textra\n");
            for (unsigned long long index = 0; index < eventWriteCount; index++) {
                const OpenA8DJDiagnosticEvent *event = &_diagnosticEvents[index];
                fprintf(file,
                        "%llu\t%s\t%s\t%llu\t%lld\t%u\t0x%04x\t%u\t%u\n",
                        index,
                        DiagnosticEventName(event->type),
                        DiagnosticEventTimelineName(event),
                        (unsigned long long)event->hostTime,
                        (long long)event->frameNumber,
                        event->count,
                        (unsigned)event->flags,
                        event->value,
                        event->extra);
            }
            fclose(file);
        }
        free(_diagnosticEvents);
        _diagnosticEvents = NULL;
    }
    char metaPath[1024];
    FILE *meta = OpenA8DJDiagnosticPath(metaPath, sizeof(metaPath), "opena8dj-output-capture.txt") ? fopen(metaPath, "a") : NULL;
    if (meta != NULL) {
        fprintf(meta,
                "written_frames=%llu\nconsumed_frames=%llu\ninput_loopback_frames=%llu\n"
                "packed_input_bytes=%llu\npacked_input_dropped_bytes=%llu\n"
                "packed_output_bytes=%llu\npacked_output_dropped_bytes=%llu\n"
                "diagnostic_events=%llu\ndiagnostic_events_written=%llu\n",
                _diagnosticWrittenFrames,
                _diagnosticConsumedFrames,
                _diagnosticInputFrames,
                _diagnosticPackedInputBytes,
                _diagnosticPackedInputDroppedBytes,
                _diagnosticPackedOutputBytes,
                _diagnosticPackedOutputDroppedBytes,
                eventCount,
                eventWriteCount);
        fclose(meta);
    }
    pthread_mutex_unlock(&_diagnosticMutex);
}
#endif

- (BOOL)sendCommand:(uint8_t)command
            payload:(const uint8_t *)payload
      payloadLength:(NSUInteger)payloadLength
              reply:(NSMutableData **)replyOut
        replyLength:(NSUInteger *)replyLengthOut
{
    for (int attempt = 0; attempt < 3; attempt++) {
        struct timespec pendingDeadline;
        clock_gettime(CLOCK_REALTIME, &pendingDeadline);
        pendingDeadline.tv_sec += 2;
        NSMutableData *outData = [NSMutableData dataWithLength:1 + payloadLength];
        uint8_t *outBytes = outData.mutableBytes;
        outBytes[0] = command;
        if (payload != NULL && payloadLength > 0) {
            memcpy(outBytes + 1, payload, payloadLength);
        }

        bool expectsReply = replyOut != NULL || replyLengthOut != NULL ||
                            command == kCommandGetDeviceInfo ||
                            command == kCommandAudioParams ||
                            command == kCommandReadIO;
        pthread_mutex_lock(&_ep1Mutex);
        int pendingWaitStatus = 0;
        while (_pendingActive && pendingWaitStatus == 0) {
            pendingWaitStatus = pthread_cond_timedwait(&_ep1Cond, &_ep1Mutex, &pendingDeadline);
        }
        if (_pendingActive || _ep1ChannelInvalid) {
            if (_pendingActive) {
                // Replies have no transaction ID. Retire this command channel
                // rather than allowing a late reply to complete a new request.
                _ep1ChannelInvalid = true;
            }
            pthread_mutex_unlock(&_ep1Mutex);
            USBTrace("bulk command channel unavailable command=0x%02x wait=%d", command, pendingWaitStatus);
            return NO;
        }
        if (expectsReply) {
            _pendingCommand = command;
            _pendingActive = true;
            _pendingReady = false;
            _pendingReply = nil;
        }
        pthread_mutex_unlock(&_ep1Mutex);

        NSUInteger bytesTransferred = 0;
        NSError *error = nil;
        pthread_mutex_lock(&_bulkOutMutex);
        BOOL sent = [_bulkOutPipe sendIORequestWithData:outData
                                       bytesTransferred:&bytesTransferred
                                      completionTimeout:1.0
                                                  error:&error];
        pthread_mutex_unlock(&_bulkOutMutex);
        if (!sent) {
            USBTrace("bulk OUT failed command=0x%02x error=%s", command, NSErrorText(error));
            pthread_mutex_lock(&_ep1Mutex);
            if (expectsReply && _pendingActive && _pendingCommand == command) {
                _pendingActive = false;
                _pendingReady = false;
                _pendingReply = nil;
                pthread_cond_broadcast(&_ep1Cond);
            }
            pthread_mutex_unlock(&_ep1Mutex);
            return NO;
        }

        if (!expectsReply) {
            return YES;
        }

        struct timespec deadline;
        clock_gettime(CLOCK_REALTIME, &deadline);
        deadline.tv_sec += 2;

        pthread_mutex_lock(&_ep1Mutex);
        int waitStatus = 0;
        while (!_pendingReady && _pendingActive && waitStatus == 0) {
            waitStatus = pthread_cond_timedwait(&_ep1Cond, &_ep1Mutex, &deadline);
        }
        NSData *reply = _pendingReply;
        bool ok = _pendingReady && reply != nil;
        if (!ok) {
            _ep1ChannelInvalid = true;
        }
        _pendingActive = false;
        _pendingReady = false;
        _pendingReply = nil;
        pthread_cond_broadcast(&_ep1Cond);
        pthread_mutex_unlock(&_ep1Mutex);

        if (ok) {
            if (replyOut != NULL) *replyOut = [reply mutableCopy];
            if (replyLengthOut != NULL) *replyLengthOut = reply.length;
            return YES;
        }

        USBTrace("bulk command timeout command=0x%02x wait=%d", command, waitStatus);
        usleep(100000);
    }
    return NO;
}

- (BOOL)sendCommandNoReply:(uint8_t)command payload:(const uint8_t *)payload payloadLength:(NSUInteger)payloadLength
{
    NSMutableData *outData = [NSMutableData dataWithLength:1 + payloadLength];
    uint8_t *outBytes = outData.mutableBytes;
    outBytes[0] = command;
    if (payload != NULL && payloadLength > 0) {
        memcpy(outBytes + 1, payload, payloadLength);
    }

    NSUInteger bytesTransferred = 0;
    NSError *error = nil;
    pthread_mutex_lock(&_bulkOutMutex);
    BOOL sent = [_bulkOutPipe sendIORequestWithData:outData
                                   bytesTransferred:&bytesTransferred
                                  completionTimeout:0.2
                                              error:&error];
    pthread_mutex_unlock(&_bulkOutMutex);
    if (!sent) {
        USBTrace("bulk OUT no-reply failed command=0x%02x error=%s", command, NSErrorText(error));
    }
    return sent;
}

- (BOOL)getDeviceInfo
{
    NSMutableData *reply = nil;
    NSUInteger replyLength = 0;
    if (![self sendCommand:kCommandGetDeviceInfo payload:NULL payloadLength:0 reply:&reply replyLength:&replyLength]) {
        return NO;
    }
    if (replyLength < 1 + sizeof(CaiaqDeviceSpec)) {
        USBTrace("short GET_DEVICE_INFO reply length=%lu", (unsigned long)replyLength);
        return NO;
    }
    const uint8_t *bytes = reply.bytes;
    if (bytes[0] != kCommandGetDeviceInfo) {
        USBTrace("unexpected GET_DEVICE_INFO reply command=0x%02x", bytes[0]);
        return NO;
    }
    memcpy(&_spec, bytes + 1, sizeof(_spec));
    _spec.fwVersion = le16(_spec.fwVersion);
    USBTrace("device info fw=%u in=%u out=%u midi=%u/%u align=%u",
             _spec.fwVersion,
             _spec.numAnalogAudioIn,
             _spec.numAnalogAudioOut,
             _spec.numMidiIn,
             _spec.numMidiOut,
             _spec.dataAlignment);
    return YES;
}

- (BOOL)sendAudioParamsWithRateCode:(uint8_t)rateCode
                               depth:(uint8_t)depth
                      bytesPerPacket:(uint16_t)bpp
                                name:(const char *)name
{
    uint8_t payload[5] = {
        (uint8_t)rateCode,
        depth,
        (uint8_t)(bpp & 0xff),
        (uint8_t)(bpp >> 8),
        1
    };
    NSMutableData *reply = nil;
    NSUInteger replyLength = 0;
    if (![self sendCommand:kCommandAudioParams payload:payload payloadLength:sizeof(payload) reply:&reply replyLength:&replyLength]) {
        return NO;
    }
    const uint8_t *bytes = reply.bytes;
    BOOL ok = replyLength >= 2 && bytes[0] == kCommandAudioParams && bytes[1] == 1;
    pthread_mutex_lock(&_ep1Mutex);
    if (name != NULL && strcmp(name, "reset") == 0) {
        _lastAudioParamsResetRateCode = rateCode;
        _lastAudioParamsResetDepth = depth;
        _lastAudioParamsResetBytesPerPacket = bpp;
        _lastAudioParamsResetOk = ok ? 1 : 0;
    } else if (name != NULL && strcmp(name, "stream") == 0) {
        _lastAudioParamsStreamRateCode = rateCode;
        _lastAudioParamsStreamDepth = depth;
        _lastAudioParamsStreamBytesPerPacket = bpp;
        _lastAudioParamsStreamOk = ok ? 1 : 0;
    }
    pthread_mutex_unlock(&_ep1Mutex);
    USBTrace("audio params %s rateCode=0x%02x depth=%u bpp=%u ok=%d",
             name != NULL ? name : "set",
             rateCode,
             depth,
             bpp,
             ok);
    return ok;
}

- (BOOL)sendAudioParamsNoReplyWithRateCode:(uint8_t)rateCode
                                     depth:(uint8_t)depth
                            bytesPerPacket:(uint16_t)bpp
                                      name:(const char *)name
{
    uint8_t payload[5] = {
        (uint8_t)rateCode,
        depth,
        (uint8_t)(bpp & 0xff),
        (uint8_t)(bpp >> 8),
        1
    };
    BOOL sent = [self sendCommandNoReply:kCommandAudioParams payload:payload payloadLength:sizeof(payload)];
    pthread_mutex_lock(&_ep1Mutex);
    if (name != NULL && strcmp(name, "reset") == 0) {
        _lastAudioParamsResetRateCode = rateCode;
        _lastAudioParamsResetDepth = depth;
        _lastAudioParamsResetBytesPerPacket = bpp;
        _lastAudioParamsResetOk = sent ? 2 : 0;
    }
    pthread_mutex_unlock(&_ep1Mutex);
    USBTrace("audio params %s no-reply rateCode=0x%02x depth=%u bpp=%u sent=%d",
             name != NULL ? name : "set",
             rateCode,
             depth,
             bpp,
             sent);
    return sent;
}

- (void)resetAudioParamsBeforeStream
{
#if OPENA8DJ_RESET_AUDIO_PARAMS_BEFORE_STREAM
    uint16_t bpp = CalculateBytesPerPacket(&_spec, _sampleRate);
#if OPENA8DJ_AUDIO_PARAMS_RESET_WAIT_FOR_REPLY
    if (![self sendAudioParamsWithRateCode:0xff depth:0 bytesPerPacket:bpp name:"reset"]) {
        USBTrace("audio params reset did not complete; continuing to stream setup");
    }
#else
    if (![self sendAudioParamsNoReplyWithRateCode:0xff depth:0 bytesPerPacket:bpp name:"reset"]) {
        USBTrace("audio params reset no-reply send failed; continuing to stream setup");
    }
#if OPENA8DJ_AUDIO_PARAMS_RESET_SETTLE_USEC > 0
    usleep(OPENA8DJ_AUDIO_PARAMS_RESET_SETTLE_USEC);
#endif
#endif
#else
    USBTrace("audio params reset skipped before stream setup");
#endif
}

- (BOOL)setAudioParamsForRate:(double)sampleRate
{
    int rateCode = SampleRateCode(sampleRate);
    if (rateCode < 0) {
        USBTrace("unsupported sample rate %.0f", sampleRate);
        return NO;
    }
    uint16_t bpp = CalculateBytesPerPacket(&_spec, sampleRate);
    return [self sendAudioParamsWithRateCode:(uint8_t)rateCode
                                       depth:2
                              bytesPerPacket:bpp
                                        name:"stream"];
}

- (void)loadControlPayload:(OpenA8DJControlPayload *)payload
{
    if (payload == NULL) {
        return;
    }
    pthread_mutex_lock(&_ep1Mutex);
    payload->inputMode = _controlState[0];
    payload->gndLiftTCVinyl = (_controlState[3] & (1u << 0)) ? 1 : 0;
    payload->gndLiftTCCDLine = (_controlState[3] & (1u << 1)) ? 1 : 0;
    payload->gndLiftPhono = (_controlState[3] & (1u << 2)) ? 1 : 0;
    payload->softwareLock = (_controlState[5] & (1u << 0)) ? 1 : 0;
    pthread_mutex_unlock(&_ep1Mutex);
    payload->inputSwapMask = (uint8_t)(atomic_load(&_inputSwapMask) & kInputTransformPairMask);
    payload->inputInvertLeftMask = (uint8_t)(atomic_load(&_inputInvertLeftMask) & kInputTransformPairMask);
    payload->inputInvertRightMask = (uint8_t)(atomic_load(&_inputInvertRightMask) & kInputTransformPairMask);
    uint32_t sourceMap = atomic_load(&_inputSourceMap);
    for (uint32_t stream = 0; stream < kStreams; stream++) {
        uint8_t source = (uint8_t)((sourceMap >> (stream * 4)) & 0x0f);
        payload->inputSource[stream] = source < kStreams ? source : (uint8_t)stream;
    }
    payload->inputDecodeEnabled = atomic_load(&_inputDecodeEnabled) ? 1 : 0;
}

- (void)storeControlPayload:(const OpenA8DJControlPayload *)payload
{
    if (payload == NULL) {
        return;
    }
    pthread_mutex_lock(&_ep1Mutex);
    _controlState[0] = payload->inputMode <= 2 ? payload->inputMode : 0;
    atomic_store_explicit(&_inputMode, _controlState[0], memory_order_relaxed);
    if (payload->gndLiftTCVinyl) _controlState[3] |= (1u << 0); else _controlState[3] &= ~(1u << 0);
    if (payload->gndLiftTCCDLine) _controlState[3] |= (1u << 1); else _controlState[3] &= ~(1u << 1);
    if (payload->gndLiftPhono) _controlState[3] |= (1u << 2); else _controlState[3] &= ~(1u << 2);
    if (payload->softwareLock) _controlState[5] |= (1u << 0); else _controlState[5] &= ~(1u << 0);
    pthread_mutex_unlock(&_ep1Mutex);
    atomic_store(&_inputSwapMask, payload->inputSwapMask & kInputTransformPairMask);
    atomic_store(&_inputInvertLeftMask, payload->inputInvertLeftMask & kInputTransformPairMask);
    atomic_store(&_inputInvertRightMask, payload->inputInvertRightMask & kInputTransformPairMask);
    uint32_t sourceMap = 0;
    for (uint32_t stream = 0; stream < kStreams; stream++) {
        uint8_t source = payload->inputSource[stream] < kStreams ? payload->inputSource[stream] : (uint8_t)stream;
        sourceMap |= ((uint32_t)source) << (stream * 4);
    }
    atomic_store(&_inputSourceMap, sourceMap);
    [self setInputDecodeEnabled:(payload->inputDecodeEnabled != 0)];
}

- (BOOL)readControls
{
    const uint8_t autoMsgPayload[3] = {1, 0, 0};
    (void)[self sendCommandNoReply:kCommandAutoMsg payload:autoMsgPayload payloadLength:sizeof(autoMsgPayload)];

    NSMutableData *reply = nil;
    NSUInteger replyLength = 0;
    if (![self sendCommand:kCommandReadIO payload:NULL payloadLength:0 reply:&reply replyLength:&replyLength]) {
        USBTrace("READ_IO failed");
        return NO;
    }
    if (replyLength < 2 || ((const uint8_t *)reply.bytes)[0] != kCommandReadIO) {
        USBTrace("READ_IO unexpected reply length=%lu", (unsigned long)replyLength);
        return NO;
    }
    NSUInteger copyLength = replyLength - 1;
    if (copyLength > sizeof(_controlState)) {
        copyLength = sizeof(_controlState);
    }
    pthread_mutex_lock(&_ep1Mutex);
    memset(_controlState, 0, sizeof(_controlState));
    memcpy(_controlState, ((const uint8_t *)reply.bytes) + 1, copyLength);
    atomic_store_explicit(&_inputMode, _controlState[0], memory_order_relaxed);
    bool needsDefaultFixup = _controlState[1] != 2 || _controlState[2] != 3 || _controlState[4] != 2;
    if (needsDefaultFixup) {
        _controlState[1] = 2;
        _controlState[2] = 3;
        _controlState[4] = 2;
    }
    pthread_mutex_unlock(&_ep1Mutex);
    USBTrace("READ_IO ok bytes=%lu", (unsigned long)copyLength);
    if (needsDefaultFixup) {
        uint8_t state[6];
        pthread_mutex_lock(&_ep1Mutex);
        memcpy(state, _controlState, sizeof(state));
        pthread_mutex_unlock(&_ep1Mutex);
        (void)[self sendCommandNoReply:kCommandWriteIO payload:state payloadLength:sizeof(state)];
    }
    return YES;
}

- (void)applyTimecodeVinylDefaults
{
    pthread_mutex_lock(&_ep1Mutex);
    _controlState[0] = 0;
    atomic_store_explicit(&_inputMode, _controlState[0], memory_order_relaxed);
    _controlState[3] &= ~(uint8_t)0x07;
    _controlState[5] |= (1u << 0);
    pthread_mutex_unlock(&_ep1Mutex);
    atomic_store(&_inputDecodeEnabled, true);
    atomic_store(&_inputSwapMask, 0);
    atomic_store(&_inputInvertLeftMask, 0);
    atomic_store(&_inputInvertRightMask, 0);
    atomic_store(&_inputSourceMap, kInputSourceIdentityMap);
    (void)[self writeControls];
}

- (BOOL)applyPlaybackProfileDefaults
{
    pthread_mutex_lock(&_ep1Mutex);
    _controlState[0] = 1;
    atomic_store_explicit(&_inputMode, _controlState[0], memory_order_relaxed);
    _controlState[3] &= ~(uint8_t)0x07;
    _controlState[5] &= ~(uint8_t)(1u << 0);
    pthread_mutex_unlock(&_ep1Mutex);
    atomic_store(&_inputDecodeEnabled, false);
    atomic_store(&_inputDecodeActive, false);
    atomic_store(&_inputSwapMask, 0);
    atomic_store(&_inputInvertLeftMask, 0);
    atomic_store(&_inputInvertRightMask, 0);
    atomic_store(&_inputSourceMap, kInputSourceIdentityMap);
    return [self writeControls];
}

- (BOOL)writeControls
{
    uint8_t state[kA8DJControlStateBytes];
    pthread_mutex_lock(&_ep1Mutex);
    memcpy(state, _controlState, sizeof(state));
    pthread_mutex_unlock(&_ep1Mutex);
    BOOL ok = [self sendCommandNoReply:kCommandWriteIO payload:state payloadLength:sizeof(state)];
    USBTrace("WRITE_IO ok=%d", ok);
    return ok;
}

- (BOOL)openUSB
{
    io_service_t deviceService = FindDeviceService();
    if (deviceService == IO_OBJECT_NULL) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ Audio 8 DJ USB device not found");
        return NO;
    }

    NSError *error = nil;
    _device = [[IOUSBHostDevice alloc] initWithIOService:deviceService
                                                 options:IOUSBHostObjectInitOptionsDeviceSeize
                                                   queue:_queue
                                                   error:&error
                                         interestHandler:nil];
    IOObjectRelease(deviceService);
    if (_device == nil) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ open device failed: %{public}s", NSErrorText(error));
        return NO;
    }

    error = nil;
    if (![_device configureWithValue:kConfigurationValue matchInterfaces:YES error:&error]) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ configure failed: %{public}s", NSErrorText(error));
        return NO;
    }

    io_service_t interfaceService = FindInterfaceServiceWithRetry(2.0);
    if (interfaceService == IO_OBJECT_NULL) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ interface service not found");
        return NO;
    }

    error = nil;
    _interface = [[IOUSBHostInterface alloc] initWithIOService:interfaceService
                                                      options:IOUSBHostObjectInitOptionsDeviceSeize
                                                        queue:_queue
                                                        error:&error
                                              interestHandler:nil];
    IOObjectRelease(interfaceService);
    if (_interface == nil) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ open interface failed: %{public}s", NSErrorText(error));
        return NO;
    }

#if OPENA8DJ_SELECT_ALT0_BEFORE_ALT1
    error = nil;
    if (![_interface selectAlternateSetting:0 error:&error]) {
        USBTrace("select alt0 diagnostic failed: %s", NSErrorText(error));
    } else {
        USBTrace("select alt0 diagnostic ok");
    }
#endif

    error = nil;
    if (![_interface selectAlternateSetting:kAlternateSetting error:&error]) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ select alt failed: %{public}s", NSErrorText(error));
        return NO;
    }

    _bulkOutPipe = [_interface copyPipeWithAddress:kEndpointControlOut error:&error];
    if (_bulkOutPipe == nil) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ open bulk OUT failed: %{public}s", NSErrorText(error));
        return NO;
    }
    _bulkInPipe = [_interface copyPipeWithAddress:kEndpointControlIn error:&error];
    if (_bulkInPipe == nil) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ open bulk IN failed: %{public}s", NSErrorText(error));
        return NO;
    }

    pthread_mutex_lock(&_ep1Mutex);
    _ep1ChannelInvalid = false;
    _pendingActive = false;
    _pendingReady = false;
    _pendingReply = nil;
    pthread_cond_broadcast(&_ep1Cond);
    pthread_mutex_unlock(&_ep1Mutex);
    atomic_store(&_running, true);
    __weak OpenA8DJUSBEngine *weakSelf = self;
    dispatch_async(_ep1Queue, ^{
        [weakSelf ep1ReadLoop];
    });

    if (![self getDeviceInfo]) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ device info handshake failed");
        return NO;
    }
    (void)[self readControls];
    [self applyTimecodeVinylDefaults];

    _capturePipe = [_interface copyPipeWithAddress:kEndpointIsoCapture error:&error];
    if (_capturePipe == nil) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ open isoc IN failed: %{public}s", NSErrorText(error));
        return NO;
    }
    _playbackPipe = [_interface copyPipeWithAddress:kEndpointIsoPlayback error:&error];
    if (_playbackPipe == nil) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ open isoc OUT failed: %{public}s", NSErrorText(error));
        return NO;
    }
    [self startIPCServer];
    return YES;
}

- (void)setupMIDI
{
    USBTrace("CoreMIDI bridge disabled in HAL helper; requires user-domain/DriverKit bridge");
    return;
#if 0
    if (_spec.numMidiIn == 0 && _spec.numMidiOut == 0) {
        return;
    }
    OSStatus status = MIDIClientCreate(CFSTR("OpenA8DJ MIDI Client"), NULL, NULL, &_midiClient);
    if (status != noErr) {
        USBTrace("MIDIClientCreate failed status=%d", (int)status);
        return;
    }
    if (_spec.numMidiIn > 0) {
        status = MIDISourceCreate(_midiClient, CFSTR("Open Audio 8 DJ MIDI Out"), &_midiSource);
        USBTrace("MIDISourceCreate status=%d source=%u", (int)status, (unsigned)_midiSource);
    }
    if (_spec.numMidiOut > 0) {
        status = MIDIDestinationCreate(_midiClient,
                                       CFSTR("Open Audio 8 DJ MIDI In"),
                                       MIDIReadCallback,
                                       (__bridge void *)self,
                                       &_midiDestination);
        USBTrace("MIDIDestinationCreate status=%d destination=%u", (int)status, (unsigned)_midiDestination);
    }
#endif
}

- (BOOL)addIPCClient:(int)fd generation:(uint64_t *)generation
{
    return [self registerIPCClient:fd generation:generation requireRunning:NO];
}

- (BOOL)addAcceptedIPCClient:(int)fd generation:(uint64_t *)generation
{
    return [self registerIPCClient:fd generation:generation requireRunning:YES];
}

- (BOOL)registerIPCClient:(int)fd generation:(uint64_t *)generation requireRunning:(BOOL)requireRunning
{
    int noSignal = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, sizeof(noSignal));
    pthread_mutex_lock(&_ipcClientsMutex);
    size_t capacity = sizeof(_ipcClients) / sizeof(_ipcClients[0]);
    // close publishes _running=false under this same lock. This makes the
    // final accept-vs-close decision atomic with respect to client insertion.
    if ((requireRunning && !atomic_load(&_running)) || _ipcClientCount >= capacity) {
        pthread_mutex_unlock(&_ipcClientsMutex);
        close(fd);
        return NO;
    }
    for (size_t i = 0; i < capacity; i++) {
        if (_ipcClients[i] < 0) {
            _ipcClients[i] = fd;
            uint64_t assigned = _ipcNextGeneration++;
            if (assigned == 0) {
                assigned = _ipcNextGeneration++;
            }
            _ipcClientGenerations[i] = assigned;
            if (generation != NULL) {
                *generation = assigned;
            }
            _ipcClientCount++;
            pthread_mutex_unlock(&_ipcClientsMutex);
            return YES;
        }
    }
    pthread_mutex_unlock(&_ipcClientsMutex);
    close(fd);
    return NO;
}

#if OPENA8DJ_LIFECYCLE_AUDIT
- (void)setIPCAdmissionForAuditRunning:(BOOL)running
{
    pthread_mutex_lock(&_ipcClientsMutex);
    atomic_store(&_running, running);
    pthread_mutex_unlock(&_ipcClientsMutex);
}
#endif

- (void)removeIPCClient:(int)fd generation:(uint64_t)generation
{
    BOOL wasRegistered = NO;
    pthread_mutex_lock(&_ipcClientsMutex);
    size_t capacity = sizeof(_ipcClients) / sizeof(_ipcClients[0]);
    for (size_t i = 0; i < capacity; i++) {
        if (_ipcClients[i] == fd && _ipcClientGenerations[i] == generation) {
            _ipcClients[i] = -1;
            _ipcClientGenerations[i] = 0;
            if (_ipcClientCount > 0) {
                _ipcClientCount--;
            }
            wasRegistered = YES;
            break;
        }
    }
    pthread_mutex_unlock(&_ipcClientsMutex);
    // stopIPCServer shuts the descriptor down but leaves its unique owner to close it.
    // A late handler must not close a descriptor number that the process has reused.
    if (wasRegistered) {
        close(fd);
    }
}

- (void)broadcastIPCType:(uint8_t)type bytes:(const uint8_t *)bytes length:(NSUInteger)length
{
    if (length > UINT16_MAX) {
        length = UINT16_MAX;
    }
    int clients[sizeof(_ipcClients) / sizeof(_ipcClients[0])];
    size_t writerSlots[sizeof(_ipcClients) / sizeof(_ipcClients[0])];
    size_t clientCount = 0;
    pthread_mutex_lock(&_ipcClientsMutex);
    size_t capacity = sizeof(_ipcClients) / sizeof(_ipcClients[0]);
    for (size_t i = 0; i < capacity; i++) {
        int fd = _ipcClients[i];
        if (fd < 0) {
            continue;
        }
        int duplicate = dup(fd);
        if (duplicate >= 0) {
            clients[clientCount] = duplicate;
            writerSlots[clientCount] = i;
            clientCount++;
        }
    }
    pthread_mutex_unlock(&_ipcClientsMutex);

    for (size_t i = 0; i < clientCount; i++) {
        size_t slot = writerSlots[i];
        pthread_mutex_lock(&_ipcWriterMutex[slot]);
        if (!IPCSendNonblocking(clients[i], type, bytes, (uint16_t)length)) {
            // A slow peer is retired instead of delaying the EP1/MIDI reader.
            shutdown(clients[i], SHUT_RDWR);
        }
        pthread_mutex_unlock(&_ipcWriterMutex[slot]);
        close(clients[i]);
    }
}

- (BOOL)sendIPCType:(uint8_t)type bytes:(const void *)bytes length:(uint16_t)length clientFD:(int)fd
{
    int duplicate = -1;
    size_t slot = 0;
    pthread_mutex_lock(&_ipcClientsMutex);
    size_t capacity = sizeof(_ipcClients) / sizeof(_ipcClients[0]);
    for (size_t i = 0; i < capacity; i++) {
        if (_ipcClients[i] == fd) {
            duplicate = dup(fd);
            slot = i;
            break;
        }
    }
    pthread_mutex_unlock(&_ipcClientsMutex);
    if (duplicate < 0) {
        return NO;
    }

    pthread_mutex_lock(&_ipcWriterMutex[slot]);
    // A request handler must never wait for a slow reader. Control replies are
    // small and ordered by the per-client writer lock; if the peer cannot
    // accept the complete frame immediately, retire it and let the handler
    // return. This keeps the 50 ms socket timeout from becoming a per-syscall
    // delay multiplied across a partially written frame.
    BOOL sent = IPCSendBounded(duplicate, type, bytes, length);
    if (!sent) {
        shutdown(duplicate, SHUT_RDWR);
    }
    pthread_mutex_unlock(&_ipcWriterMutex[slot]);
    close(duplicate);
    return sent;
}

- (void)sendControlStateToClient:(int)fd
{
    OpenA8DJControlPayload state;
    [self loadControlPayload:&state];
    (void)[self sendIPCType:kIPCTypeControlState bytes:&state length:(uint16_t)sizeof(state) clientFD:fd];
}

- (void)addStreamStatAtOffset:(size_t)offset value:(uint64_t)value
{
    pthread_mutex_lock(&_streamStatsMutex);
    uint64_t *counter = (uint64_t *)((uint8_t *)&_streamStats + offset);
    *counter += value;
    pthread_mutex_unlock(&_streamStatsMutex);
}

- (void)recordPlaybackQueueFailureStatus:(IOReturn)status
                              outputStats:(const OpenA8DJOutputFillStats *)outputStats
{
    pthread_mutex_lock(&_streamStatsMutex);
    _streamStats.playbackQueueFailures++;
    _streamStats.playbackQueueFailureLastStatus = (uint64_t)(uint32_t)status;
    if (status == kIOReturnSuccess) {
        _streamStats.playbackQueueFailureNoError++;
    } else if (status == kIOReturnIsoTooOld) {
        _streamStats.playbackQueueFailureTooOld++;
    } else if (status == kIOReturnIsoTooNew) {
        _streamStats.playbackQueueFailureTooNew++;
    } else {
        _streamStats.playbackQueueFailureOther++;
    }
    if (atomic_load(&_playbackUseExplicitScheduling)) {
        _streamStats.playbackQueueFailureExplicit++;
    }
    if (outputStats != NULL) {
        _streamStats.playbackQueueFailureConsumedFrames += outputStats->framesRead;
        _streamStats.playbackQueueFailureStartupSilenceFrames += outputStats->startupSilenceFrames;
    }
    pthread_mutex_unlock(&_streamStatsMutex);
}

- (void)addHotPathTimingMinOffset:(size_t)minOffset
                         maxOffset:(size_t)maxOffset
                         sumOffset:(size_t)sumOffset
                     samplesOffset:(size_t)samplesOffset
                             delta:(uint64_t)delta
{
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    if (delta == 0) {
        return;
    }
    pthread_mutex_lock(&_streamStatsMutex);
    StreamStatsAddTimingLocked(&_streamStats,
                               minOffset,
                               maxOffset,
                               sumOffset,
                               samplesOffset,
                               delta);
    pthread_mutex_unlock(&_streamStatsMutex);
#else
    (void)minOffset;
    (void)maxOffset;
    (void)sumOffset;
    (void)samplesOffset;
    (void)delta;
#endif
}

- (void)addTimingMinOffset:(size_t)minOffset
                 maxOffset:(size_t)maxOffset
                 sumOffset:(size_t)sumOffset
             samplesOffset:(size_t)samplesOffset
                     delta:(uint64_t)delta
{
    pthread_mutex_lock(&_streamStatsMutex);
    uint64_t *minValue = (uint64_t *)((uint8_t *)&_streamStats + minOffset);
    uint64_t *maxValue = (uint64_t *)((uint8_t *)&_streamStats + maxOffset);
    uint64_t *sumValue = (uint64_t *)((uint8_t *)&_streamStats + sumOffset);
    uint64_t *samplesValue = (uint64_t *)((uint8_t *)&_streamStats + samplesOffset);
    if (*samplesValue == 0 || delta < *minValue) {
        *minValue = delta;
    }
    if (delta > *maxValue) {
        *maxValue = delta;
    }
    *sumValue += delta;
    *samplesValue += 1;
    pthread_mutex_unlock(&_streamStatsMutex);
}

- (void)addTimingMinOffset:(size_t)minOffset
                 maxOffset:(size_t)maxOffset
                 sumOffset:(size_t)sumOffset
             samplesOffset:(size_t)samplesOffset
             outlierOffset:(size_t)outlierOffset
                     delta:(uint64_t)delta
                  threshold:(uint64_t)threshold
{
    pthread_mutex_lock(&_streamStatsMutex);
    uint64_t *minValue = (uint64_t *)((uint8_t *)&_streamStats + minOffset);
    uint64_t *maxValue = (uint64_t *)((uint8_t *)&_streamStats + maxOffset);
    uint64_t *sumValue = (uint64_t *)((uint8_t *)&_streamStats + sumOffset);
    uint64_t *samplesValue = (uint64_t *)((uint8_t *)&_streamStats + samplesOffset);
    uint64_t *outliersValue = (uint64_t *)((uint8_t *)&_streamStats + outlierOffset);
    if (*samplesValue == 0 || delta < *minValue) {
        *minValue = delta;
    }
    if (delta > *maxValue) {
        *maxValue = delta;
    }
    *sumValue += delta;
    *samplesValue += 1;
    if (threshold > 0 && delta > threshold) {
        *outliersValue += 1;
    }
    pthread_mutex_unlock(&_streamStatsMutex);
}

- (void)addOutputFillStats:(const OpenA8DJOutputFillStats *)stats
{
    if (stats == NULL ||
        (stats->framesRead == 0 &&
         stats->underruns == 0 &&
         stats->activeUnderruns == 0 &&
         stats->startupSilenceFrames == 0 &&
         stats->elasticDrops == 0 &&
         stats->elasticReplays == 0 &&
         stats->nearClipSamples == 0 &&
         stats->clippedSamples == 0 &&
         stats->peak <= 0.0)) {
        return;
    }
    pthread_mutex_lock(&_streamStatsMutex);
    _streamStats.outputFramesRead += stats->framesRead;
    _streamStats.outputUnderruns += stats->underruns;
    _streamStats.outputActiveUnderruns += stats->activeUnderruns;
    _streamStats.outputStartupSilenceFrames += stats->startupSilenceFrames;
    _streamStats.outputElasticDrops += stats->elasticDrops;
    _streamStats.outputElasticReplays += stats->elasticReplays;
    if (stats->peak > _streamStats.outputPeak) {
        _streamStats.outputPeak = stats->peak;
    }
    _streamStats.outputNearClipSamples += stats->nearClipSamples;
    _streamStats.outputClippedSamples += stats->clippedSamples;
    pthread_mutex_unlock(&_streamStatsMutex);
}

- (void)accumulateOutputFillStats:(const OpenA8DJOutputFillStats *)stats force:(BOOL)force
{
    if (stats != NULL &&
        (stats->framesRead != 0 ||
         stats->underruns != 0 ||
         stats->activeUnderruns != 0 ||
         stats->startupSilenceFrames != 0 ||
         stats->elasticDrops != 0 ||
         stats->elasticReplays != 0 ||
         stats->nearClipSamples != 0 ||
         stats->clippedSamples != 0 ||
         stats->peak > 0.0)) {
        _pendingOutputFillStats.framesRead += stats->framesRead;
        _pendingOutputFillStats.underruns += stats->underruns;
        _pendingOutputFillStats.activeUnderruns += stats->activeUnderruns;
        _pendingOutputFillStats.startupSilenceFrames += stats->startupSilenceFrames;
        _pendingOutputFillStats.elasticDrops += stats->elasticDrops;
        _pendingOutputFillStats.elasticReplays += stats->elasticReplays;
        _pendingOutputFillStats.nearClipSamples += stats->nearClipSamples;
        _pendingOutputFillStats.clippedSamples += stats->clippedSamples;
        if (stats->peak > _pendingOutputFillStats.peak) {
            _pendingOutputFillStats.peak = stats->peak;
        }
        _pendingOutputFillTransferCount++;
    }

    if (!force && _pendingOutputFillTransferCount < kOutputStatsFlushTransferInterval) {
        return;
    }
    if (_pendingOutputFillTransferCount == 0) {
        return;
    }

    OpenA8DJOutputFillStats flushStats = _pendingOutputFillStats;
    memset(&_pendingOutputFillStats, 0, sizeof(_pendingOutputFillStats));
    _pendingOutputFillTransferCount = 0;
    [self addOutputFillStats:&flushStats];
}

- (void)resetTransferLedger
{
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    memset(_transferLedger, 0, sizeof(_transferLedger));
    atomic_store_explicit(&_transferLedgerSequence, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerCaptureQueueEntries, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerCaptureCompleteEntries, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerPlaybackQueueEntries, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerPlaybackCompleteEntries, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerPlaybackImplicitFirstFrameNumbers, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerPlaybackFirstFrameMin, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerPlaybackFirstFrameSamples, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerPlaybackFirstFrameMax, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerOutputReadFrames, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerOutputStartupSilenceFrames, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerOutputActiveUnderrunFrames, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerOutputElasticDropFrames, 0, memory_order_relaxed);
    atomic_store_explicit(&_transferLedgerOutputElasticReplayFrames, 0, memory_order_relaxed);
#endif
}

- (uint64_t)recordTransferLedgerEvent:(OpenA8DJTransferLedgerEvent)event
                              transfer:(OpenA8DJIsoTransfer *)transfer
                      firstFrameNumber:(uint64_t)firstFrameNumber
                               inFlight:(uint32_t)inFlight
                            statusValue:(uint32_t)statusValue
                         transferBytes:(uint64_t)transferBytes
                        completedBytes:(uint64_t)completedBytes
                    failedTransactions:(uint64_t)failedTransactions
                     shortTransactions:(uint64_t)shortTransactions
                            outputStats:(const OpenA8DJOutputFillStats *)outputStats
{
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    uint64_t sequence = atomic_fetch_add_explicit(&_transferLedgerSequence, 1, memory_order_relaxed) + 1;
    size_t index = (size_t)((sequence - 1) % kTransferLedgerCapacity);
    OpenA8DJTransferLedgerEntry entry;
    memset(&entry, 0, sizeof(entry));
    entry.sequence = sequence;
    entry.hostTime = mach_absolute_time();
    entry.firstFrameNumber = firstFrameNumber;
    entry.transferBytes = transferBytes;
    entry.completedBytes = completedBytes;
    entry.failedTransactions = failedTransactions;
    entry.shortTransactions = shortTransactions;
    entry.event = (uint32_t)event;
    entry.transactionCount = transfer != nil ? (uint32_t)transfer.transactionCount : 0;
    entry.inFlight = inFlight;
    entry.status = statusValue;
    entry.pooled = (transfer != nil && transfer.pooled) ? 1 : 0;
    if (outputStats != NULL) {
        uint64_t startFrame = _outputFramesServed >= outputStats->framesRead ?
            _outputFramesServed - outputStats->framesRead : 0;
        entry.outputReadStartFrame = startFrame;
        entry.outputReadEndFrame = outputStats->framesRead > 0 ?
            startFrame + outputStats->framesRead - 1 : startFrame;
        entry.outputFramesRead = outputStats->framesRead;
        entry.outputStartupSilenceFrames = outputStats->startupSilenceFrames;
        entry.outputActiveUnderrunFrames = outputStats->activeUnderruns;
        entry.outputElasticDropFrames = outputStats->elasticDrops;
        entry.outputElasticReplayFrames = outputStats->elasticReplays;
        atomic_fetch_add_explicit(&_transferLedgerOutputReadFrames,
                                  outputStats->framesRead,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_transferLedgerOutputStartupSilenceFrames,
                                  outputStats->startupSilenceFrames,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_transferLedgerOutputActiveUnderrunFrames,
                                  outputStats->activeUnderruns,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_transferLedgerOutputElasticDropFrames,
                                  outputStats->elasticDrops,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_transferLedgerOutputElasticReplayFrames,
                                  outputStats->elasticReplays,
                                  memory_order_relaxed);
    }

    switch (event) {
        case kTransferLedgerCaptureQueue:
            atomic_fetch_add_explicit(&_transferLedgerCaptureQueueEntries, 1, memory_order_relaxed);
            break;
        case kTransferLedgerCaptureComplete:
            atomic_fetch_add_explicit(&_transferLedgerCaptureCompleteEntries, 1, memory_order_relaxed);
            break;
        case kTransferLedgerPlaybackQueue:
            atomic_fetch_add_explicit(&_transferLedgerPlaybackQueueEntries, 1, memory_order_relaxed);
            if (firstFrameNumber == 0) {
                atomic_fetch_add_explicit(&_transferLedgerPlaybackImplicitFirstFrameNumbers,
                                          1,
                                          memory_order_relaxed);
            } else {
                AtomicMinObservedValue(&_transferLedgerPlaybackFirstFrameMin,
                                       &_transferLedgerPlaybackFirstFrameSamples,
                                       firstFrameNumber);
                AtomicMaxValue(&_transferLedgerPlaybackFirstFrameMax, firstFrameNumber);
            }
            break;
        case kTransferLedgerPlaybackComplete:
            atomic_fetch_add_explicit(&_transferLedgerPlaybackCompleteEntries, 1, memory_order_relaxed);
            break;
    }

    _transferLedger[index] = entry;
    if (transfer != nil) {
        transfer.ledgerSequence = sequence;
        transfer.ledgerFirstFrameNumber = firstFrameNumber;
    }
    return sequence;
#else
    (void)event;
    (void)transfer;
    (void)firstFrameNumber;
    (void)inFlight;
    (void)statusValue;
    (void)transferBytes;
    (void)completedBytes;
    (void)failedTransactions;
    (void)shortTransactions;
    (void)outputStats;
    return 0;
#endif
}

- (OpenA8DJTransferLedgerSnapshot)transferLedgerSnapshot
{
    OpenA8DJTransferLedgerSnapshot snapshot;
    memset(&snapshot, 0, sizeof(snapshot));
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    snapshot.sequence = atomic_load_explicit(&_transferLedgerSequence, memory_order_relaxed);
    snapshot.overwritten = snapshot.sequence > kTransferLedgerCapacity ?
        snapshot.sequence - kTransferLedgerCapacity : 0;
    snapshot.captureQueueEntries =
        atomic_load_explicit(&_transferLedgerCaptureQueueEntries, memory_order_relaxed);
    snapshot.captureCompleteEntries =
        atomic_load_explicit(&_transferLedgerCaptureCompleteEntries, memory_order_relaxed);
    snapshot.playbackQueueEntries =
        atomic_load_explicit(&_transferLedgerPlaybackQueueEntries, memory_order_relaxed);
    snapshot.playbackCompleteEntries =
        atomic_load_explicit(&_transferLedgerPlaybackCompleteEntries, memory_order_relaxed);
    snapshot.playbackImplicitFirstFrameNumbers =
        atomic_load_explicit(&_transferLedgerPlaybackImplicitFirstFrameNumbers, memory_order_relaxed);
    snapshot.playbackFirstFrameMin =
        atomic_load_explicit(&_transferLedgerPlaybackFirstFrameMin, memory_order_relaxed);
    snapshot.playbackFirstFrameMax =
        atomic_load_explicit(&_transferLedgerPlaybackFirstFrameMax, memory_order_relaxed);
    snapshot.outputReadFrames =
        atomic_load_explicit(&_transferLedgerOutputReadFrames, memory_order_relaxed);
    snapshot.outputStartupSilenceFrames =
        atomic_load_explicit(&_transferLedgerOutputStartupSilenceFrames, memory_order_relaxed);
    snapshot.outputActiveUnderrunFrames =
        atomic_load_explicit(&_transferLedgerOutputActiveUnderrunFrames, memory_order_relaxed);
    snapshot.outputElasticDropFrames =
        atomic_load_explicit(&_transferLedgerOutputElasticDropFrames, memory_order_relaxed);
    snapshot.outputElasticReplayFrames =
        atomic_load_explicit(&_transferLedgerOutputElasticReplayFrames, memory_order_relaxed);
#endif
    return snapshot;
}

- (uint16_t)copyTransferLedgerDump:(OpenA8DJTransferLedgerRequest)request
                             bytes:(uint8_t *)bytes
                          capacity:(size_t)capacity
{
    if (bytes == NULL || capacity < sizeof(OpenA8DJTransferLedgerDumpHeader)) {
        return 0;
    }

    OpenA8DJTransferLedgerDumpHeader header;
    memset(&header, 0, sizeof(header));
    header.capacity = kTransferLedgerCapacity;
    header.entrySize = (uint32_t)sizeof(OpenA8DJTransferLedgerEntry);

#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    uint64_t latest = atomic_load_explicit(&_transferLedgerSequence, memory_order_acquire);
    uint64_t earliest = latest > kTransferLedgerCapacity ? latest - kTransferLedgerCapacity + 1 : 1;
    uint64_t available = latest > 0 && latest >= earliest ? latest - earliest + 1 : 0;
    uint32_t maxEntries = request.maxEntries;
    if (maxEntries == 0 || maxEntries > kTransferLedgerIPCMaxEntries) {
        maxEntries = kTransferLedgerIPCMaxEntries;
    }
    size_t maxByCapacity = (capacity - sizeof(header)) / sizeof(OpenA8DJTransferLedgerEntry);
    if (maxEntries > maxByCapacity) {
        maxEntries = (uint32_t)maxByCapacity;
    }
    uint64_t requestedStart = request.startSequence != 0 ? request.startSequence : 0;
    if (available == 0) {
        requestedStart = latest + 1;
    } else if (requestedStart == 0) {
        requestedStart = latest - ((available < maxEntries ? available : maxEntries) - 1);
    } else if (requestedStart < earliest) {
        requestedStart = earliest;
    } else if (requestedStart > latest) {
        requestedStart = latest + 1;
    }

    uint64_t requestedAvailable = latest >= requestedStart ? latest - requestedStart + 1 : 0;
    uint32_t count = requestedAvailable < maxEntries ? (uint32_t)requestedAvailable : maxEntries;
    uint64_t start = requestedStart;

    uint32_t copied = 0;
    uint64_t firstCopiedSequence = start;
    for (uint32_t index = 0; index < count; index++) {
        uint64_t sequence = start + index;
        size_t ledgerIndex = (size_t)((sequence - 1) % kTransferLedgerCapacity);
        OpenA8DJTransferLedgerEntry entry = _transferLedger[ledgerIndex];
        if (entry.sequence != sequence) {
            continue;
        }
        if (copied == 0) {
            firstCopiedSequence = sequence;
        }
        memcpy(bytes + sizeof(header) + ((size_t)copied * sizeof(entry)),
               &entry,
               sizeof(entry));
        copied++;
    }

    header.latestSequence = latest;
    header.overwritten = latest > kTransferLedgerCapacity ?
        latest - kTransferLedgerCapacity : 0;
    header.startSequence = copied > 0 ? firstCopiedSequence : start;
    header.count = copied;
#endif

    memcpy(bytes, &header, sizeof(header));
    return (uint16_t)(sizeof(header) + ((size_t)header.count * sizeof(OpenA8DJTransferLedgerEntry)));
}

- (OpenA8DJIsoTransfer *)checkoutTransferFromPool:(NSMutableArray<OpenA8DJIsoTransfer *> *)pool
                                         requests:(const uint32_t *)requests
                                            count:(NSUInteger)count
                                        nextIndex:(NSUInteger *)nextIndex
                                   fallbackOffset:(size_t)fallbackOffset
{
#if !OPENA8DJ_ENABLE_TRANSFER_POOL
    (void)pool;
    (void)nextIndex;
    [self addStreamStatAtOffset:fallbackOffset value:1];
    return CreateIsoTransfer(requests, count);
#else
    OpenA8DJIsoTransfer *selected = nil;
    pthread_mutex_lock(&_transferPoolMutex);
    NSUInteger poolCount = pool.count;
    BOOL legacyPlaybackPool = NO;
#if OPENA8DJ_ENABLE_LEGACY_OUT_SLOTS
    legacyPlaybackPool = (pool == _playbackTransferPool);
#endif
#if OPENA8DJ_TRANSFER_POOL_CURSOR
    NSUInteger startIndex = (nextIndex != NULL && poolCount > 0) ? (*nextIndex % poolCount) : 0;
#else
    NSUInteger startIndex = 0;
    if (legacyPlaybackPool && nextIndex != NULL && poolCount > 0) {
        startIndex = *nextIndex % poolCount;
    }
#endif
    for (NSUInteger attempt = 0; attempt < poolCount; attempt++) {
        NSUInteger index = (startIndex + attempt) % poolCount;
        OpenA8DJIsoTransfer *transfer = pool[index];
        if (transfer.inUse) {
            continue;
        }
        if (!ConfigureIsoTransfer(transfer, requests, count)) {
            continue;
        }
        transfer.inUse = YES;
        if (legacyPlaybackPool) {
            transfer.slotGeneration++;
        }
#if OPENA8DJ_TRANSFER_POOL_CURSOR
        if (nextIndex != NULL && poolCount > 0) {
            *nextIndex = (index + 1) % poolCount;
        }
#else
        if (legacyPlaybackPool && nextIndex != NULL && poolCount > 0) {
            *nextIndex = (index + 1) % poolCount;
        }
#endif
        selected = transfer;
        break;
    }
    pthread_mutex_unlock(&_transferPoolMutex);

    if (selected != nil) {
        return selected;
    }
    [self addStreamStatAtOffset:fallbackOffset value:1];
#if OPENA8DJ_ENABLE_LEGACY_OUT_SLOTS
    if (legacyPlaybackPool) {
        return nil;
    }
#endif
#if OPENA8DJ_STRICT_TRANSFER_POOL
    if (nextIndex != NULL) {
        return nil;
    }
#endif
    return CreateIsoTransfer(requests, count);
#endif
}

- (void)releasePooledTransfer:(OpenA8DJIsoTransfer *)transfer
{
    if (transfer == nil || !transfer.pooled) {
        return;
    }
    pthread_mutex_lock(&_transferPoolMutex);
    transfer.inUse = NO;
    pthread_mutex_unlock(&_transferPoolMutex);
}

- (void)resetStreamStats
{
    pthread_mutex_lock(&_streamStatsMutex);
    memset(&_streamStats, 0, sizeof(_streamStats));
    pthread_mutex_unlock(&_streamStatsMutex);
    atomic_store(&_outputFramesWrittenAtomic, 0);
    atomic_store(&_captureSubmitAttemptsAtomic, 0);
    atomic_store(&_playbackSubmitAttemptsAtomic, 0);
    atomic_store(&_captureTransfersSubmittedAtomic, 0);
    atomic_store(&_playbackTransfersSubmittedAtomic, 0);
    atomic_store(&_playbackTransfersCompletedAtomic, 0);
    atomic_store(&_captureTransfersCompletedAtomic, 0);
    atomic_store(&_captureNominalSizeTransactions, 0);
    atomic_store(&_captureAlternateSizeTransactions, 0);
    atomic_store(&_captureRejectedSizeTransactions, 0);
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    atomic_store(&_preparedPlaybackSequenceAtomic, 0);
#endif
#if OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
    AtomicStreamStatsReset(&_atomicStreamStats);
#endif
    atomic_store(&_captureHotStreamStatsCounter, 0);
    atomic_store(&_playbackHotStreamStatsCounter, 0);
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    CadenceReset(&_cadenceDiagnostics);
#endif
}

- (OpenA8DJStreamStatsPayload)streamStatsSnapshot
{
    OpenA8DJStreamStatsPayload stats;
    pthread_mutex_lock(&_streamStatsMutex);
    stats = _streamStats;
    pthread_mutex_unlock(&_streamStatsMutex);
#if OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
    AtomicStreamStatsApplySnapshot(&stats, &_atomicStreamStats);
#endif

#if !OPENA8DJ_INPUT_SPSC_RING
    pthread_mutex_lock(&_inputRing.mutex);
    CaptureRingStats capture = _inputRing.captureStats;
    bool captureTimingAvailable = _inputRing.captureTimestamps != NULL;
    pthread_mutex_unlock(&_inputRing.mutex);
    stats.captureRingWriteCalls = capture.writeCalls;
    stats.captureRingDroppedFrames = capture.droppedFrames;
    stats.captureRingShortReadFrames = capture.shortReadFrames;
    stats.captureRingDepthAtRead = capture.depthAtRead;
    stats.captureRingPeakDepthAtRead = capture.peakDepthAtRead;
    stats.captureRingTimedReads = capture.timedReads;
    stats.captureRingAgeTicks = capture.ageTicks;
    stats.captureRingPeakAgeTicks = capture.peakAgeTicks;
    stats.captureRingTicksPerSecond = captureTimingAvailable ? MachTicksPerSecond() : 0;
#endif
    stats.outputFramesWritten = atomic_load(&_outputFramesWrittenAtomic);
    stats.captureSubmitAttempts = atomic_load(&_captureSubmitAttemptsAtomic);
    stats.playbackSubmitAttempts = atomic_load(&_playbackSubmitAttemptsAtomic);
    stats.captureTransfersSubmitted = atomic_load(&_captureTransfersSubmittedAtomic);
    stats.playbackTransfersSubmitted = atomic_load(&_playbackTransfersSubmittedAtomic);
    stats.playbackTransfersCompletedRaw = atomic_load(&_playbackTransfersCompletedAtomic);
    stats.captureNominalSizeTransactions = atomic_load_explicit(&_captureNominalSizeTransactions, memory_order_relaxed);
    stats.captureAlternateSizeTransactions = atomic_load_explicit(&_captureAlternateSizeTransactions, memory_order_relaxed);
    stats.captureRejectedSizeTransactions = atomic_load_explicit(&_captureRejectedSizeTransactions, memory_order_relaxed);
    stats.captureTransfersCompletedRaw = atomic_load(&_captureTransfersCompletedAtomic);
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (_preparedRuntimeBridge != NULL) {
        OpenA8DJPreparedRuntimeCounters preparedCounters =
            OpenA8DJPreparedRuntimeBridgeSnapshotCounters(_preparedRuntimeBridge);
        stats.preparedRuntimeSubmitCalls = preparedCounters.submitCalls;
        stats.preparedRuntimeCaptureSubmitCalls = preparedCounters.captureSubmitCalls;
        stats.preparedRuntimePlaybackSubmitCalls = preparedCounters.playbackSubmitCalls;
        stats.preparedRuntimeCompletionCalls = preparedCounters.completionCalls;
        stats.preparedRuntimeCaptureCompletionCalls = preparedCounters.captureCompletionCalls;
        stats.preparedRuntimePlaybackCompletionCalls = preparedCounters.playbackCompletionCalls;
        stats.preparedRuntimeCancelCalls = preparedCounters.cancelCalls;
        stats.preparedRuntimeSubmitFailures = preparedCounters.submitFailures;
        stats.preparedRuntimeLiveLimitFailures = preparedCounters.liveLimitFailures;
        stats.preparedRuntimeDescriptorMismatches = preparedCounters.descriptorMismatches;
        stats.preparedRuntimeFallbackAllocations = preparedCounters.fallbackAllocations;
        stats.preparedRuntimeInvalidCompletions = preparedCounters.invalidCompletions;
        stats.preparedRuntimeStaleCompletions = preparedCounters.staleCompletions;
        stats.preparedRuntimeLateCompletionsAfterCancel =
            preparedCounters.lateCompletionsAfterCancel;
        stats.preparedRuntimeLiveRequests = preparedCounters.liveRequests;
        stats.preparedRuntimeMaxLiveRequests = preparedCounters.maxLiveRequests;
        stats.preparedRuntimeSubmittedFrames = preparedCounters.submittedFrames;
        stats.preparedRuntimeCompletedFrames = preparedCounters.completedFrames;
        stats.preparedRuntimeCancelledFrames = preparedCounters.cancelledFrames;
        stats.preparedRuntimeSubmittedBytes = preparedCounters.submittedBytes;
        stats.preparedRuntimeCompletedBytes = preparedCounters.completedBytes;
        stats.preparedRuntimeCancelledBytes = preparedCounters.cancelledBytes;
    }
#endif
    stats.streaming = atomic_load(&_streaming) ? 1 : 0;
#if OPENA8DJ_ENABLE_OUTPUT_FIFO
    stats.outputRingFrames = _outputFifo.availableFrames;
#else
    stats.outputRingFrames = OutputTimelineAvailable(&_outputTimeline);
#endif
    stats.outputTargetLatencyFrames = kOutputTargetLatencyFrames;
    stats.outputByteInFrame = atomic_load_explicit(&_publishedOutputByteInFrame, memory_order_relaxed);
    stats.playbackLeadFrames = kPlaybackScheduleLeadFrames;
    stats.logicalIsoFramesPerTransfer = kIsoFramesPerTransfer;
    stats.captureIsoFramesPerTransfer = kCaptureIsoFramesPerTransfer;
    stats.playbackBaseIsoFramesPerTransfer = kPlaybackBaseIsoFramesPerTransfer;
    stats.playbackIsoFramesPerTransfer = kPlaybackIsoFramesPerTransfer;
    stats.playbackCoalesceTransfers = kPlaybackCoalesceTransfers;
    stats.captureQueueDepth = kCaptureQueueDepth;
    stats.playbackQueueTarget = kPlaybackQueueTarget;
    stats.playbackTransfersInFlight = atomic_load(&_playbackTransfersInFlight);
    stats.sampleRate = _sampleRate;
    stats.playbackExplicitScheduling = atomic_load(&_playbackUseExplicitScheduling) ? 1 : 0;
    stats.cadenceExpectedTransferTicks = ExpectedCaptureIsoTransferTicks();

    pthread_mutex_lock(&_clockAnchorMutex);
    stats.clockAnchorValid = _clockAnchor.valid ? 1 : 0;
    stats.clockSampleTime = _clockAnchor.sampleTime;
    stats.clockHostTime = _clockAnchor.hostTime;
    stats.clockUSBTime = _clockAnchor.usbTime;
    stats.clockUSBFrameNumber = _clockAnchor.usbFrameNumber;
    stats.clockUSBFrameHostTime = _clockAnchor.usbFrameHostTime;
    stats.clockHostTicksPerUSBFrame = _clockAnchor.hostTicksPerUSBFrame;
    stats.clockUSBFrameSamples = _clockAnchor.usbFrameSamples;
    stats.clockUSBFrameResyncs = _clockAnchor.usbFrameResyncs;
    stats.clockSeed = _clockAnchor.seed;
    stats.clockFramesObserved = _clockAnchor.framesObserved;
    stats.clockAcceptedAnchors = _clockAnchor.acceptedAnchors;
    stats.clockRejectedAnchors = _clockAnchor.rejectedAnchors;
    stats.clockAnchorResets = _clockAnchorResets;
    pthread_mutex_unlock(&_clockAnchorMutex);

    stats.playbackNextFrameNumber = atomic_load_explicit(&_nextPlaybackFrameNumber, memory_order_relaxed);

    OpenA8DJTransferLedgerSnapshot ledgerSnapshot = [self transferLedgerSnapshot];
    stats.transferLedgerCapacity = kTransferLedgerCapacity;
    stats.transferLedgerEntriesWritten = ledgerSnapshot.sequence;
    stats.transferLedgerEntriesOverwritten = ledgerSnapshot.overwritten;
    stats.transferLedgerCaptureQueueEntries = ledgerSnapshot.captureQueueEntries;
    stats.transferLedgerCaptureCompleteEntries = ledgerSnapshot.captureCompleteEntries;
    stats.transferLedgerPlaybackQueueEntries = ledgerSnapshot.playbackQueueEntries;
    stats.transferLedgerPlaybackCompleteEntries = ledgerSnapshot.playbackCompleteEntries;
    stats.transferLedgerPlaybackImplicitFirstFrameNumbers =
        ledgerSnapshot.playbackImplicitFirstFrameNumbers;
    stats.transferLedgerPlaybackFirstFrameMin = ledgerSnapshot.playbackFirstFrameMin;
    stats.transferLedgerPlaybackFirstFrameMax = ledgerSnapshot.playbackFirstFrameMax;
    stats.transferLedgerOutputReadFrames = ledgerSnapshot.outputReadFrames;
    stats.transferLedgerOutputStartupSilenceFrames = ledgerSnapshot.outputStartupSilenceFrames;
    stats.transferLedgerOutputActiveUnderrunFrames = ledgerSnapshot.outputActiveUnderrunFrames;
    stats.transferLedgerOutputElasticDropFrames = ledgerSnapshot.outputElasticDropFrames;
    stats.transferLedgerOutputElasticReplayFrames = ledgerSnapshot.outputElasticReplayFrames;

#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    OpenA8DJCadenceRangeSnapshot cadenceSnapshot =
        CadenceSnapshotRange(&_cadenceDiagnostics.captureUSBTimestampDelta);
    stats.captureUSBTimestampDeltaMin = cadenceSnapshot.min;
    stats.captureUSBTimestampDeltaMax = cadenceSnapshot.max;
    stats.captureUSBTimestampDeltaSum = cadenceSnapshot.sum;
    stats.captureUSBTimestampDeltaSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.captureRequestCount);
    stats.captureRequestCountMin = cadenceSnapshot.min;
    stats.captureRequestCountMax = cadenceSnapshot.max;
    stats.captureRequestCountSum = cadenceSnapshot.sum;
    stats.captureRequestCountSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.captureCompleteCount);
    stats.captureCompleteCountMin = cadenceSnapshot.min;
    stats.captureCompleteCountMax = cadenceSnapshot.max;
    stats.captureCompleteCountSum = cadenceSnapshot.sum;
    stats.captureCompleteCountSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.captureOffset);
    stats.captureOffsetMin = cadenceSnapshot.min;
    stats.captureOffsetMax = cadenceSnapshot.max;
    stats.captureOffsetSum = cadenceSnapshot.sum;
    stats.captureOffsetSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.playbackQueueBytes);
    stats.playbackQueueBytesMin = cadenceSnapshot.min;
    stats.playbackQueueBytesMax = cadenceSnapshot.max;
    stats.playbackQueueBytesSum = cadenceSnapshot.sum;
    stats.playbackQueueBytesSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.playbackQueueTransactions);
    stats.playbackQueueTransactionsMin = cadenceSnapshot.min;
    stats.playbackQueueTransactionsMax = cadenceSnapshot.max;
    stats.playbackQueueTransactionsSum = cadenceSnapshot.sum;
    stats.playbackQueueTransactionsSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.playbackQueueRequestCount);
    stats.playbackQueueRequestCountMin = cadenceSnapshot.min;
    stats.playbackQueueRequestCountMax = cadenceSnapshot.max;
    stats.playbackQueueRequestCountSum = cadenceSnapshot.sum;
    stats.playbackQueueRequestCountSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.playbackInFlightAtQueue);
    stats.playbackInFlightAtQueueMin = cadenceSnapshot.min;
    stats.playbackInFlightAtQueueMax = cadenceSnapshot.max;
    stats.playbackInFlightAtQueueSum = cadenceSnapshot.sum;
    stats.playbackInFlightAtQueueSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.playbackInFlightAtCompletion);
    stats.playbackInFlightAtCompletionMin = cadenceSnapshot.min;
    stats.playbackInFlightAtCompletionMax = cadenceSnapshot.max;
    stats.playbackInFlightAtCompletionSum = cadenceSnapshot.sum;
    stats.playbackInFlightAtCompletionSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.playbackCompleteCount);
    stats.playbackCompleteCountMin = cadenceSnapshot.min;
    stats.playbackCompleteCountMax = cadenceSnapshot.max;
    stats.playbackCompleteCountSum = cadenceSnapshot.sum;
    stats.playbackCompleteCountSamples = cadenceSnapshot.samples;
    cadenceSnapshot = CadenceSnapshotRange(&_cadenceDiagnostics.playbackRequestCount);
    stats.playbackRequestCountMin = cadenceSnapshot.min;
    stats.playbackRequestCountMax = cadenceSnapshot.max;
    stats.playbackRequestCountSum = cadenceSnapshot.sum;
    stats.playbackRequestCountSamples = cadenceSnapshot.samples;
    stats.captureCompletionDeltaOutliers = atomic_load(&_cadenceDiagnostics.captureCompletionDeltaOutliers);
    stats.captureCompletionDeltaOutlierMax = atomic_load(&_cadenceDiagnostics.captureCompletionDeltaOutlierMax);
    stats.captureCompletionDeltaOutlierSum = atomic_load(&_cadenceDiagnostics.captureCompletionDeltaOutlierSum);
    stats.playbackCompletionDeltaOutliers = atomic_load(&_cadenceDiagnostics.playbackCompletionDeltaOutliers);
    stats.playbackCompletionDeltaOutlierMax = atomic_load(&_cadenceDiagnostics.playbackCompletionDeltaOutlierMax);
    stats.playbackCompletionDeltaOutlierSum = atomic_load(&_cadenceDiagnostics.playbackCompletionDeltaOutlierSum);
    stats.captureToPlaybackQueueDeltaOutliers = atomic_load(&_cadenceDiagnostics.captureToPlaybackQueueDeltaOutliers);
    stats.captureToPlaybackQueueDeltaOutlierMax = atomic_load(&_cadenceDiagnostics.captureToPlaybackQueueDeltaOutlierMax);
    stats.captureToPlaybackQueueDeltaOutlierSum = atomic_load(&_cadenceDiagnostics.captureToPlaybackQueueDeltaOutlierSum);
    stats.captureUSBTimestampOutOfOrder = atomic_load(&_cadenceDiagnostics.captureUSBTimestampOutOfOrder);
    stats.captureUSBTimestampRepeated = atomic_load(&_cadenceDiagnostics.captureUSBTimestampRepeated);
    stats.captureUSBTimestampZero = atomic_load(&_cadenceDiagnostics.captureUSBTimestampZero);
    stats.captureLayoutSignatureSum = atomic_load(&_cadenceDiagnostics.captureLayoutSignatureSum);
    stats.playbackQueueAttempts = atomic_load(&_cadenceDiagnostics.playbackQueueAttempts);
    stats.playbackQueueLayoutSignatureSum = atomic_load(&_cadenceDiagnostics.playbackQueueLayoutSignatureSum);
    stats.playbackZeroCompleteTransactions = atomic_load(&_cadenceDiagnostics.playbackZeroCompleteTransactions);
    stats.playbackLayoutSignatureSum = atomic_load(&_cadenceDiagnostics.playbackLayoutSignatureSum);
#endif

    return stats;
}

- (BOOL)getDiagnostics:(OpenA8DJUSBDiagnostics *)outDiagnostics
{
    if (outDiagnostics == NULL) {
        return NO;
    }

    OpenA8DJUSBDiagnostics diagnostics;
    memset(&diagnostics, 0, sizeof(diagnostics));
    diagnostics.size = (uint32_t)sizeof(diagnostics);
    diagnostics.running = atomic_load(&_running) ? 1 : 0;
    diagnostics.streaming = atomic_load(&_streaming) ? 1 : 0;
    diagnostics.sampleRate = _sampleRate;
    diagnostics.specDataAlignment = _spec.dataAlignment;
    diagnostics.specNumAnalogAudioIn = _spec.numAnalogAudioIn;
    diagnostics.specNumAnalogAudioOut = _spec.numAnalogAudioOut;
    diagnostics.specFwVersion = _spec.fwVersion;

    pthread_mutex_lock(&_ep1Mutex);
    memcpy(diagnostics.control, _controlState, sizeof(diagnostics.control));
    diagnostics.lastAudioParamsResetRateCode = _lastAudioParamsResetRateCode;
    diagnostics.lastAudioParamsResetDepth = _lastAudioParamsResetDepth;
    diagnostics.lastAudioParamsResetOk = _lastAudioParamsResetOk;
    diagnostics.lastAudioParamsStreamRateCode = _lastAudioParamsStreamRateCode;
    diagnostics.lastAudioParamsStreamDepth = _lastAudioParamsStreamDepth;
    diagnostics.lastAudioParamsStreamOk = _lastAudioParamsStreamOk;
    diagnostics.lastAudioParamsResetBytesPerPacket = _lastAudioParamsResetBytesPerPacket;
    diagnostics.lastAudioParamsStreamBytesPerPacket = _lastAudioParamsStreamBytesPerPacket;
    pthread_mutex_unlock(&_ep1Mutex);

    OpenA8DJStreamStatsPayload stats = [self streamStatsSnapshot];
    diagnostics.playbackExplicitScheduling = stats.playbackExplicitScheduling;
    diagnostics.outputByteInFrame = stats.outputByteInFrame;
    diagnostics.outputRingFrames = stats.outputRingFrames;
    diagnostics.outputTargetLatencyFrames = stats.outputTargetLatencyFrames;
    diagnostics.playbackLeadFrames = stats.playbackLeadFrames;
    diagnostics.playbackQueueTarget = stats.playbackQueueTarget;
    diagnostics.playbackTransfersInFlight = stats.playbackTransfersInFlight;
    diagnostics.captureTransfers = stats.captureTransfers;
    diagnostics.playbackTransfers = stats.playbackTransfers;
    diagnostics.outputFramesWritten = stats.outputFramesWritten;
    diagnostics.outputFramesRead = stats.outputFramesRead;
    diagnostics.outputStartupSilenceFrames = stats.outputStartupSilenceFrames;
    diagnostics.outputUnderruns = stats.outputUnderruns;
    diagnostics.outputActiveUnderruns = stats.outputActiveUnderruns;
    diagnostics.outputElasticDrops = stats.outputElasticDrops;
    diagnostics.outputElasticReplays = stats.outputElasticReplays;
    diagnostics.outputTimelineResets = stats.outputTimelineResets;
    diagnostics.outputLateWriteFrames = stats.outputLateWriteFrames;
    diagnostics.outputLateWriteBatches = stats.outputLateWriteBatches;
    diagnostics.playbackNextFrameNumber = stats.playbackNextFrameNumber;
    diagnostics.playbackScheduleResets = stats.playbackScheduleResets;
    diagnostics.playbackScheduleTooOld = stats.playbackScheduleTooOld;
    diagnostics.playbackScheduleTooNew = stats.playbackScheduleTooNew;
    diagnostics.playbackScheduleOutOfWindow = stats.playbackScheduleOutOfWindow;
    diagnostics.playbackScheduleFallbacks = stats.playbackScheduleFallbacks;
    diagnostics.playbackQueueFailures = stats.playbackQueueFailures;
    diagnostics.playbackQueueFailureLastStatus = stats.playbackQueueFailureLastStatus;
    diagnostics.playbackQueueFailureNoError = stats.playbackQueueFailureNoError;
    diagnostics.playbackQueueFailureTooOld = stats.playbackQueueFailureTooOld;
    diagnostics.playbackQueueFailureTooNew = stats.playbackQueueFailureTooNew;
    diagnostics.playbackQueueFailureOther = stats.playbackQueueFailureOther;
    diagnostics.playbackQueueFailureExplicit = stats.playbackQueueFailureExplicit;
    diagnostics.playbackQueueFailureConsumedFrames = stats.playbackQueueFailureConsumedFrames;
    diagnostics.playbackQueueFailureStartupSilenceFrames = stats.playbackQueueFailureStartupSilenceFrames;
    diagnostics.playbackQueueBytesMin = stats.playbackQueueBytesMin;
    diagnostics.playbackQueueBytesMax = stats.playbackQueueBytesMax;
    diagnostics.playbackQueueBytesSum = stats.playbackQueueBytesSum;
    diagnostics.playbackQueueBytesSamples = stats.playbackQueueBytesSamples;
    diagnostics.playbackQueueTransactionsMin = stats.playbackQueueTransactionsMin;
    diagnostics.playbackQueueTransactionsMax = stats.playbackQueueTransactionsMax;
    diagnostics.playbackQueueTransactionsSum = stats.playbackQueueTransactionsSum;
    diagnostics.playbackQueueTransactionsSamples = stats.playbackQueueTransactionsSamples;
    diagnostics.playbackRequestCountMin = stats.playbackRequestCountMin;
    diagnostics.playbackRequestCountMax = stats.playbackRequestCountMax;
    diagnostics.playbackRequestCountSum = stats.playbackRequestCountSum;
    diagnostics.playbackRequestCountSamples = stats.playbackRequestCountSamples;
    diagnostics.playbackCompleteCountMin = stats.playbackCompleteCountMin;
    diagnostics.playbackCompleteCountMax = stats.playbackCompleteCountMax;
    diagnostics.playbackCompleteCountSum = stats.playbackCompleteCountSum;
    diagnostics.playbackCompleteCountSamples = stats.playbackCompleteCountSamples;
    diagnostics.cadenceExpectedTransferTicks = stats.cadenceExpectedTransferTicks;
    diagnostics.selectAlt0BeforeAlt1 = OPENA8DJ_SELECT_ALT0_BEFORE_ALT1 ? 1 : 0;

    *outDiagnostics = diagnostics;
    return YES;
}

- (void)startStreamKeepalive
{
#if OPENA8DJ_ENABLE_STREAM_KEEPALIVE
    if (_streamKeepaliveTimer != nil) {
        return;
    }
    __weak OpenA8DJUSBEngine *weakSelf = self;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,
                                                     0,
                                                     0,
                                                     dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    if (timer == nil) {
        return;
    }
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, kStreamKeepaliveIntervalNsec),
                              kStreamKeepaliveIntervalNsec,
                              kStreamKeepaliveLeewayNsec);
    dispatch_source_set_event_handler(timer, ^{
        OpenA8DJUSBEngine *strongSelf = weakSelf;
        if (strongSelf == nil || !atomic_load(&strongSelf->_streaming)) {
            return;
        }
        (void)atomic_load(&strongSelf->_playbackTransfersInFlight);
    });
    _streamKeepaliveTimer = timer;
    dispatch_resume(timer);
#endif
}

- (void)stopStreamKeepalive
{
#if OPENA8DJ_ENABLE_STREAM_KEEPALIVE
    dispatch_source_t timer = _streamKeepaliveTimer;
    _streamKeepaliveTimer = nil;
    if (timer != nil) {
        dispatch_source_cancel(timer);
    }
#endif
}

- (void)sendStreamStatsToClient:(int)fd
{
    OpenA8DJStreamStatsPayload stats = [self streamStatsSnapshot];
    (void)[self sendIPCType:kIPCTypeStreamStats bytes:&stats length:(uint16_t)sizeof(stats) clientFD:fd];
}

- (void)sendTransferLedgerToClient:(int)fd
                            request:(OpenA8DJTransferLedgerRequest)request
{
    uint8_t payload[kTransferLedgerIPCMaxPayloadBytes];
    uint16_t length = [self copyTransferLedgerDump:request
                                             bytes:payload
                                          capacity:sizeof(payload)];
    (void)[self sendIPCType:kIPCTypeTransferLedger bytes:payload length:length clientFD:fd];
}

- (void)resetClockAnchorWithSeedBump:(BOOL)bumpSeed
{
    pthread_mutex_lock(&_clockAnchorMutex);
    uint64_t seed = _clockAnchor.seed;
    uint64_t rejectedAnchors = _clockAnchor.rejectedAnchors;
    uint64_t acceptedAnchors = _clockAnchor.acceptedAnchors;
    memset(&_clockAnchor, 0, sizeof(_clockAnchor));
    _clockAnchor.sampleRate = _sampleRate;
    _clockAnchor.seed = bumpSeed ? seed + 1 : seed;
    _clockAnchor.rejectedAnchors = rejectedAnchors;
    _clockAnchor.acceptedAnchors = acceptedAnchors;
    _clockAnchorResets++;
    pthread_mutex_unlock(&_clockAnchorMutex);
}

- (void)resetClockAnchorForNewStream
{
    pthread_mutex_lock(&_clockAnchorMutex);
    uint64_t seed = _clockAnchor.seed + 1;
    memset(&_clockAnchor, 0, sizeof(_clockAnchor));
    _clockAnchor.sampleRate = _sampleRate;
    _clockAnchor.seed = seed;
    _clockAnchorResets = 0;
    pthread_mutex_unlock(&_clockAnchorMutex);
}

- (BOOL)getClockAnchor:(OpenA8DJUSBClockAnchor *)outAnchor
{
    if (outAnchor == NULL) {
        return NO;
    }
    pthread_mutex_lock(&_clockAnchorMutex);
    *outAnchor = _clockAnchor;
    BOOL valid = _clockAnchor.valid;
    pthread_mutex_unlock(&_clockAnchorMutex);
    return valid;
}

- (BOOL)sampleStableUSBFrame:(uint64_t *)outFrame hostTime:(uint64_t *)outHostTime
{
#if !OPENA8DJ_ENABLE_USB_CLOCK_ANCHOR || !OPENA8DJ_ENABLE_USB_STABLE_FRAME_POLL
    (void)outFrame;
    (void)outHostTime;
    return NO;
#else
    if (_interface == nil || outFrame == NULL || outHostTime == NULL) {
        return NO;
    }

    for (uint32_t attempt = 0; attempt < 4; attempt++) {
        uint64_t firstFrame = [_interface frameNumberWithTime:NULL];
        uint64_t hostTime = mach_absolute_time();
        uint64_t secondFrame = [_interface frameNumberWithTime:NULL];
        if (firstFrame != 0 && firstFrame == secondFrame) {
            *outFrame = firstFrame;
            *outHostTime = hostTime;
            return YES;
        }
    }
    return NO;
#endif
}

- (void)updateUSBFrameClockWithFrame:(uint64_t)frameNumber hostTime:(uint64_t)hostTime
{
    if (frameNumber == 0 || hostTime == 0) {
        return;
    }

    double ticksPerSecond = MachTicksPerSecond();
    pthread_mutex_lock(&_clockAnchorMutex);
    if (_clockAnchor.usbFrameNumber != 0 && frameNumber > _clockAnchor.usbFrameNumber) {
        uint64_t frameDelta = frameNumber - _clockAnchor.usbFrameNumber;
        uint64_t hostDelta = hostTime > _clockAnchor.usbFrameHostTime ?
            hostTime - _clockAnchor.usbFrameHostTime : 0;
        if (hostDelta > 0 && ticksPerSecond > 0.0) {
            double measuredTicks = (double)hostDelta / (double)frameDelta;
            double maxReasonableTicks = ticksPerSecond / 100.0;
            if (measuredTicks > 0.0 && measuredTicks < maxReasonableTicks) {
                if (_clockAnchor.hostTicksPerUSBFrame > 0.0) {
                    _clockAnchor.hostTicksPerUSBFrame =
                        ((_clockAnchor.hostTicksPerUSBFrame * 1023.0) + measuredTicks) / 1024.0;
                } else {
                    _clockAnchor.hostTicksPerUSBFrame = measuredTicks;
                }
                _clockAnchor.usbFrameSamples++;
            } else {
                _clockAnchor.usbFrameResyncs++;
            }
        }
    } else if (_clockAnchor.usbFrameNumber != 0 && frameNumber < _clockAnchor.usbFrameNumber) {
        _clockAnchor.usbFrameResyncs++;
    }
    _clockAnchor.usbFrameNumber = frameNumber;
    _clockAnchor.usbFrameHostTime = hostTime;
    pthread_mutex_unlock(&_clockAnchorMutex);
}

- (void)updateClockAnchorWithUSBTime:(uint64_t)usbTime decodedFrames:(uint32_t)decodedFrames
{
#if OPENA8DJ_ENABLE_USB_CLOCK_ANCHOR
    uint64_t usbFrame = 0;
    uint64_t usbFrameHostTime = 0;
    if ([self sampleStableUSBFrame:&usbFrame hostTime:&usbFrameHostTime]) {
        [self updateUSBFrameClockWithFrame:usbFrame hostTime:usbFrameHostTime];
    }

    if (decodedFrames == 0 || !HostTimeLooksLikeMachTime(usbTime)) {
        if (decodedFrames > 0 && usbTime != 0) {
            pthread_mutex_lock(&_clockAnchorMutex);
            _clockAnchor.rejectedAnchors++;
            pthread_mutex_unlock(&_clockAnchorMutex);
        }
        return;
    }

    pthread_mutex_lock(&_clockAnchorMutex);
    double nextSampleTime = _clockAnchor.sampleTime + (double)decodedFrames;
    bool accept = true;
    bool reset = false;
    if (_clockAnchor.valid) {
        if (usbTime <= _clockAnchor.usbTime || nextSampleTime <= _clockAnchor.sampleTime) {
            accept = false;
        } else {
            double ticksPerFrame = MachTicksPerFrame(_sampleRate);
            if (ticksPerFrame > 0.0) {
                double expectedFrames = (double)(usbTime - _clockAnchor.usbTime) / ticksPerFrame;
                double sampleDelta = nextSampleTime - _clockAnchor.sampleTime;
                double frameError = fabs(expectedFrames - sampleDelta);
                if (frameError > _sampleRate) {
                    reset = true;
                }
            }
        }
    }

    if (reset) {
        uint64_t seed = _clockAnchor.seed + 1;
        uint64_t acceptedAnchors = _clockAnchor.acceptedAnchors;
        uint64_t rejectedAnchors = _clockAnchor.rejectedAnchors;
        memset(&_clockAnchor, 0, sizeof(_clockAnchor));
        _clockAnchor.seed = seed;
        _clockAnchor.acceptedAnchors = acceptedAnchors;
        _clockAnchor.rejectedAnchors = rejectedAnchors;
        _clockAnchorResets++;
    }

    if (accept) {
        uint64_t anchorHostTime = usbTime;
        if (_clockAnchor.valid && _clockAnchor.hostTime != 0) {
            double ticksPerFrame = MachTicksPerFrame(_sampleRate);
            if (ticksPerFrame > 0.0) {
                uint64_t predictedHostTime =
                    _clockAnchor.hostTime + (uint64_t)llround((double)decodedFrames * ticksPerFrame);
                if (predictedHostTime > _clockAnchor.hostTime) {
                    anchorHostTime = JitterFilter(OPENA8DJ_USB_ANCHOR_FILTER,
                                                  predictedHostTime,
                                                  usbTime);
                    if (anchorHostTime <= _clockAnchor.hostTime) {
                        anchorHostTime = predictedHostTime;
                    }
                }
            }
        }
        _clockAnchor.valid = true;
        _clockAnchor.sampleRate = _sampleRate;
        _clockAnchor.sampleTime = nextSampleTime;
        _clockAnchor.hostTime = anchorHostTime;
        _clockAnchor.usbTime = usbTime;
        _clockAnchor.framesObserved += decodedFrames;
        _clockAnchor.acceptedAnchors++;
    } else {
        _clockAnchor.rejectedAnchors++;
    }
    pthread_mutex_unlock(&_clockAnchorMutex);
#else
    (void)usbTime;
    (void)decodedFrames;
#endif
}

- (void)mergeInputStats:(const OpenA8DJInputStatsPayload *)stats
{
    if (!InputStatsHasSamples(stats)) {
        return;
    }
    pthread_mutex_lock(&_inputStatsMutex);
    InputStatsMerge(&_inputStats, stats);
    pthread_mutex_unlock(&_inputStatsMutex);
}

- (void)sendInputStatsToClient:(int)fd
{
    OpenA8DJInputStatsPayload stats;
    pthread_mutex_lock(&_inputStatsMutex);
    stats = _inputStats;
    memset(&_inputStats, 0, sizeof(_inputStats));
    pthread_mutex_unlock(&_inputStatsMutex);
    (void)[self sendIPCType:kIPCTypeInputStats bytes:&stats length:(uint16_t)sizeof(stats) clientFD:fd];
}

- (void)handleIPCMessageType:(uint8_t)type payload:(const uint8_t *)payload length:(NSUInteger)length client:(int)fd
{
    switch (type) {
        case kIPCTypeHello: {
            const char status[] = "OpenA8DJ HAL USB bridge ready";
            (void)[self sendIPCType:kIPCTypeStatus bytes:status length:(uint16_t)(sizeof(status) - 1) clientFD:fd];
            [self sendControlStateToClient:fd];
            break;
        }
        case kIPCTypeMidiToDevice:
            [self sendMIDIBytes:payload length:length];
            break;
        case kIPCTypeControlGet:
            [self sendControlStateToClient:fd];
            break;
        case kIPCTypeControlSet:
            if (length >= offsetof(OpenA8DJControlPayload, inputDecodeEnabled)) {
                OpenA8DJControlPayload state;
                [self loadControlPayload:&state];
                NSUInteger copyLength = length < sizeof(state) ? length : sizeof(state);
                memcpy(&state, payload, copyLength);
                [self storeControlPayload:&state];
                (void)[self writeControls];
                [self sendControlStateToClient:fd];
            }
            break;
        case kIPCTypeInputStatsGet:
            [self sendInputStatsToClient:fd];
            break;
        case kIPCTypeStreamStatsGet:
            [self sendStreamStatsToClient:fd];
            break;
        case kIPCTypeTransferLedgerGet: {
            OpenA8DJTransferLedgerRequest request;
            memset(&request, 0, sizeof(request));
            if (payload != NULL && length >= sizeof(request)) {
                memcpy(&request, payload, sizeof(request));
            }
            [self sendTransferLedgerToClient:fd request:request];
            break;
        }
        default:
            break;
    }
}

- (void)handleIPCClient:(int)fd generation:(uint64_t)generation
{
    @autoreleasepool {
        while (atomic_load(&_running)) {
            OpenA8DJIPCHeader header;
            if (!ReadFull(fd, &header, sizeof(header))) {
                break;
            }
            if (header.magic != kIPCMagic || header.version != kIPCVersion || header.length > 4096) {
                break;
            }
            uint8_t payload[4096];
            if (header.length > 0 && !ReadFull(fd, payload, header.length)) {
                break;
            }
            [self handleIPCMessageType:header.type payload:payload length:header.length client:fd];
        }
        [self removeIPCClient:fd generation:generation];
    }
}

- (void)startIPCServer
{
    if (_ipcListenFd >= 0) {
        return;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        USBTrace("IPC socket create failed");
        return;
    }

    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, kIPCSocketPath, sizeof(address.sun_path));
    if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        // The HAL owns the USB interface exclusively. After a host restart,
        // its previous socket can still be on disk without a listener.
        if (errno != EADDRINUSE || !RemoveStaleIPCSocket(&address) ||
            bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
            int bindError = errno;
            os_log_error(OS_LOG_DEFAULT, "OpenA8DJ control socket bind failed: %{public}d",
                         bindError);
            close(fd);
            return;
        }
    }
    struct stat socketStatus;
    if (lstat(kIPCSocketPath, &socketStatus) != 0 || !S_ISSOCK(socketStatus.st_mode)) {
        USBTrace("IPC bound socket path identity unavailable");
        close(fd);
        return;
    }
    _ipcSocketPathDevice = socketStatus.st_dev;
    _ipcSocketPathInode = socketStatus.st_ino;
    _ipcSocketPathOwned = YES;
    chmod(kIPCSocketPath, 0666);
    if (listen(fd, 8) != 0) {
        USBTrace("IPC listen failed errno=%d %s", errno, strerror(errno));
        close(fd);
        (void)UnlinkOwnedIPCSocketPath(kIPCSocketPath,
                                      _ipcSocketPathDevice,
                                      _ipcSocketPathInode);
        _ipcSocketPathOwned = NO;
        return;
    }

    _ipcListenFd = fd;
    __weak OpenA8DJUSBEngine *weakSelf = self;
    dispatch_async(_ipcQueue, ^{
        OpenA8DJUSBEngine *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        USBTrace("IPC server listening at %s", kIPCSocketPath);
        while (atomic_load(&strongSelf->_running)) {
            int client = accept(fd, NULL, NULL);
            if (client < 0) {
                if (atomic_load(&strongSelf->_running)) {
                    USBTrace("IPC accept failed");
                }
                break;
            }
            uint64_t generation = 0;
            if (![strongSelf addAcceptedIPCClient:client generation:&generation]) {
                continue;
            }
            [strongSelf sendControlStateToClient:client];
            atomic_fetch_add_explicit(&strongSelf->_ipcActiveHandlers, 1, memory_order_acq_rel);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [strongSelf handleIPCClient:client generation:generation];
                atomic_fetch_sub_explicit(&strongSelf->_ipcActiveHandlers, 1, memory_order_acq_rel);
            });
        }
    });
}

- (void)stopIPCServer
{
    int fd = _ipcListenFd;
    _ipcListenFd = -1;
    if (fd >= 0) {
        shutdown(fd, SHUT_RDWR);
        close(fd);
    }

    pthread_mutex_lock(&_ipcClientsMutex);
    size_t capacity = sizeof(_ipcClients) / sizeof(_ipcClients[0]);
    for (size_t i = 0; i < capacity; i++) {
        if (_ipcClients[i] >= 0) {
            shutdown(_ipcClients[i], SHUT_RDWR);
        }
    }
    pthread_mutex_unlock(&_ipcClientsMutex);
    if (fd >= 0 && _ipcSocketPathOwned) {
        (void)UnlinkOwnedIPCSocketPath(kIPCSocketPath,
                                      _ipcSocketPathDevice,
                                      _ipcSocketPathInode);
        _ipcSocketPathOwned = NO;
    }
}

- (BOOL)ensureOpen
{
    if (atomic_load(&_retirementUnsafe) && ![self close]) {
        USBTrace("USB reopen refused because an earlier session did not drain");
        return NO;
    }
    if (atomic_load(&_running)) {
        return YES;
    }
    // The command reader may have stopped after a timeout while USB was open.
    if ((_device != nil || _interface != nil) && ![self close]) {
        return NO;
    }
    if (![self openUSB]) {
        [self close];
        return NO;
    }
    USBTrace("USB engine opened");
    return YES;
}

- (BOOL)start
{
    if (atomic_load(&_streaming)) {
        return YES;
    }
    if (![self ensureOpen]) {
        return NO;
    }
    [self resetAudioParamsBeforeStream];
    if (![self setAudioParamsForRate:_sampleRate]) {
        os_log_error(OS_LOG_DEFAULT, "OpenA8DJ audio parameters handshake failed at %{public}.0f Hz",
                     (double)_sampleRate);
        [self close];
        return NO;
    }
    [self resetStreamStats];
    [self resetTransferLedger];
    [self resetClockAnchorForNewStream];
    RingClear(&_inputRing);
    RingClear(&_outputFifo);
#if OPENA8DJ_INPUT_DECODE_ACTIVE_GATING
    atomic_store(&_inputDecodeActive, false);
#else
    atomic_store(&_inputDecodeActive, atomic_load(&_inputDecodeEnabled));
#endif
    OutputTimelineClear(&_outputTimeline);
    memset(_inputBytes, 0, sizeof(_inputBytes));
    memset(_inputByteCount, 0, sizeof(_inputByteCount));
    memset(_timecodeSignalHoldFrames, 0, sizeof(_timecodeSignalHoldFrames));
    if (_spec.dataAlignment == 2) {
        for (uint32_t stream = 0; stream < kStreams; stream++) {
            bool leftFirst = (kInputMode2LeftFirstStreamMask & (1u << stream)) != 0;
            _inputByteCount[stream] = leftFirst ? 0 : kBytesPerSample;
        }
    }
    memset(_pendingInput, 0, sizeof(_pendingInput));
    _pendingInputMask = 0;
    _inputMode2Index = 0;
    memset(_outputFrameBytes, 0, sizeof(_outputFrameBytes));
    /*
     * The legacy kext initializes its mode-2 input/read cursor at byte offset 2.
     * Playback starts at the second PCM sample byte so that check bytes are not
     * sent as audio payload.
     */
    _outputByteInFrame = OPENA8DJ_OUTPUT_START_BYTE;
    atomic_store_explicit(&_publishedOutputByteInFrame, _outputByteInFrame, memory_order_relaxed);
    _outputFrameLoaded = false;
    _outputPlaybackPrimed = false;
    _outputHasStartedPlayback = false;
    _idlePlaybackSilentFrames = 0;
    atomic_store(&_idlePlaybackResetPending, false);
    atomic_store(&_idlePlaybackGateActive, true);
    _outputFramesServed = 0;
    memset(_outputLastFrame, 0, sizeof(_outputLastFrame));
    _outputLastFrameValid = false;
    _outputReplayRunFrames = 0;
    _outputElasticCorrectionCountdown = 0;
    _outputPrefetchIndex = 0;
    _outputPrefetchCount = 0;
    memset(&_pendingOutputFillStats, 0, sizeof(_pendingOutputFillStats));
    _pendingOutputFillTransferCount = 0;
    _playbackScheduleValid = false;
    _nextPlaybackFrameNumber = 0;
    _pendingPlaybackRequestCount = 0;
#if OPENA8DJ_ENABLE_EXPLICIT_ISOC_SCHEDULING
    atomic_store(&_playbackUseExplicitScheduling, true);
#else
    atomic_store(&_playbackUseExplicitScheduling, false);
#endif
    atomic_store(&_playbackScheduleFailureStreak, 0);
    atomic_store(&_playbackTransfersInFlight, 0);
    atomic_store(&_playbackSubmitAttemptsAtomic, 0);
    atomic_store(&_playbackTransfersSubmittedAtomic, 0);
    atomic_store(&_playbackTransfersCompletedAtomic, 0);
    atomic_store(&_captureTransfersCompletedAtomic, 0);
    _captureRetryScheduled = NO;
    _captureRetryDelayMs = 0;
    _lastCaptureCompletionHostTime = 0;
    _lastPlaybackCompletionHostTime = 0;
    _lastCaptureTransactionUSBTime = 0;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    CadenceReset(&_cadenceDiagnostics);
#endif
#if OPENA8DJ_ENABLE_TRACE
    _debugCaptureCheckGroups = 0;
    _debugInputCheckErrors = 0;
    _debugOutputPanicFlags = 0;
    _debugOutputFramesWritten = 0;
    _debugOutputFramesRead = 0;
    _debugOutputUnderruns = 0;
    _debugOutputPeak = 0.0f;
    _debugCaptureTransfers = 0;
    _debugPlaybackTransfers = 0;
    _debugPlaybackTransactionFailures = 0;
    _debugPlaybackShortTransfers = 0;
    _debugPlaybackBytes = 0;
    _debugCaptureQueueFailures = 0;
    _debugPlaybackQueueFailures = 0;
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    [self openDiagnosticCapture];
#endif

#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (_preparedRuntimeBridge != NULL) {
        OpenA8DJPreparedRuntimeBridgeDestroy(_preparedRuntimeBridge);
        _preparedRuntimeBridge = NULL;
    }
    atomic_store(&_preparedPlaybackSequenceAtomic, 0);
    const uint32_t bytesPerPacket = CalculateBytesPerPacket(&_spec, _sampleRate);
    OpenA8DJPreparedRuntimeConfig preparedConfig = {
        .requestSlots = (uint32_t)(kCaptureQueueDepth + kPlaybackQueueMax),
        .maxLiveRequests = (uint32_t)(kCaptureQueueDepth + kPlaybackQueueMax),
        .slotsPerSubmit = kPreparedUsbSlotsPerSubmit,
        .framesPerSlot = kIsoFramesPerTransfer,
        .captureBytesPerSlot = kIsoBytesPerFrame * kIsoFramesPerTransfer,
        .playbackBytesPerSlot = bytesPerPacket * kIsoFramesPerTransfer,
    };
    _preparedRuntimeBridge = OpenA8DJPreparedRuntimeBridgeCreate(&preparedConfig);
    if (_preparedRuntimeBridge == NULL) {
        USBTrace("prepared runtime bridge start failed");
        return NO;
    }
#endif

    atomic_fetch_add(&_streamGeneration, 1);
    atomic_store(&_streaming, true);
    [self startStreamKeepalive];
    __weak OpenA8DJUSBEngine *weakSelf = self;
    dispatch_async(_queue, ^{
        [weakSelf workerLoop];
    });
    USBTrace("USB engine started");
    return YES;
}

- (BOOL)configureIdleSampleRate:(double)sampleRate
{
    if (atomic_load(&_streaming) ||
        (atomic_load(&_retirementUnsafe) && ![self close])) {
        return NO;
    }
    if (fabs(_sampleRate - sampleRate) <= 0.5) {
        return YES;
    }
    // If the engine is closed, StartIO will configure the device before streaming.
    if (!atomic_load(&_running) || [self setAudioParamsForRate:sampleRate]) {
        _sampleRate = sampleRate;
        return YES;
    }

    // The firmware may have applied the command even if the reply was lost.
    // Retire the transport so a later StartIO configures it from scratch.
    [self close];
    return NO;
}

- (BOOL)waitForTransfersToDrain
{
    for (uint32_t attempt = 0; attempt < 250; attempt++) {
        if (atomic_load(&_playbackTransfersInFlight) == 0 &&
            atomic_load(&_captureTransfersInFlight) == 0) {
            return YES;
        }
        usleep(1000);
    }
    return atomic_load(&_playbackTransfersInFlight) == 0 &&
           atomic_load(&_captureTransfersInFlight) == 0;
}

- (BOOL)waitForQueueRetirement:(dispatch_queue_t)queue name:(const char *)name
{
    if (queue == nil) {
        return YES;
    }
    dispatch_semaphore_t retired = dispatch_semaphore_create(0);
    dispatch_async(queue, ^{
        dispatch_semaphore_signal(retired);
    });
    if (dispatch_semaphore_wait(retired, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) != 0) {
        USBTrace("queue retirement deadline exceeded queue=%s", name != NULL ? name : "unknown");
        return NO;
    }
    return YES;
}

- (BOOL)stop
{
    BOOL wasStreaming = atomic_exchange(&_streaming, false);
    if (!wasStreaming && !atomic_load(&_retirementUnsafe)) {
        return YES;
    }
    atomic_fetch_add(&_streamGeneration, 1);
    [self stopStreamKeepalive];

    // Finish any submit already running before aborting outstanding requests.
    if (![self waitForQueueRetirement:_queue name:"usb-submit"]) {
        atomic_store(&_retirementUnsafe, true);
        return NO;
    }
    BOOL captureAborted = _capturePipe == nil ||
        [_capturePipe abortWithOption:IOUSBHostAbortOptionAsynchronous error:nil];
    BOOL playbackAborted = _playbackPipe == nil ||
        [_playbackPipe abortWithOption:IOUSBHostAbortOptionAsynchronous error:nil];
    if (!captureAborted || !playbackAborted) {
        USBTrace("USB abort reported a failure; checking outstanding completions");
    }
    if (![self waitForTransfersToDrain] ||
        ![self waitForQueueRetirement:_queue name:"usb-completion"]) {
        atomic_store(&_retirementUnsafe, true);
        USBTrace("USB stop could not confirm retirement; retaining session resources");
        return NO;
    }
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (_preparedRuntimeBridge != NULL) {
        (void)OpenA8DJPreparedRuntimeBridgeCancelAll(_preparedRuntimeBridge);
    }
#endif
    [self accumulateOutputFillStats:NULL force:YES];
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    [self closeDiagnosticCapture];
#endif
    USBTrace("USB engine stopped");
    return YES;
}

- (BOOL)close
{
    if (![self stop]) {
        return NO;
    }
    if (_device == nil && _interface == nil && !atomic_load(&_retirementUnsafe)) {
        return YES;
    }
    pthread_mutex_lock(&_ipcClientsMutex);
    atomic_store(&_running, false);
    pthread_mutex_unlock(&_ipcClientsMutex);
    [self stopIPCServer];
    [_bulkInPipe abortWithOption:IOUSBHostAbortOptionAsynchronous error:nil];
    [_bulkOutPipe abortWithOption:IOUSBHostAbortOptionAsynchronous error:nil];
    if (![self waitForQueueRetirement:_ipcQueue name:"ipc-server"] ||
        ![self waitForQueueRetirement:_ep1Queue name:"ep1"]) {
        atomic_store(&_retirementUnsafe, true);
        USBTrace("USB close retained resources because an I/O queue did not retire");
        return NO;
    }
    for (uint32_t attempt = 0; attempt < 2000; attempt++) {
        if (atomic_load_explicit(&_ipcActiveHandlers, memory_order_acquire) == 0) {
            break;
        }
        usleep(1000);
    }
    if (atomic_load_explicit(&_ipcActiveHandlers, memory_order_acquire) != 0) {
        atomic_store(&_retirementUnsafe, true);
        USBTrace("USB close retained IPC resources because client handlers did not retire");
        return NO;
    }
    // An EP1 read may have entered between the stop flag and the first abort.
    // The producer is now retired, so cancel any request that slipped through.
    if (dispatch_group_wait(_ep1Reads, DISPATCH_TIME_NOW) != 0) {
        [_bulkInPipe abortWithOption:IOUSBHostAbortOptionAsynchronous error:nil];
    }
    if (dispatch_group_wait(_ep1Reads, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) != 0) {
        atomic_store(&_retirementUnsafe, true);
        USBTrace("USB close retained resources because an EP1 read did not complete");
        return NO;
    }
    [self closeUSB];
    atomic_store(&_retirementUnsafe, false);
    USBTrace("USB engine closed");
    return YES;
}

- (void)closeUSB
{
    [_interface destroy];
    [_device destroy];
    _capturePipe = nil;
    _playbackPipe = nil;
    _bulkInPipe = nil;
    _bulkOutPipe = nil;
    _interface = nil;
    _device = nil;
    if (_midiSource != 0) {
        MIDIEndpointDispose(_midiSource);
        _midiSource = 0;
    }
    if (_midiDestination != 0) {
        MIDIEndpointDispose(_midiDestination);
        _midiDestination = 0;
    }
    if (_midiClient != 0) {
        MIDIClientDispose(_midiClient);
        _midiClient = 0;
    }
}

- (void)publishMIDIBytes:(const uint8_t *)bytes length:(NSUInteger)length
{
    if (bytes != NULL && length > 0) {
        [self broadcastIPCType:kIPCTypeMidiFromDevice bytes:bytes length:length];
    }
    if (_midiSource == 0 || bytes == NULL || length == 0) {
        return;
    }
    Byte packetStorage[sizeof(MIDIPacketList) + 256];
    MIDIPacketList *packetList = (MIDIPacketList *)packetStorage;
    MIDIPacket *packet = MIDIPacketListInit(packetList);
    packet = MIDIPacketListAdd(packetList,
                               sizeof(packetStorage),
                               packet,
                               mach_absolute_time(),
                               length > 256 ? 256 : (UInt16)length,
                               bytes);
    if (packet != NULL) {
        OSStatus status = MIDIReceived(_midiSource, packetList);
        if (status != noErr) {
            USBTrace("MIDIReceived failed status=%d", (int)status);
        }
    }
}

- (void)sendMIDIBytes:(const uint8_t *)bytes length:(NSUInteger)length
{
    if (_bulkOutPipe == nil || bytes == NULL || length == 0) {
        return;
    }
    NSUInteger offset = 0;
    while (offset < length) {
        NSUInteger chunk = length - offset;
        if (chunk > 61) {
            chunk = 61;
        }
        NSMutableData *outData = [NSMutableData dataWithLength:3 + chunk];
        uint8_t *out = outData.mutableBytes;
        out[0] = kCommandMidiWrite;
        out[1] = 0;
        out[2] = (uint8_t)chunk;
        memcpy(out + 3, bytes + offset, chunk);

        if (![self sendCommandNoReply:kCommandMidiWrite payload:out + 1 payloadLength:2 + chunk]) {
            USBTrace("MIDI_WRITE failed");
            return;
        }
        offset += chunk;
    }
}

- (void)handleMIDIPacketList:(const MIDIPacketList *)packetList
{
    if (packetList == NULL) {
        return;
    }
    const MIDIPacket *packet = &packetList->packet[0];
    for (UInt32 index = 0; index < packetList->numPackets; index++) {
        [self sendMIDIBytes:packet->data length:packet->length];
        packet = MIDIPacketNext(packet);
    }
}

- (void)handleEP1Bytes:(const uint8_t *)bytes length:(NSUInteger)length
{
    if (bytes == NULL || length == 0) {
        return;
    }
    pthread_mutex_lock(&_ep1Mutex);
    if (_pendingActive && bytes[0] == _pendingCommand) {
        _pendingReply = [NSData dataWithBytes:bytes length:length];
        _pendingReady = true;
        pthread_cond_broadcast(&_ep1Cond);
        pthread_mutex_unlock(&_ep1Mutex);
        return;
    }
    pthread_mutex_unlock(&_ep1Mutex);

    if (bytes[0] == kCommandMidiRead && length >= 3) {
        NSUInteger midiLength = bytes[2];
        if (3 + midiLength > length) {
            midiLength = length - 3;
        }
        [self publishMIDIBytes:bytes + 3 length:midiLength];
    }
}

- (void)ep1ReadLoop
{
    while (atomic_load(&_running)) {
        @autoreleasepool {
            NSMutableData *inData = [NSMutableData dataWithLength:64];
            dispatch_semaphore_t readDone = dispatch_semaphore_create(0);
            __block IOReturn readStatus = kIOReturnInvalid;
            __block NSUInteger readBytes = 0;
            NSError *error = nil;
            dispatch_group_t pendingReads = _ep1Reads;
            dispatch_group_enter(pendingReads);
            BOOL queued = [_bulkInPipe enqueueIORequestWithData:inData
                                              completionTimeout:1.0
                                                          error:&error
                                              completionHandler:^(IOReturn status, NSUInteger bytesTransferred) {
                                                  readStatus = status;
                                                  readBytes = bytesTransferred;
                                                  dispatch_semaphore_signal(readDone);
                                                  dispatch_group_leave(pendingReads);
                                              }];
            if (!queued) {
                dispatch_group_leave(pendingReads);
                if (atomic_load(&_running)) {
                    USBTrace("EP1 read queue failed: %s", NSErrorText(error));
                }
                usleep(100000);
                continue;
            }

            long waitStatus = dispatch_semaphore_wait(
                readDone, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
            if (waitStatus != 0) {
                pthread_mutex_lock(&_ep1Mutex);
                _ep1ChannelInvalid = true;
                _pendingActive = false;
                _pendingReady = false;
                _pendingReply = nil;
                pthread_cond_broadcast(&_ep1Cond);
                pthread_mutex_unlock(&_ep1Mutex);
                atomic_store(&_running, false);
                USBTrace("EP1 completion deadline exceeded; retiring USB command channel");
                break;
            }
            if (readStatus == kIOReturnSuccess && readBytes > 0 && readBytes <= inData.length) {
                [self handleEP1Bytes:inData.bytes length:readBytes];
            } else if (readStatus != kIOReturnTimeout && atomic_load(&_running)) {
                USBTrace("EP1 read status=0x%08x bytes=%lu", readStatus, (unsigned long)readBytes);
                // Some device errors complete immediately instead of timing out.
                usleep(100000);
            }
        }
    }
}

- (BOOL)appendInputByte:(uint8_t)byte
                 stream:(uint32_t)stream
                 config:(const OpenA8DJInputTransformConfig *)config
             inputStats:(OpenA8DJInputStatsPayload *)inputStats
                  frame:(float *)routedInput
{
    if (stream >= kStreams || config == NULL) {
        return NO;
    }
    uint8_t pos = _inputByteCount[stream];
    _inputBytes[stream][pos++] = byte;
    _inputByteCount[stream] = pos;
    if (pos < kChannelsPerStream * kBytesPerSample) {
        return NO;
    }

    const uint8_t *left = &_inputBytes[stream][0];
    const uint8_t *right = &_inputBytes[stream][3];
    float leftSample = (float)S24BEToS32(left) / 8388608.0f;
    float rightSample = (float)S24BEToS32(right) / 8388608.0f;
    uint32_t pairBit = 1u << stream;
    if ((config->swapMask & pairBit) != 0) {
        float tmp = leftSample;
        leftSample = rightSample;
        rightSample = tmp;
    }
    if ((config->invertLeftMask & pairBit) != 0) {
        leftSample = -leftSample;
    }
    if ((config->invertRightMask & pairBit) != 0) {
        rightSample = -rightSample;
    }
    if (config->inputMode == 0) {
        leftSample = OpenA8DJClampInputSample(leftSample * OPENA8DJ_TIMECODE_INPUT_GAIN);
        rightSample = OpenA8DJClampInputSample(rightSample * OPENA8DJ_TIMECODE_INPUT_GAIN);
        if (OPENA8DJ_TIMECODE_INPUT_GATE_THRESHOLD > 0.0f) {
            float peak = OpenA8DJAbsInputSample(leftSample);
            float rightPeak = OpenA8DJAbsInputSample(rightSample);
            if (rightPeak > peak) {
                peak = rightPeak;
            }
            if (peak >= OPENA8DJ_TIMECODE_INPUT_GATE_THRESHOLD) {
                _timecodeSignalHoldFrames[stream] = OPENA8DJ_TIMECODE_INPUT_GATE_HOLD_FRAMES;
            } else if (_timecodeSignalHoldFrames[stream] > 0) {
                _timecodeSignalHoldFrames[stream]--;
            }
            if (_timecodeSignalHoldFrames[stream] == 0) {
                leftSample = 0.0f;
                rightSample = 0.0f;
            }
        }
    }
    _pendingInput[stream * 2] = leftSample;
    _pendingInput[stream * 2 + 1] = rightSample;
    InputStatsAddSample(inputStats, stream, leftSample, rightSample);
    _inputByteCount[stream] = 0;
    _pendingInputMask |= (uint8_t)(1u << stream);
    if (_pendingInputMask == 0x0f) {
        for (uint32_t destination = 0; destination < kStreams; destination++) {
            uint32_t source = (config->sourceMap >> (destination * 4)) & 0x0f;
            if (source >= kStreams) {
                source = destination;
            }
            routedInput[destination * 2] = _pendingInput[source * 2];
            routedInput[destination * 2 + 1] = _pendingInput[source * 2 + 1];
        }
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
        [self appendDiagnosticFrames:&_diagnosticInputBuffer counter:&_diagnosticInputFrames frames:routedInput count:1];
#endif
        _pendingInputMask = 0;
        return YES;
    }
    return NO;
}

- (uint32_t)decodeCaptureBytes:(const uint8_t *)bytes
                       length:(NSUInteger)length
                    timestamp:(uint64_t)timestamp
{
    if (_spec.dataAlignment != 2) {
        return 0;
    }
#if !OPENA8DJ_ENABLE_INPUT_DECODE
    (void)timestamp;
#endif
    uint32_t decodedFrames = 0;
    uint64_t inputCheckErrors = 0;
    uint64_t outputPanicFlags = 0;
#if OPENA8DJ_ENABLE_INPUT_DECODE && !OPENA8DJ_ENABLE_INPUT_CHECKS
    if (!atomic_load(&_inputDecodeActive)) {
        const NSUInteger groupSize = kStreams * kBytesPerSampleUSB;
        _inputMode2Index += length;
        return (uint32_t)(length / (groupSize * kChannelsPerStream));
    }
#endif
    OpenA8DJInputStatsPayload inputStatsDelta;
    memset(&inputStatsDelta, 0, sizeof(inputStatsDelta));
#if !OPENA8DJ_ENABLE_INPUT_DECODE
    const NSUInteger groupSize = kStreams * kBytesPerSampleUSB;
#if !OPENA8DJ_ENABLE_INPUT_CHECKS
    _inputMode2Index += length;
    decodedFrames = (uint32_t)(length / (groupSize * kChannelsPerStream));
#else
    for (NSUInteger offset = 0; offset < length; offset++, _inputMode2Index++) {
        uint32_t groupOffset = (uint32_t)(_inputMode2Index % groupSize);
        if (groupOffset < kStreams) {
            uint32_t stream = groupOffset;
            uint8_t expected = Mode2CheckByte(stream, _inputMode2Index);
            if ((_inputMode2Index / groupSize) >= 4 &&
                (bytes[offset] & 0x3f) != expected) {
                inputCheckErrors++;
            }
            if ((bytes[offset] & 0x80) != 0) {
                outputPanicFlags++;
            }
        }
    }
    decodedFrames = (uint32_t)(length / (groupSize * kChannelsPerStream));
#endif
#else
    const NSUInteger groupSize = kStreams * kBytesPerSampleUSB;
    const OpenA8DJInputTransformConfig inputConfig = {
        .swapMask = (uint8_t)(atomic_load(&_inputSwapMask) & kInputTransformPairMask),
        .invertLeftMask = (uint8_t)(atomic_load(&_inputInvertLeftMask) & kInputTransformPairMask),
        .invertRightMask = (uint8_t)(atomic_load(&_inputInvertRightMask) & kInputTransformPairMask),
        .inputMode = atomic_load_explicit(&_inputMode, memory_order_relaxed),
        .sourceMap = atomic_load(&_inputSourceMap),
    };
    // Publish at the end of this transaction, never wait for another USB packet.
#if OPENA8DJ_INPUT_SPSC_RING
    enum { captureBatchCapacity = 1 };
#else
    enum { captureBatchCapacity = kIsoBytesPerFrame / kOutputUSBBytesPerFrame };
#endif
    float captureBatch[captureBatchCapacity * kChannels];
    uint32_t batchFrames = 0;
    for (NSUInteger offset = 0; offset < length; offset++, _inputMode2Index++) {
        uint32_t groupOffset = (uint32_t)(_inputMode2Index % groupSize);
        if (groupOffset < kStreams) {
            uint32_t stream = groupOffset;
            uint8_t expected = Mode2CheckByte(stream, _inputMode2Index);
            if ((_inputMode2Index / groupSize) >= 4 &&
                (bytes[offset] & 0x3f) != expected) {
                inputCheckErrors++;
            }
            if ((bytes[offset] & 0x80) != 0) {
                outputPanicFlags++;
            }
#if OPENA8DJ_ENABLE_TRACE
            if (_debugCaptureCheckGroups >= 4 && (bytes[offset] & 0x3f) != expected) {
                _debugInputCheckErrors++;
            }
            if (bytes[offset] & 0x80) {
                _debugOutputPanicFlags++;
            }
            if (stream == kStreams - 1) {
                _debugCaptureCheckGroups++;
            }
#endif
            continue;
        }
        uint32_t stream = groupOffset % kStreams;
        if ([self appendInputByte:bytes[offset]
                            stream:stream
                            config:&inputConfig
                        inputStats:&inputStatsDelta
                             frame:&captureBatch[batchFrames * kChannels]]) {
            decodedFrames++;
            batchFrames++;
            if (batchFrames == captureBatchCapacity) {
                RingWriteWithDropped(&_inputRing, captureBatch, batchFrames, NULL, timestamp);
                batchFrames = 0;
            }
        }
    }
    if (batchFrames > 0) {
        RingWriteWithDropped(&_inputRing, captureBatch, batchFrames, NULL, timestamp);
    }
#endif
    [self mergeInputStats:&inputStatsDelta];
    if (inputCheckErrors > 0) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, inputCheckErrors)
                               value:inputCheckErrors];
    }
    if (outputPanicFlags > 0) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, outputPanicFlags)
                               value:outputPanicFlags];
    }
    return decodedFrames;
}

- (void)refillOutputPrefetch
{
    _outputPrefetchIndex = 0;
#if OPENA8DJ_ENABLE_OUTPUT_FIFO
    memset(_outputPrefetch, 0, sizeof(_outputPrefetch));
    memset(_outputPrefetchHaveFrame, 0, sizeof(_outputPrefetchHaveFrame));
    memset(_outputPrefetchStartupSilence, 0, sizeof(_outputPrefetchStartupSilence));
    memset(_outputPrefetchElasticDrops, 0, sizeof(_outputPrefetchElasticDrops));
    _outputPrefetchCount = kOutputPrefetchFrames;
    uint32_t read = RingRead(&_outputFifo,
                             _outputPrefetch,
                             kOutputPrefetchFrames,
                             true);
    for (uint32_t frame = 0; frame < kOutputPrefetchFrames; frame++) {
        _outputPrefetchHaveFrame[frame] = frame < read;
        _outputPrefetchStartupSilence[frame] = !_outputHasStartedPlayback && frame >= read;
    }
#else
    _outputPrefetchCount = OutputTimelineReadFrames(&_outputTimeline,
                                                    _outputPrefetch,
                                                    kOutputPrefetchFrames,
                                                    kChannels,
                                                    _outputPrefetchHaveFrame,
                                                    _outputPrefetchStartupSilence,
                                                    _outputPrefetchElasticDrops);
#endif
}

- (void)loadNextOutputFrameWithStats:(OpenA8DJOutputFillStats *)stats
{
    float frame[kChannels] = {0};
    bool haveFrame = false;
    bool startupSilence = false;
    bool replayedFrame = false;
    uint32_t elasticDrops = 0;
    if (_outputPrefetchIndex >= _outputPrefetchCount) {
        [self refillOutputPrefetch];
    }
    if (_outputPrefetchIndex < _outputPrefetchCount) {
        uint32_t prefetchIndex = _outputPrefetchIndex++;
        memcpy(frame,
               &_outputPrefetch[(size_t)prefetchIndex * kChannels],
               sizeof(frame));
        haveFrame = _outputPrefetchHaveFrame[prefetchIndex];
        startupSilence = _outputPrefetchStartupSilence[prefetchIndex];
        elasticDrops = _outputPrefetchElasticDrops[prefetchIndex];
    } else {
        startupSilence = true;
    }
    if (stats != NULL && elasticDrops > 0) {
        stats->elasticDrops += elasticDrops;
    }
    if (haveFrame) {
        memcpy(_outputLastFrame, frame, sizeof(_outputLastFrame));
        _outputLastFrameValid = true;
        _outputReplayRunFrames = 0;
        _outputPlaybackPrimed = true;
        _outputHasStartedPlayback = true;
    }
#if !OPENA8DJ_STRICT_IDLE_SILENCE
    else if (!startupSilence && _outputLastFrameValid &&
             _outputReplayRunFrames < kOutputMaxReplayFrames) {
        float scale = 1.0f;
        if (_outputReplayRunFrames >= kOutputReplayHoldFrames &&
            kOutputMaxReplayFrames > kOutputReplayHoldFrames + 1) {
            uint32_t fadeFrame = _outputReplayRunFrames - kOutputReplayHoldFrames;
            uint32_t fadeFrames = kOutputMaxReplayFrames - kOutputReplayHoldFrames;
            scale = 1.0f - ((float)fadeFrame / (float)fadeFrames);
        }
        for (uint32_t channel = 0; channel < kChannels; channel++) {
            frame[channel] = _outputLastFrame[channel] * scale;
        }
        _outputReplayRunFrames++;
        replayedFrame = true;
    }
#endif
    else if (startupSilence) {
        _outputReplayRunFrames = 0;
    } else if (!haveFrame) {
        _outputLastFrameValid = false;
        _outputReplayRunFrames = 0;
    }
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    uint16_t diagnosticFlags = 0;
    if (haveFrame) diagnosticFlags |= kDiagnosticFlagHaveFrame;
    if (startupSilence) diagnosticFlags |= kDiagnosticFlagStartupSilence;
    if (replayedFrame) diagnosticFlags |= kDiagnosticFlagReplayedFrame;
    if (!haveFrame || startupSilence || replayedFrame || elasticDrops > 0) {
        [self appendDiagnosticEventType:kDiagnosticEventReadAnomaly
                            frameNumber:(int64_t)_outputFramesServed
                                  count:1
                                  flags:diagnosticFlags
                                  value:elasticDrops
                                  extra:_outputReplayRunFrames];
    }
#endif
    _outputFramesServed++;
    if (stats != NULL) {
        stats->framesRead++;
    }
#if OPENA8DJ_ENABLE_TRACE
    _debugOutputFramesRead++;
    if (!haveFrame && !startupSilence) {
        _debugOutputUnderruns++;
    }
#endif
    for (uint32_t stream = 0; stream < kStreams; stream++) {
        FloatToOutputI24(frame[stream * 2], &_outputFrameBytes[stream][0]);
        FloatToOutputI24(frame[stream * 2 + 1], &_outputFrameBytes[stream][3]);
    }
#if OPENA8DJ_ENABLE_OUTPUT_AMPLITUDE_STATS
    if (haveFrame) {
        OutputFillStatsAccumulateAmplitude(stats, frame);
    }
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    [self appendDiagnosticFrames:&_diagnosticConsumedBuffer counter:&_diagnosticConsumedFrames frames:frame count:1];
#endif
    if (startupSilence) {
        if (stats != NULL) {
            stats->startupSilenceFrames++;
        }
    } else if (!haveFrame) {
        if (stats != NULL) {
            stats->underruns++;
            stats->activeUnderruns++;
        }
        if (replayedFrame) {
            if (stats != NULL) {
                stats->elasticReplays++;
            }
        }
    }
    _outputFrameLoaded = true;
}

- (void)loadNextOutputFrameIfNeededWithStats:(OpenA8DJOutputFillStats *)stats
{
    if (!_outputFrameLoaded || _outputByteInFrame == 0) {
        [self loadNextOutputFrameWithStats:stats];
    }
}

- (void)fillPlaybackBytes:(uint8_t *)bytes
                   length:(NSUInteger)length
              outputStats:(OpenA8DJOutputFillStats *)outStats
{
    if (_spec.dataAlignment != 2) {
        memset(bytes, 0, length);
        if (outStats != NULL) {
            memset(outStats, 0, sizeof(*outStats));
        }
        return;
    }
    OpenA8DJOutputFillStats stats = {0};
    NSUInteger i = 0;
#if OPENA8DJ_ENABLE_UNROLLED_OUTPUT_PACK && OPENA8DJ_OUTPUT_CHECK_OFFSET == 8
    NSUInteger group = 0;
#define OPENA8DJ_LOAD_OUTPUT_FRAME_IF_NEEDED() \
    do { \
        if (!_outputFrameLoaded || _outputByteInFrame == 0) { \
            [self loadNextOutputFrameWithStats:&stats]; \
        } \
    } while (0)
    while (i + (kStreams * kBytesPerSampleUSB) <= length) {
        OPENA8DJ_LOAD_OUTPUT_FRAME_IF_NEEDED();
        bytes[i + 0] = _outputFrameBytes[0][_outputByteInFrame];
        bytes[i + 1] = _outputFrameBytes[1][_outputByteInFrame];
        bytes[i + 2] = _outputFrameBytes[2][_outputByteInFrame];
        bytes[i + 3] = _outputFrameBytes[3][_outputByteInFrame];
        _outputByteInFrame++;
        if (_outputByteInFrame >= kChannelsPerStream * kBytesPerSample) {
            _outputByteInFrame = 0;
        }

        OPENA8DJ_LOAD_OUTPUT_FRAME_IF_NEEDED();
        bytes[i + 4] = _outputFrameBytes[0][_outputByteInFrame];
        bytes[i + 5] = _outputFrameBytes[1][_outputByteInFrame];
        bytes[i + 6] = _outputFrameBytes[2][_outputByteInFrame];
        bytes[i + 7] = _outputFrameBytes[3][_outputByteInFrame];
        _outputByteInFrame++;
        if (_outputByteInFrame >= kChannelsPerStream * kBytesPerSample) {
            _outputByteInFrame = 0;
        }

        uint8_t checkLowBit = (uint8_t)((~group) & 1);
        bytes[i + 8] = checkLowBit;
        bytes[i + 9] = (uint8_t)(2u | checkLowBit);
        bytes[i + 10] = (uint8_t)(4u | checkLowBit);
        bytes[i + 11] = (uint8_t)(6u | checkLowBit);

        OPENA8DJ_LOAD_OUTPUT_FRAME_IF_NEEDED();
        bytes[i + 12] = _outputFrameBytes[0][_outputByteInFrame];
        bytes[i + 13] = _outputFrameBytes[1][_outputByteInFrame];
        bytes[i + 14] = _outputFrameBytes[2][_outputByteInFrame];
        bytes[i + 15] = _outputFrameBytes[3][_outputByteInFrame];
        _outputByteInFrame++;
        if (_outputByteInFrame >= kChannelsPerStream * kBytesPerSample) {
            _outputByteInFrame = 0;
        }

        i += kStreams * kBytesPerSampleUSB;
        group++;
    }
    while (i < length) {
        if ((i % (kStreams * kBytesPerSampleUSB)) == OPENA8DJ_OUTPUT_CHECK_OFFSET) {
            for (uint32_t stream = 0; stream < kStreams && i < length; stream++, i++) {
                bytes[i] = Mode2CheckByte(stream, i);
            }
            continue;
        }

        OPENA8DJ_LOAD_OUTPUT_FRAME_IF_NEEDED();
        for (uint32_t stream = 0; stream < kStreams && i < length; stream++, i++) {
            bytes[i] = _outputFrameBytes[stream][_outputByteInFrame];
        }
        _outputByteInFrame++;
        if (_outputByteInFrame >= kChannelsPerStream * kBytesPerSample) {
            _outputByteInFrame = 0;
        }
    }
#undef OPENA8DJ_LOAD_OUTPUT_FRAME_IF_NEEDED
#else
    while (i < length) {
        if ((i % (kStreams * kBytesPerSampleUSB)) == OPENA8DJ_OUTPUT_CHECK_OFFSET) {
            for (uint32_t stream = 0; stream < kStreams && i < length; stream++, i++) {
                bytes[i] = Mode2CheckByte(stream, i);
            }
            continue;
        }

        [self loadNextOutputFrameIfNeededWithStats:&stats];
        for (uint32_t stream = 0; stream < kStreams && i < length; stream++, i++) {
            bytes[i] = _outputFrameBytes[stream][_outputByteInFrame];
        }
        _outputByteInFrame++;
        if (_outputByteInFrame >= kChannelsPerStream * kBytesPerSample) {
            _outputByteInFrame = 0;
        }
    }
#endif
    if (outStats != NULL) {
        *outStats = stats;
    }
    [self accumulateOutputFillStats:&stats force:NO];
}

- (void)workerLoop
{
    if ([self captureISOEnabled]) {
        [self queueInitialCaptureTransfers];
#if OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC
    } else {
        [self fillPlaybackQueue];
#elif OPENA8DJ_PLAYBACK_CAPTURE_PACED && OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
        [self fillPlaybackQueue];
#endif
    }
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED
    USBTrace("isoc async pipeline started captureDepth=%u playback=capture-paced",
             kCaptureQueueDepth);
#else
    USBTrace("isoc async pipeline started captureDepth=%u playback=prefill-on-output target=%u max=%u",
             kCaptureQueueDepth,
             kPlaybackQueueTarget,
             kPlaybackQueueMax);
#endif
}

- (BOOL)captureISOEnabled
{
#if OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC
    return atomic_load(&_inputDecodeActive);
#else
    return YES;
#endif
}

- (void)queueInitialCaptureTransfers
{
    for (uint32_t transfer = 0; transfer < kCaptureQueueDepth; transfer++) {
        if (!atomic_load(&_streaming) || ![self captureISOEnabled] ||
            _captureRetryScheduled || atomic_load(&_captureTransfersInFlight) >= kCaptureQueueDepth) {
            break;
        }
        [self queueCaptureTransfer];
    }
}

// A failed submit leaves a vacancy. Refill the queue once per delay, regardless
// of how many vacancies or completions are outstanding.
- (void)scheduleCaptureRetry
{
    if (_captureRetryScheduled || !atomic_load(&_streaming)) {
        return;
    }
    _captureRetryScheduled = YES;
    enum { initialDelayMs = 4, maximumDelayMs = 64 };
    uint32_t delayMs = _captureRetryDelayMs;
    _captureRetryDelayMs = delayMs == 0 ? initialDelayMs :
        delayMs < maximumDelayMs ? delayMs * 2 : maximumDelayMs;
    uint_fast64_t generation = atomic_load(&_streamGeneration);
    __weak OpenA8DJUSBEngine *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, _captureRetryDelayMs * NSEC_PER_MSEC), _queue, ^{
        OpenA8DJUSBEngine *engine = weakSelf;
        if (engine != nil && atomic_load(&engine->_streaming) &&
            atomic_load(&engine->_streamGeneration) == generation) {
            engine->_captureRetryScheduled = NO;
            [engine queueInitialCaptureTransfers];
        }
    });
}

- (void)queueCaptureTransfer
{
    if (!atomic_load(&_streaming) || _capturePipe == nil || ![self captureISOEnabled] ||
        _captureRetryScheduled || atomic_load(&_captureTransfersInFlight) >= kCaptureQueueDepth) {
        return;
    }
    uint32_t requests[kCaptureIsoFramesPerTransfer];
    for (uint32_t frame = 0; frame < kCaptureIsoFramesPerTransfer; frame++) {
        requests[frame] = kIsoBytesPerFrame;
    }

    OpenA8DJIsoTransfer *transfer = [self checkoutTransferFromPool:_captureTransferPool
                                                          requests:requests
                                                             count:kCaptureIsoFramesPerTransfer
                                                         nextIndex:&_captureTransferPoolCursor
                                                    fallbackOffset:offsetof(OpenA8DJStreamStatsPayload,
                                                                            captureTransferPoolFallbackAllocations)];
    if (transfer == nil) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, captureQueueFailures)
                               value:1];
        [self scheduleCaptureRetry];
        return;
    }
    IOUSBHostIsochronousTransaction *transactions = transfer.transactions.mutableBytes;
#if OPENA8DJ_REUSE_ISOC_COMPLETION_HANDLERS
    OpenA8DJIsoCompletionHandler completionHandler = transfer.captureCompletionHandler;
#else
    OpenA8DJIsoCompletionHandler completionHandler = nil;
#endif
#if OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
    __unsafe_unretained OpenA8DJUSBEngine *rawSelf = self;
#else
    __weak OpenA8DJUSBEngine *weakSelf = self;
#endif
    if (completionHandler == nil) {
        completionHandler = ^(IOReturn status, IOUSBHostIsochronousTransaction *transactionList) {
#if OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
            OpenA8DJUSBEngine *engine = rawSelf;
            if (engine != nil) {
                [engine handleCaptureTransfer:transfer
                                      status:status
                                transactions:transactionList];
            }
#else
            OpenA8DJUSBEngine *strongSelf = weakSelf;
            if (strongSelf != nil) {
                [strongSelf handleCaptureTransfer:transfer
                                           status:status
                                     transactions:transactionList];
            }
#endif
        };
    }
    NSError *error = nil;
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    [self recordTransferLedgerEvent:kTransferLedgerCaptureQueue
                            transfer:transfer
                    firstFrameNumber:0
                             inFlight:kCaptureQueueDepth
                          statusValue:(uint32_t)kIOReturnInvalid
                       transferBytes:(uint64_t)transfer.data.length
                      completedBytes:0
                  failedTransactions:0
                   shortTransactions:0
                          outputStats:NULL];
#endif
    atomic_fetch_add_explicit(&_captureSubmitAttemptsAtomic, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&_captureTransfersInFlight, 1, memory_order_acq_rel);
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathCaptureEnqueueStartTime = mach_absolute_time();
#endif
    BOOL queued = [self submitCaptureTransfer:transfer
                                  transactions:transactions
                             completionHandler:completionHandler
                                          error:&error];
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathCaptureEnqueueEndTime = mach_absolute_time();
    if (hotPathCaptureEnqueueEndTime > hotPathCaptureEnqueueStartTime) {
        [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureEnqueueTicksMin)
                              maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureEnqueueTicksMax)
                              sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureEnqueueTicksSum)
                          samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureEnqueueTicksSamples)
                                  delta:hotPathCaptureEnqueueEndTime - hotPathCaptureEnqueueStartTime];
    }
#endif
    if (!queued) {
        atomic_fetch_sub_explicit(&_captureTransfersInFlight, 1, memory_order_acq_rel);
        [self releasePooledTransfer:transfer];
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, captureQueueFailures)
                               value:1];
#if OPENA8DJ_ENABLE_TRACE
        _debugCaptureQueueFailures++;
#endif
        USBTrace("isoc IN queue failed: %s", NSErrorText(error));
        [self scheduleCaptureRetry];
        return;
    }
    atomic_fetch_add_explicit(&_captureTransfersSubmittedAtomic, 1, memory_order_relaxed);
}

- (BOOL)submitCaptureTransfer:(OpenA8DJIsoTransfer *)transfer
                  transactions:(IOUSBHostIsochronousTransaction *)transactions
             completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                          error:(NSError **)error
{
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (kPreparedRuntimeCaptureEnabled) {
        return [self enqueuePreparedCaptureSubmitWithTransfer:transfer
                                                 transactions:transactions
                                            completionHandler:completionHandler
                                                         error:error];
    }
#endif
    return [_capturePipe enqueueIORequestWithData:transfer.data
                                 transactionList:transactions
                            transactionListCount:transfer.transactionCount
                                firstFrameNumber:0
                                         options:IOUSBHostIsochronousTransferOptionsNone
                                           error:error
                               completionHandler:completionHandler];
}

- (BOOL)enqueuePreparedCaptureSubmitWithTransfer:(OpenA8DJIsoTransfer *)transfer
                                    transactions:(IOUSBHostIsochronousTransaction *)transactions
                               completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                                            error:(NSError **)error
{
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (_preparedRuntimeBridge == NULL ||
        transfer.transactionCount != kCaptureIsoFramesPerTransfer ||
        (transfer.transactionCount % kIsoFramesPerTransfer) != 0) {
        return NO;
    }
    uint64_t firstSequence =
        atomic_load_explicit(&_captureTransfersSubmittedAtomic, memory_order_relaxed) *
        (uint64_t)kPreparedUsbSlotsPerSubmit;
    OpenA8DJPreparedRuntimeSubmit submit = OpenA8DJPreparedRuntimeBridgeQueueSubmit(
        _preparedRuntimeBridge,
        kOpenA8DJPreparedRuntimeDirectionCapture,
        firstSequence,
        firstSequence * (uint64_t)kIsoFramesPerTransfer,
        (uint64_t)(transfer.transactionCount / kIsoFramesPerTransfer),
        (uint64_t)transfer.transactionCount,
        (uint64_t)transfer.data.length);
    if (!submit.accepted) {
        return NO;
    }
    transfer.preparedRuntimeHandle = submit.handle;
    transfer.preparedRuntimeHandleValid = YES;
    BOOL queued = [_capturePipe enqueueIORequestWithData:transfer.data
                                         transactionList:transactions
                                    transactionListCount:transfer.transactionCount
                                        firstFrameNumber:0
                                                 options:IOUSBHostIsochronousTransferOptionsNone
                                                   error:error
                                       completionHandler:completionHandler];
    if (!queued) {
        (void)OpenA8DJPreparedRuntimeBridgeComplete(_preparedRuntimeBridge,
                                                    transfer.preparedRuntimeHandle);
        transfer.preparedRuntimeHandleValid = NO;
    }
    return queued;
#else
    return [_capturePipe enqueueIORequestWithData:transfer.data
                                 transactionList:transactions
                            transactionListCount:transfer.transactionCount
                                firstFrameNumber:0
                                         options:IOUSBHostIsochronousTransferOptionsNone
                                           error:error
                               completionHandler:completionHandler];
#endif
}

- (void)handleCaptureTransfer:(OpenA8DJIsoTransfer *)transfer
                        status:(IOReturn)status
                  transactions:(IOUSBHostIsochronousTransaction *)transactions
{
    uint64_t captureCompletionTime = mach_absolute_time();
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (transfer.preparedRuntimeHandleValid) {
        (void)OpenA8DJPreparedRuntimeBridgeComplete(_preparedRuntimeBridge,
                                                    transfer.preparedRuntimeHandle);
        transfer.preparedRuntimeHandleValid = NO;
    }
#endif
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathCaptureStartTime = captureCompletionTime;
    uint64_t hotPathDecodeTicks = 0;
    uint64_t hotPathRequeueTicks = 0;
#endif
    uint64_t captureCompletionDelta = 0;
    if (_lastCaptureCompletionHostTime != 0 && captureCompletionTime > _lastCaptureCompletionHostTime) {
        captureCompletionDelta = captureCompletionTime - _lastCaptureCompletionHostTime;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
        CadenceRecordOutlier(&_cadenceDiagnostics.captureCompletionDeltaOutliers,
                             &_cadenceDiagnostics.captureCompletionDeltaOutlierMax,
                             &_cadenceDiagnostics.captureCompletionDeltaOutlierSum,
                             captureCompletionDelta,
                             ExpectedCaptureIsoTransferTicks());
#endif
    }
    _lastCaptureCompletionHostTime = captureCompletionTime;

    double sampleRate = _sampleRate;
    uint32_t expectedBytes = CalculateBytesPerPacket(&_spec, sampleRate);
    uint32_t alternateBytes = AlternateCapturePacketBytes(&_spec, sampleRate);
    uint64_t captureTransactions = 0;
    uint64_t captureByteCount = 0;
    uint64_t failedTransactions = 0;
    uint64_t statusFailures = 0;
    uint64_t zeroCompleteTransactions = 0;
    uint64_t expectedTransactions = 0;
    uint64_t alternateTransactions = 0;
    uint64_t otherByteCountTransactions = 0;
    uint64_t filteredTransactions = 0;
    uint64_t shortTransfers = 0;
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && !OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
    uint32_t playbackRequests[kCaptureIsoFramesPerTransfer];
    NSUInteger playbackRequestCount = 0;
#endif
#if OPENA8DJ_ENABLE_TRACE
    uint32_t minCompleteCount = UINT32_MAX;
    uint32_t maxCompleteCount = 0;
    uint32_t traceFailedTransactions = 0;
    uint32_t traceFilteredTransactions = 0;
#endif

    if (status == kIOReturnSuccess && transactions != NULL && atomic_load(&_streaming)) {
        const uint8_t *captureBytes = transfer.data.bytes;
        NSUInteger captureLength = transfer.data.length;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
        uint64_t captureLayoutSignature = 0;
#endif
        for (NSUInteger frame = 0; frame < transfer.transactionCount; frame++) {
            IOUSBHostIsochronousTransaction *transaction = &transactions[frame];
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
            CadenceRecordRange(&_cadenceDiagnostics.captureRequestCount, transaction->requestCount);
            CadenceRecordRange(&_cadenceDiagnostics.captureCompleteCount, transaction->completeCount);
            CadenceRecordRange(&_cadenceDiagnostics.captureOffset, transaction->offset);
            captureLayoutSignature = LayoutSignatureStep(captureLayoutSignature,
                                                         transaction->requestCount,
                                                         transaction->completeCount,
                                                         transaction->offset);
            if (transaction->timeStamp == 0) {
                atomic_fetch_add(&_cadenceDiagnostics.captureUSBTimestampZero, 1);
            } else if (_lastCaptureTransactionUSBTime != 0) {
                if (transaction->timeStamp > _lastCaptureTransactionUSBTime) {
                    CadenceRecordRange(&_cadenceDiagnostics.captureUSBTimestampDelta,
                                       transaction->timeStamp - _lastCaptureTransactionUSBTime);
                } else if (transaction->timeStamp == _lastCaptureTransactionUSBTime) {
                    atomic_fetch_add(&_cadenceDiagnostics.captureUSBTimestampRepeated, 1);
                } else {
                    atomic_fetch_add(&_cadenceDiagnostics.captureUSBTimestampOutOfOrder, 1);
                }
            }
            if (transaction->timeStamp != 0) {
                _lastCaptureTransactionUSBTime = transaction->timeStamp;
            }
#endif
            if (transaction->status != kIOReturnSuccess) {
                statusFailures++;
                failedTransactions++;
#if OPENA8DJ_ENABLE_TRACE
                traceFailedTransactions++;
#endif
                continue;
            }
            if (transaction->completeCount == 0) {
                zeroCompleteTransactions++;
                failedTransactions++;
                continue;
            }

            uint32_t count = transaction->completeCount;
            NSUInteger offset = transaction->offset;
            if (count > transaction->requestCount ||
                offset > captureLength || count > captureLength - offset) {
                failedTransactions++;
#if OPENA8DJ_ENABLE_TRACE
                traceFailedTransactions++;
#endif
                continue;
            }

#if OPENA8DJ_ENABLE_TRACE
            if (count < minCompleteCount) minCompleteCount = count;
            if (count > maxCompleteCount) maxCompleteCount = count;
#endif
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && !OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL && !OPENA8DJ_VALID_CAPTURE_OUT_LAYOUT
            if (alternateBytes == 0 && playbackRequestCount < kCaptureIsoFramesPerTransfer) {
                playbackRequests[playbackRequestCount++] = count;
            }
#endif
            /* In fractional mode accept both whole-frame packet sizes. */
            if (count != expectedBytes && count != alternateBytes) {
                otherByteCountTransactions++;
                filteredTransactions++;
                if (count < expectedBytes) {
                    shortTransfers++;
                }
#if OPENA8DJ_ENABLE_TRACE
                traceFilteredTransactions++;
#endif
                continue;
            }
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && !OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
            if ((OPENA8DJ_VALID_CAPTURE_OUT_LAYOUT || alternateBytes != 0) &&
                playbackRequestCount < kCaptureIsoFramesPerTransfer) {
                playbackRequests[playbackRequestCount++] = count;
            }
#endif
            if (count == alternateBytes) {
                alternateTransactions++;
            }
            expectedTransactions++;
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
            [self appendDiagnosticPackedInputBytes:captureBytes + transaction->offset length:count];
#endif
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
            uint64_t hotPathDecodeStartTime = mach_absolute_time();
#endif
            uint32_t decodedFrames = [self decodeCaptureBytes:captureBytes + transaction->offset
                                                      length:count
                                                   timestamp:transaction->timeStamp];
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
            uint64_t hotPathDecodeEndTime = mach_absolute_time();
            if (hotPathDecodeEndTime > hotPathDecodeStartTime) {
                hotPathDecodeTicks += hotPathDecodeEndTime - hotPathDecodeStartTime;
            }
#endif
            [self updateClockAnchorWithUSBTime:transaction->timeStamp decodedFrames:decodedFrames];
            captureTransactions++;
            captureByteCount += count;
        }
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
        if (captureLayoutSignature != 0) {
            atomic_fetch_add(&_cadenceDiagnostics.captureLayoutSignatureSum, captureLayoutSignature);
        }
#endif
    } else if (atomic_load(&_streaming) && status != kIOReturnAborted) {
        failedTransactions++;
        USBTrace("isoc IN complete status=0x%08x", status);
    }

#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    [self recordTransferLedgerEvent:kTransferLedgerCaptureComplete
                            transfer:transfer
                    firstFrameNumber:0
                             inFlight:kCaptureQueueDepth
                          statusValue:(uint32_t)status
                       transferBytes:(uint64_t)transfer.data.length
                      completedBytes:captureByteCount
                  failedTransactions:failedTransactions
                   shortTransactions:shortTransfers
                          outputStats:NULL];
#endif

#if OPENA8DJ_ENABLE_TRACE
    _debugCaptureTransfers++;
    if ((_debugCaptureTransfers % 256) == 1) {
        uint32_t ringFrames = OutputTimelineAvailable(&_outputTimeline);
        USBTrace("isoc stats cap=%llu play=%llu rate=%.0f outflight=%u minmax=%u/%u written=%llu read=%llu underruns=%llu peak=%.6f gain=%.3f ring=%u bytepos=%u outbytes=%llu outfail=%llu outshort=%llu failtx=%u filtered=%u qfail=%llu/%llu",
                 _debugCaptureTransfers,
                 _debugPlaybackTransfers,
                 _sampleRate,
                 atomic_load(&_playbackTransfersInFlight),
                 minCompleteCount == UINT32_MAX ? 0 : minCompleteCount,
                 maxCompleteCount,
                 _debugOutputFramesWritten,
                 _debugOutputFramesRead,
                 _debugOutputUnderruns,
                 _debugOutputPeak,
                 (double)OPENA8DJ_OUTPUT_GAIN,
                 ringFrames,
                 _outputByteInFrame,
                 _debugPlaybackBytes,
                 _debugPlaybackTransactionFailures,
                 _debugPlaybackShortTransfers,
                 traceFailedTransactions,
                 traceFilteredTransactions,
                 _debugCaptureQueueFailures,
                 _debugPlaybackQueueFailures);
        USBTrace("mode2 checks groups=%llu inputCheckErrors=%llu outputPanicFlags=%llu outputStartByte=%u",
                 _debugCaptureCheckGroups,
                 _debugInputCheckErrors,
                 _debugOutputPanicFlags,
                 (unsigned)OPENA8DJ_OUTPUT_START_BYTE);
    }
#endif

    uint64_t captureToPlaybackQueueDelta = 0;
    atomic_fetch_add_explicit(&_captureTransfersCompletedAtomic, 1, memory_order_relaxed);
    if (alternateBytes != 0) {
        atomic_fetch_add_explicit(&_captureNominalSizeTransactions,
                                  expectedTransactions - alternateTransactions, memory_order_relaxed);
        atomic_fetch_add_explicit(&_captureAlternateSizeTransactions,
                                  alternateTransactions, memory_order_relaxed);
        atomic_fetch_add_explicit(&_captureRejectedSizeTransactions,
                                  filteredTransactions, memory_order_relaxed);
    }
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && !OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
    if (playbackRequestCount > 0 && atomic_load(&_streaming)) {
        uint64_t playbackQueueTime = mach_absolute_time();
        if (playbackQueueTime > captureCompletionTime) {
            captureToPlaybackQueueDelta = playbackQueueTime - captureCompletionTime;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
            CadenceRecordOutlier(&_cadenceDiagnostics.captureToPlaybackQueueDeltaOutliers,
                                 &_cadenceDiagnostics.captureToPlaybackQueueDeltaOutlierMax,
                                 &_cadenceDiagnostics.captureToPlaybackQueueDeltaOutlierSum,
                                 captureToPlaybackQueueDelta,
                                 ExpectedCaptureIsoTransferTicks());
#endif
        }
    }
#elif OPENA8DJ_PLAYBACK_CAPTURE_PACED && OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
    if (atomic_load(&_streaming)) {
        uint64_t playbackQueueTime = mach_absolute_time();
        if (playbackQueueTime > captureCompletionTime) {
            captureToPlaybackQueueDelta = playbackQueueTime - captureCompletionTime;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
            CadenceRecordOutlier(&_cadenceDiagnostics.captureToPlaybackQueueDeltaOutliers,
                                 &_cadenceDiagnostics.captureToPlaybackQueueDeltaOutlierMax,
                                 &_cadenceDiagnostics.captureToPlaybackQueueDeltaOutlierSum,
                                 captureToPlaybackQueueDelta,
                                 ExpectedCaptureIsoTransferTicks());
#endif
        }
    }
#endif

#if OPENA8DJ_ENABLE_HOT_STREAM_STATS
    uint64_t captureStatsInterval = OPENA8DJ_HOT_STREAM_STATS_INTERVAL < 1 ? 1 : OPENA8DJ_HOT_STREAM_STATS_INTERVAL;
    uint64_t captureStatsCounter = atomic_fetch_add(&_captureHotStreamStatsCounter, 1) + 1;
    if (captureStatsInterval == 1 || (captureStatsCounter % captureStatsInterval) == 0) {
#if OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
        AtomicTimingRecord(&_atomicStreamStats.captureCompletionDelta, captureCompletionDelta);
        AtomicTimingRecord(&_atomicStreamStats.captureToPlaybackQueueDelta, captureToPlaybackQueueDelta);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureTransfers,
                                  1,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureTransactions,
                                  captureTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureBytes,
                                  captureByteCount,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureTransactionFailures,
                                  failedTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureStatusFailures,
                                  statusFailures,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureZeroCompleteTransactions,
                                  zeroCompleteTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureExpectedTransactions,
                                  expectedTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureOtherByteCountTransactions,
                                  otherByteCountTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.filteredCaptureTransactions,
                                  filteredTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.captureShortTransfers,
                                  shortTransfers,
                                  memory_order_relaxed);
#else
        pthread_mutex_lock(&_streamStatsMutex);
        StreamStatsAddTimingLocked(&_streamStats,
                                   offsetof(OpenA8DJStreamStatsPayload, captureCompletionDeltaMin),
                                   offsetof(OpenA8DJStreamStatsPayload, captureCompletionDeltaMax),
                                   offsetof(OpenA8DJStreamStatsPayload, captureCompletionDeltaSum),
                                   offsetof(OpenA8DJStreamStatsPayload, captureCompletionDeltaSamples),
                                   captureCompletionDelta);
        StreamStatsAddTimingLocked(&_streamStats,
                                   offsetof(OpenA8DJStreamStatsPayload, captureToPlaybackQueueDeltaMin),
                                   offsetof(OpenA8DJStreamStatsPayload, captureToPlaybackQueueDeltaMax),
                                   offsetof(OpenA8DJStreamStatsPayload, captureToPlaybackQueueDeltaSum),
                                   offsetof(OpenA8DJStreamStatsPayload, captureToPlaybackQueueDeltaSamples),
                                   captureToPlaybackQueueDelta);
        _streamStats.captureTransfers += 1;
        _streamStats.captureTransactions += captureTransactions;
        _streamStats.captureBytes += captureByteCount;
        _streamStats.captureTransactionFailures += failedTransactions;
        _streamStats.captureStatusFailures += statusFailures;
        _streamStats.captureZeroCompleteTransactions += zeroCompleteTransactions;
        _streamStats.captureExpectedTransactions += expectedTransactions;
        _streamStats.captureOtherByteCountTransactions += otherByteCountTransactions;
        _streamStats.filteredCaptureTransactions += filteredTransactions;
        _streamStats.captureShortTransfers += shortTransfers;
        pthread_mutex_unlock(&_streamStatsMutex);
#endif
    }
#else
    (void)captureCompletionDelta;
    (void)captureToPlaybackQueueDelta;
    (void)captureTransactions;
    (void)captureByteCount;
    (void)failedTransactions;
    (void)statusFailures;
    (void)zeroCompleteTransactions;
    (void)expectedTransactions;
    (void)otherByteCountTransactions;
    (void)filteredTransactions;
    (void)shortTransfers;
#endif

#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && !OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
#if OPENA8DJ_QUEUE_PLAYBACK_BEFORE_CAPTURE_REQUEUE
    if (playbackRequestCount > 0 && atomic_load(&_streaming)) {
        // Duplicating a fractional layout to build lead changes the sample cadence.
        if (alternateBytes != 0 || kCapturePacedOutputLead <= 1) {
            (void)[self queueCapturePacedPlaybackWithRequests:playbackRequests count:playbackRequestCount];
        } else {
            uint32_t desiredLead = kCapturePacedOutputLead;
            if (desiredLead > kPlaybackQueueMax) {
                desiredLead = kPlaybackQueueMax;
            }
            for (uint32_t queued = 0; queued < desiredLead && atomic_load(&_streaming); queued++) {
                if (atomic_load(&_playbackTransfersInFlight) >= desiredLead) {
                    break;
                }
                if (![self queuePlaybackWithRequests:playbackRequests count:playbackRequestCount]) {
                    break;
                }
            }
        }
    }
#endif
#endif

    atomic_fetch_sub_explicit(&_captureTransfersInFlight, 1, memory_order_acq_rel);
    [self releasePooledTransfer:transfer];
    if (atomic_load(&_streaming) && [self captureISOEnabled]) {
        if (expectedTransactions > 0) {
            _captureRetryDelayMs = 0;
        } else if (status != kIOReturnSuccess) {
            [self scheduleCaptureRetry];
        }
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
        uint64_t hotPathRequeueStartTime = mach_absolute_time();
#endif
        [self queueCaptureTransfer];
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
        uint64_t hotPathRequeueEndTime = mach_absolute_time();
        if (hotPathRequeueEndTime > hotPathRequeueStartTime) {
            hotPathRequeueTicks = hotPathRequeueEndTime - hotPathRequeueStartTime;
        }
#endif
    }
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
    if (atomic_load(&_streaming)) {
        [self fillPlaybackQueue];
    }
#endif
#if OPENA8DJ_PLAYBACK_CAPTURE_PACED && !OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL && !OPENA8DJ_QUEUE_PLAYBACK_BEFORE_CAPTURE_REQUEUE
    if (playbackRequestCount > 0 && atomic_load(&_streaming)) {
        // Duplicating a fractional layout to build lead changes the sample cadence.
        if (alternateBytes != 0 || kCapturePacedOutputLead <= 1) {
            (void)[self queueCapturePacedPlaybackWithRequests:playbackRequests count:playbackRequestCount];
        } else {
            uint32_t desiredLead = kCapturePacedOutputLead;
            if (desiredLead > kPlaybackQueueMax) {
                desiredLead = kPlaybackQueueMax;
            }
            for (uint32_t queued = 0; queued < desiredLead && atomic_load(&_streaming); queued++) {
                if (atomic_load(&_playbackTransfersInFlight) >= desiredLead) {
                    break;
                }
                if (![self queuePlaybackWithRequests:playbackRequests count:playbackRequestCount]) {
                    break;
                }
            }
        }
    }
#endif
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathCaptureEndTime = mach_absolute_time();
    if (hotPathCaptureEndTime > hotPathCaptureStartTime) {
        [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureHandlerTicksMin)
                              maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureHandlerTicksMax)
                              sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureHandlerTicksSum)
                          samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureHandlerTicksSamples)
                                  delta:hotPathCaptureEndTime - hotPathCaptureStartTime];
    }
    [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureDecodeTicksMin)
                          maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureDecodeTicksMax)
                          sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureDecodeTicksSum)
                      samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureDecodeTicksSamples)
                              delta:hotPathDecodeTicks];
    [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureRequeueTicksMin)
                          maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureRequeueTicksMax)
                          sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureRequeueTicksSum)
                      samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathCaptureRequeueTicksSamples)
                              delta:hotPathRequeueTicks];
#endif
}

// Only the USB queue owns the packed playback state.
- (BOOL)resetPlaybackPreparationIfPending
{
    if (!atomic_exchange_explicit(&_idlePlaybackResetPending, false, memory_order_acq_rel)) {
        return NO;
    }
    memset(_outputFrameBytes, 0, sizeof(_outputFrameBytes));
    memset(_outputLastFrame, 0, sizeof(_outputLastFrame));
    _outputByteInFrame = OPENA8DJ_OUTPUT_START_BYTE;
    atomic_store_explicit(&_publishedOutputByteInFrame, _outputByteInFrame, memory_order_relaxed);
    _outputFrameLoaded = false;
    _outputPlaybackPrimed = false;
    _outputHasStartedPlayback = false;
    _outputLastFrameValid = false;
    _outputReplayRunFrames = 0;
    _outputElasticCorrectionCountdown = 0;
    _outputPrefetchIndex = 0;
    _outputPrefetchCount = 0;
    return YES;
}

- (void)resyncPlaybackSchedule
{
    _playbackScheduleValid = false;
    _nextPlaybackFrameNumber = 0;
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    atomic_store(&_preparedPlaybackSequenceAtomic, 0);
#endif
    [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackReschedules)
                           value:1];
}

- (uint64_t)nextPlaybackFirstFrameNumberForCount:(NSUInteger)count
{
#if OPENA8DJ_ENABLE_EXPLICIT_ISOC_SCHEDULING
    if (_interface == nil ||
        count == 0 ||
        !atomic_load(&_playbackUseExplicitScheduling)) {
        return 0;
    }
    uint64_t currentFrame = 0;
    uint64_t currentHostTime = 0;
    if ([self sampleStableUSBFrame:&currentFrame hostTime:&currentHostTime]) {
        [self updateUSBFrameClockWithFrame:currentFrame hostTime:currentHostTime];
    } else {
        currentFrame = [_interface frameNumberWithTime:NULL];
    }
    if (currentFrame == 0) {
        return 0;
    }
    uint64_t minimumFrame = currentFrame + kPlaybackScheduleLeadFrames;
    uint64_t maximumFrame = currentFrame + kPlaybackScheduleMaxLeadFrames;
    if (!_playbackScheduleValid ||
        _nextPlaybackFrameNumber < minimumFrame ||
        _nextPlaybackFrameNumber > maximumFrame) {
        if (_playbackScheduleValid) {
            [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackScheduleOutOfWindow)
                                   value:1];
        }
        _playbackScheduleValid = true;
        _nextPlaybackFrameNumber = minimumFrame;
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackScheduleResets)
                               value:1];
    }
    uint64_t firstFrame = atomic_load_explicit(&_nextPlaybackFrameNumber, memory_order_relaxed);
    atomic_store_explicit(&_nextPlaybackFrameNumber, firstFrame + count, memory_order_relaxed);
    return firstFrame;
#else
    (void)count;
    return 0;
#endif
}

- (void)disableExplicitPlaybackScheduling
{
    if (atomic_exchange(&_playbackUseExplicitScheduling, false)) {
        _playbackScheduleValid = false;
        _nextPlaybackFrameNumber = 0;
        atomic_store(&_playbackScheduleFailureStreak, 0);
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackScheduleFallbacks)
                               value:1];
    }
}

- (void)recordPlaybackScheduleStatus:(IOReturn)status
{
    if (status == kIOReturnIsoTooOld) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackScheduleTooOld)
                               value:1];
        [self resyncPlaybackSchedule];
    } else if (status == kIOReturnIsoTooNew) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackScheduleTooNew)
                               value:1];
        [self resyncPlaybackSchedule];
    } else {
        return;
    }

    if (atomic_load(&_playbackUseExplicitScheduling)) {
        unsigned int failureStreak = atomic_fetch_add(&_playbackScheduleFailureStreak, 1) + 1;
        if (failureStreak >= kPlaybackScheduleFallbackThreshold) {
            [self disableExplicitPlaybackScheduling];
        }
    }
}

- (void)fillPlaybackQueue
{
    if (!atomic_load(&_streaming) || _playbackPipe == nil) {
        return;
    }

#if !OPENA8DJ_PLAYBACK_CAPTURE_PACED || OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC || OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
    uint32_t requestBytes = CalculateBytesPerPacket(&_spec, _sampleRate);
    if (requestBytes == 0) {
        return;
    }
    uint32_t framesPerTransfer =
        (uint32_t)(((uint64_t)requestBytes * (uint64_t)kPlaybackIsoFramesPerTransfer) /
                   (uint64_t)kOutputUSBBytesPerFrame);
    if (framesPerTransfer == 0) {
        return;
    }
#endif

    for (uint32_t attempt = 0; attempt < kPlaybackQueueTarget; attempt++) {
        uint32_t inFlight = atomic_load(&_playbackTransfersInFlight);
        if (inFlight >= kPlaybackQueueTarget || inFlight >= kPlaybackQueueMax) {
            return;
        }
#if !OPENA8DJ_PLAYBACK_CAPTURE_PACED || OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC || OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
        if (OutputTimelineAvailable(&_outputTimeline) < framesPerTransfer) {
            return;
        }
#endif
        if (![self queuePlaybackTransfer]) {
            return;
        }
    }
}

- (BOOL)queuePlaybackTransfer
{
    uint32_t requestBytes = CalculateBytesPerPacket(&_spec, _sampleRate);
    if (requestBytes == 0) {
        return NO;
    }

    uint32_t requests[kPlaybackIsoFramesPerTransfer];
    for (uint32_t frame = 0; frame < kPlaybackIsoFramesPerTransfer; frame++) {
        requests[frame] = requestBytes;
    }
    return [self queuePlaybackWithRequests:requests count:kPlaybackIsoFramesPerTransfer];
}

- (BOOL)queueCapturePacedPlaybackWithRequests:(const uint32_t *)requests count:(NSUInteger)count
{
    if (requests == NULL || count == 0) {
        return NO;
    }

#if OPENA8DJ_IDLE_PLAYBACK_GATE
    if (atomic_load_explicit(&_idlePlaybackGateActive, memory_order_acquire)) {
        return YES;
    }
    if ([self resetPlaybackPreparationIfPending]) {
        _pendingPlaybackRequestCount = 0;
    }
#endif
    while (count > 0) {
        if (_pendingPlaybackRequestCount > 0) {
            NSUInteger room = kPlaybackIsoFramesPerTransfer - _pendingPlaybackRequestCount;
            NSUInteger take = count < room ? count : room;
            memcpy(&_pendingPlaybackRequests[_pendingPlaybackRequestCount],
                   requests,
                   take * sizeof(requests[0]));
            _pendingPlaybackRequestCount += take;
            requests = &requests[take];
            count -= take;

            if (_pendingPlaybackRequestCount < kPlaybackIsoFramesPerTransfer) {
                continue;
            }
            BOOL queued = [self queuePlaybackWithRequests:_pendingPlaybackRequests
                                                    count:kPlaybackIsoFramesPerTransfer];
            _pendingPlaybackRequestCount = 0;
            if (!queued) {
                return NO;
            }
            continue;
        }

        NSUInteger offset = 0;
        while (offset + kPlaybackIsoFramesPerTransfer <= count) {
            if (![self queuePlaybackWithRequests:&requests[offset] count:kPlaybackIsoFramesPerTransfer]) {
                return NO;
            }
            offset += kPlaybackIsoFramesPerTransfer;
        }
        if (offset == count) {
            return YES;
        }
        requests = &requests[offset];
        count -= offset;
        memcpy(_pendingPlaybackRequests, requests, count * sizeof(requests[0]));
        _pendingPlaybackRequestCount = count;
        return YES;
    }
    return YES;
}

- (BOOL)queuePlaybackWithRequests:(const uint32_t *)requests count:(NSUInteger)count
{
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackQueueStartTime = mach_absolute_time();
    uint64_t hotPathPlaybackFillTicks = 0;
    uint64_t hotPathPlaybackEnqueueTicks = 0;
#endif
    if (!atomic_load(&_streaming) || _playbackPipe == nil || requests == NULL || count == 0) {
        return NO;
    }
#if OPENA8DJ_IDLE_PLAYBACK_GATE
    if (atomic_load_explicit(&_idlePlaybackGateActive, memory_order_acquire)) {
        return YES;
    }
    if ([self resetPlaybackPreparationIfPending] && _pendingPlaybackRequestCount != 0) {
        _pendingPlaybackRequestCount = 0;
        return YES;
    }
#endif
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    atomic_fetch_add(&_cadenceDiagnostics.playbackQueueAttempts, 1);
#endif
    if (atomic_load(&_playbackTransfersInFlight) >= kPlaybackQueueMax) {
        [self recordPlaybackQueueFailureStatus:kIOReturnNoResources
                                   outputStats:NULL];
#if OPENA8DJ_ENABLE_EXPLICIT_ISOC_SCHEDULING && OPENA8DJ_EXPLICIT_SCHED_FALLBACK_ON_QUEUE_FAILURE
        if (atomic_load(&_playbackUseExplicitScheduling)) {
            [self disableExplicitPlaybackScheduling];
        }
#endif
        return NO;
    }

    OpenA8DJIsoTransfer *transfer = [self checkoutTransferFromPool:_playbackTransferPool
                                                          requests:requests
                                                             count:count
                                                         nextIndex:&_playbackTransferPoolCursor
                                                    fallbackOffset:offsetof(OpenA8DJStreamStatsPayload,
                                                                            playbackTransferPoolFallbackAllocations)];
    if (transfer == nil) {
        return NO;
    }
    uint64_t firstFrameNumber = [self nextPlaybackFirstFrameNumberForCount:count];
    OpenA8DJOutputFillStats outputStats = {0};
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackFillStartTime = mach_absolute_time();
#endif
    [self fillPlaybackBytes:transfer.data.mutableBytes
                     length:transfer.data.length
                outputStats:&outputStats];
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackFillEndTime = mach_absolute_time();
    if (hotPathPlaybackFillEndTime > hotPathPlaybackFillStartTime) {
        hotPathPlaybackFillTicks = hotPathPlaybackFillEndTime - hotPathPlaybackFillStartTime;
    }
#endif
#if OPENA8DJ_ENABLE_PLAYBACK_PAYLOAD_GUARD
    transfer.playbackPayloadLength = transfer.data.length;
    transfer.playbackPayloadDigest = PlaybackPayloadDigest(transfer.data.bytes, transfer.data.length);
#else
    transfer.playbackPayloadLength = 0;
    transfer.playbackPayloadDigest = 0;
#endif

    IOUSBHostIsochronousTransaction *transactions = transfer.transactions.mutableBytes;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    uint64_t playbackLayoutSignature = 0;
    uint64_t requestBytesTotal = 0;
    for (NSUInteger index = 0; index < count; index++) {
        requestBytesTotal += requests[index];
        playbackLayoutSignature = LayoutSignatureStep(playbackLayoutSignature,
                                                      requests[index],
                                                      index,
                                                      requestBytesTotal);
        CadenceRecordRange(&_cadenceDiagnostics.playbackQueueRequestCount, requests[index]);
    }
    CadenceRecordRange(&_cadenceDiagnostics.playbackQueueBytes, (uint64_t)transfer.data.length);
    CadenceRecordRange(&_cadenceDiagnostics.playbackQueueTransactions, (uint64_t)count);
    if (playbackLayoutSignature != 0) {
        atomic_fetch_add(&_cadenceDiagnostics.playbackQueueLayoutSignatureSum, playbackLayoutSignature);
    }
#endif
#if OPENA8DJ_REUSE_ISOC_COMPLETION_HANDLERS
    OpenA8DJIsoCompletionHandler completionHandler = transfer.playbackCompletionHandler;
#else
    OpenA8DJIsoCompletionHandler completionHandler = nil;
#endif
#if OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
    __unsafe_unretained OpenA8DJUSBEngine *rawSelf = self;
#else
    __weak OpenA8DJUSBEngine *weakSelf = self;
#endif
    if (completionHandler == nil) {
        completionHandler = ^(IOReturn status, IOUSBHostIsochronousTransaction *transactionList) {
#if OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
            OpenA8DJUSBEngine *engine = rawSelf;
            if (engine != nil) {
                [engine handlePlaybackTransfer:transfer
                                        status:status
                                  transactions:transactionList];
            }
#else
            OpenA8DJUSBEngine *strongSelf = weakSelf;
            if (strongSelf != nil) {
                [strongSelf handlePlaybackTransfer:transfer
                                            status:status
                                      transactions:transactionList];
            }
#endif
        };
    }
    NSError *error = nil;
    uint32_t inFlightAfterQueue = atomic_fetch_add(&_playbackTransfersInFlight, 1) + 1;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    CadenceRecordRange(&_cadenceDiagnostics.playbackInFlightAtQueue, inFlightAfterQueue);
#else
    (void)inFlightAfterQueue;
#endif
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    [self recordTransferLedgerEvent:kTransferLedgerPlaybackQueue
                            transfer:transfer
                    firstFrameNumber:firstFrameNumber
                             inFlight:inFlightAfterQueue
                          statusValue:(uint32_t)kIOReturnInvalid
                       transferBytes:(uint64_t)transfer.data.length
                      completedBytes:0
                  failedTransactions:0
                   shortTransactions:0
                          outputStats:&outputStats];
#endif
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackEnqueueStartTime = mach_absolute_time();
#endif
    atomic_store_explicit(&_publishedOutputByteInFrame, _outputByteInFrame, memory_order_relaxed);
    atomic_fetch_add_explicit(&_playbackSubmitAttemptsAtomic, 1, memory_order_relaxed);
    BOOL queued = [self submitPlaybackTransfer:transfer
                                   transactions:transactions
                               firstFrameNumber:firstFrameNumber
                              completionHandler:completionHandler
                                           error:&error];
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackEnqueueEndTime = mach_absolute_time();
    if (hotPathPlaybackEnqueueEndTime > hotPathPlaybackEnqueueStartTime) {
        hotPathPlaybackEnqueueTicks = hotPathPlaybackEnqueueEndTime - hotPathPlaybackEnqueueStartTime;
    }
#endif
    if (!queued) {
        atomic_fetch_sub(&_playbackTransfersInFlight, 1);
        [self releasePooledTransfer:transfer];
        IOReturn status = error != nil ? (IOReturn)error.code : kIOReturnSuccess;
        [self recordPlaybackQueueFailureStatus:status
                                   outputStats:&outputStats];
        [self recordPlaybackScheduleStatus:status];
#if OPENA8DJ_ENABLE_EXPLICIT_ISOC_SCHEDULING && OPENA8DJ_EXPLICIT_SCHED_FALLBACK_ON_QUEUE_FAILURE
        if (atomic_load(&_playbackUseExplicitScheduling)) {
            [self disableExplicitPlaybackScheduling];
        }
#endif
#if OPENA8DJ_ENABLE_TRACE
        _debugPlaybackQueueFailures++;
#endif
        USBTrace("isoc OUT queue failed: %s", NSErrorText(error));
#if !OPENA8DJ_RAW_ISOC_COMPLETION_HANDLERS
        (void)weakSelf;
#endif
        return NO;
    }
    atomic_fetch_add_explicit(&_playbackTransfersSubmittedAtomic, 1, memory_order_relaxed);
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    [self appendDiagnosticPackedBytes:transfer.data.bytes length:transfer.data.length];
    uint16_t diagnosticFlags = atomic_load(&_playbackUseExplicitScheduling) ?
        kDiagnosticFlagExplicitSchedule : 0;
    [self appendDiagnosticEventType:kDiagnosticEventPackedTransfer
                        frameNumber:(int64_t)firstFrameNumber
                              count:(uint32_t)count
                              flags:diagnosticFlags
                              value:(uint32_t)transfer.data.length
                              extra:atomic_load(&_playbackTransfersInFlight)];
#endif
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackQueueEndTime = mach_absolute_time();
    if (hotPathPlaybackQueueEndTime > hotPathPlaybackQueueStartTime) {
        [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackQueueTicksMin)
                              maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackQueueTicksMax)
                              sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackQueueTicksSum)
                          samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackQueueTicksSamples)
                                  delta:hotPathPlaybackQueueEndTime - hotPathPlaybackQueueStartTime];
    }
    [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackFillTicksMin)
                          maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackFillTicksMax)
                          sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackFillTicksSum)
                      samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackFillTicksSamples)
                              delta:hotPathPlaybackFillTicks];
    [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackEnqueueTicksMin)
                          maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackEnqueueTicksMax)
                          sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackEnqueueTicksSum)
                      samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackEnqueueTicksSamples)
                              delta:hotPathPlaybackEnqueueTicks];
#endif
    return YES;
}

- (BOOL)submitPlaybackTransfer:(OpenA8DJIsoTransfer *)transfer
                   transactions:(IOUSBHostIsochronousTransaction *)transactions
               firstFrameNumber:(uint64_t)firstFrameNumber
              completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                           error:(NSError **)error
{
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (kPreparedRuntimePlaybackEnabled) {
        return [self enqueuePreparedPlaybackSubmitWithTransfer:transfer
                                                  transactions:transactions
                                              firstFrameNumber:firstFrameNumber
                                             completionHandler:completionHandler
                                                          error:error];
    }
#endif
    return [_playbackPipe enqueueIORequestWithData:transfer.data
                                  transactionList:transactions
                             transactionListCount:transfer.transactionCount
                                 firstFrameNumber:firstFrameNumber
                                          options:IOUSBHostIsochronousTransferOptionsNone
                                            error:error
                                completionHandler:completionHandler];
}

- (BOOL)enqueuePreparedPlaybackSubmitWithTransfer:(OpenA8DJIsoTransfer *)transfer
                                     transactions:(IOUSBHostIsochronousTransaction *)transactions
                                 firstFrameNumber:(uint64_t)firstFrameNumber
                                completionHandler:(OpenA8DJIsoCompletionHandler)completionHandler
                                             error:(NSError **)error
{
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (_preparedRuntimeBridge == NULL) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload,
                                             preparedPlaybackRejectBridgeNull)
                              value:1];
        return NO;
    }
    if (transfer.transactionCount != kPlaybackIsoFramesPerTransfer) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload,
                                             preparedPlaybackRejectTransactionCount)
                              value:1];
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload,
                                             preparedPlaybackRejectTransactionCountSum)
                              value:(uint64_t)transfer.transactionCount];
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload,
                                             preparedPlaybackRejectDataBytesSum)
                              value:(uint64_t)transfer.data.length];
        return NO;
    }
    if ((transfer.transactionCount % kIsoFramesPerTransfer) != 0) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload,
                                             preparedPlaybackRejectModulo)
                              value:1];
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload,
                                             preparedPlaybackRejectTransactionCountSum)
                              value:(uint64_t)transfer.transactionCount];
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload,
                                             preparedPlaybackRejectDataBytesSum)
                              value:(uint64_t)transfer.data.length];
        return NO;
    }
    const uint64_t slotCount = (uint64_t)(transfer.transactionCount / kIsoFramesPerTransfer);
    uint64_t firstSequence = 0;
    uint64_t firstSampleTimestamp = firstFrameNumber;
    if (firstFrameNumber != 0) {
        firstSequence = firstFrameNumber / (uint64_t)kIsoFramesPerTransfer;
        atomic_store_explicit(&_preparedPlaybackSequenceAtomic,
                              firstSequence + slotCount,
                              memory_order_relaxed);
    } else {
        firstSequence = atomic_fetch_add_explicit(&_preparedPlaybackSequenceAtomic,
                                                 slotCount,
                                                 memory_order_relaxed);
        firstSampleTimestamp = firstSequence * (uint64_t)kIsoFramesPerTransfer;
    }
    OpenA8DJPreparedRuntimeSubmit submit = OpenA8DJPreparedRuntimeBridgeQueueSubmit(
        _preparedRuntimeBridge,
        kOpenA8DJPreparedRuntimeDirectionPlayback,
        firstSequence,
        firstSampleTimestamp,
        slotCount,
        (uint64_t)transfer.transactionCount,
        (uint64_t)transfer.data.length);
    if (!submit.accepted) {
        return NO;
    }
    transfer.preparedRuntimeHandle = submit.handle;
    transfer.preparedRuntimeHandleValid = YES;
    BOOL queued = [_playbackPipe enqueueIORequestWithData:transfer.data
                                          transactionList:transactions
                                     transactionListCount:transfer.transactionCount
                                         firstFrameNumber:firstFrameNumber
                                                  options:IOUSBHostIsochronousTransferOptionsNone
                                                    error:error
                                        completionHandler:completionHandler];
    if (!queued) {
        (void)OpenA8DJPreparedRuntimeBridgeComplete(_preparedRuntimeBridge,
                                                    transfer.preparedRuntimeHandle);
        transfer.preparedRuntimeHandleValid = NO;
    }
    return queued;
#else
    return [_playbackPipe enqueueIORequestWithData:transfer.data
                                  transactionList:transactions
                             transactionListCount:transfer.transactionCount
                                 firstFrameNumber:firstFrameNumber
                                          options:IOUSBHostIsochronousTransferOptionsNone
                                            error:error
                                completionHandler:completionHandler];
#endif
}

- (void)handlePlaybackTransfer:(OpenA8DJIsoTransfer *)transfer
                         status:(IOReturn)status
                   transactions:(IOUSBHostIsochronousTransaction *)transactions
{
    uint64_t playbackCompletionTime = mach_absolute_time();
#if OPENA8DJ_HAL_PREPARED_USB_SUBMIT_RUNTIME
    if (transfer.preparedRuntimeHandleValid) {
        (void)OpenA8DJPreparedRuntimeBridgeComplete(_preparedRuntimeBridge,
                                                    transfer.preparedRuntimeHandle);
        transfer.preparedRuntimeHandleValid = NO;
    }
#endif
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackCompletionStartTime = playbackCompletionTime;
#endif
    uint64_t playbackCompletionDelta = 0;
    if (_lastPlaybackCompletionHostTime != 0 && playbackCompletionTime > _lastPlaybackCompletionHostTime) {
        playbackCompletionDelta = playbackCompletionTime - _lastPlaybackCompletionHostTime;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
        CadenceRecordOutlier(&_cadenceDiagnostics.playbackCompletionDeltaOutliers,
                             &_cadenceDiagnostics.playbackCompletionDeltaOutlierMax,
                             &_cadenceDiagnostics.playbackCompletionDeltaOutlierSum,
                             playbackCompletionDelta,
                             ExpectedPlaybackIsoTransferTicks());
#endif
    }
    _lastPlaybackCompletionHostTime = playbackCompletionTime;

#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC || OPENA8DJ_ENABLE_TRANSFER_LEDGER
    uint32_t inFlightAtCompletion = atomic_load(&_playbackTransfersInFlight);
#endif
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    CadenceRecordRange(&_cadenceDiagnostics.playbackInFlightAtCompletion, inFlightAtCompletion);
#endif
    if (atomic_load(&_playbackTransfersInFlight) > 0) {
        atomic_fetch_sub(&_playbackTransfersInFlight, 1);
    }
    atomic_fetch_add_explicit(&_playbackTransfersCompletedAtomic, 1, memory_order_relaxed);
    uint64_t playbackTransactions = 0;
    uint64_t playbackBytes = 0;
    uint64_t failedTransactions = 0;
    uint64_t shortTransfers = 0;
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
    uint64_t playbackLayoutSignature = 0;
#endif
    [self recordPlaybackScheduleStatus:status];
    if (status == kIOReturnSuccess && transactions != NULL) {
        for (NSUInteger index = 0; index < transfer.transactionCount; index++) {
            IOUSBHostIsochronousTransaction *transaction = &transactions[index];
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
            CadenceRecordRange(&_cadenceDiagnostics.playbackRequestCount, transaction->requestCount);
            CadenceRecordRange(&_cadenceDiagnostics.playbackCompleteCount, transaction->completeCount);
            playbackLayoutSignature = LayoutSignatureStep(playbackLayoutSignature,
                                                          transaction->requestCount,
                                                          transaction->completeCount,
                                                          index);
            if (transaction->completeCount == 0) {
                atomic_fetch_add(&_cadenceDiagnostics.playbackZeroCompleteTransactions, 1);
            }
#endif
            [self recordPlaybackScheduleStatus:transaction->status];
            if (transaction->status != kIOReturnSuccess) {
                failedTransactions++;
                continue;
            }
            playbackTransactions++;
            playbackBytes += transaction->completeCount;
            if (transaction->completeCount != transaction->requestCount) {
                shortTransfers++;
            }
        }
#if OPENA8DJ_ENABLE_CADENCE_DIAGNOSTIC
        if (playbackLayoutSignature != 0) {
            atomic_fetch_add(&_cadenceDiagnostics.playbackLayoutSignatureSum, playbackLayoutSignature);
        }
#endif
    } else if (status != kIOReturnAborted) {
        failedTransactions++;
    }
#if OPENA8DJ_ENABLE_TRANSFER_LEDGER
    [self recordTransferLedgerEvent:kTransferLedgerPlaybackComplete
                            transfer:transfer
                    firstFrameNumber:transfer.ledgerFirstFrameNumber
                             inFlight:inFlightAtCompletion
                          statusValue:(uint32_t)status
                       transferBytes:(uint64_t)transfer.data.length
                      completedBytes:playbackBytes
                  failedTransactions:failedTransactions
                   shortTransactions:shortTransfers
                          outputStats:NULL];
#endif
    if (status == kIOReturnSuccess && failedTransactions == 0 && shortTransfers == 0) {
        atomic_store(&_playbackScheduleFailureStreak, 0);
    }
#if OPENA8DJ_ENABLE_PLAYBACK_PAYLOAD_GUARD
    if (transfer.playbackPayloadLength == transfer.data.length) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackPayloadGuardChecks)
                               value:1];
        uint64_t completionDigest = PlaybackPayloadDigest(transfer.data.bytes, transfer.data.length);
        if (completionDigest != transfer.playbackPayloadDigest) {
            [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackPayloadGuardMismatches)
                                   value:1];
        }
    } else {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, playbackPayloadGuardMismatches)
                               value:1];
    }
#endif
#if OPENA8DJ_ENABLE_TRACE
    if (status == kIOReturnSuccess && transactions != NULL) {
        _debugPlaybackTransfers++;
        for (NSUInteger index = 0; index < transfer.transactionCount; index++) {
            IOUSBHostIsochronousTransaction *transaction = &transactions[index];
            if (transaction->status != kIOReturnSuccess) {
                _debugPlaybackTransactionFailures++;
                continue;
            }
            _debugPlaybackBytes += transaction->completeCount;
            if (transaction->completeCount != transaction->requestCount) {
                _debugPlaybackShortTransfers++;
            }
        }
    }
#else
    (void)transactions;
#endif
    if (status != kIOReturnSuccess && status != kIOReturnAborted && atomic_load(&_streaming)) {
        USBTrace("isoc OUT complete status=0x%08x", status);
    }
#if OPENA8DJ_ENABLE_HOT_STREAM_STATS
    uint64_t playbackStatsInterval = OPENA8DJ_HOT_STREAM_STATS_INTERVAL < 1 ? 1 : OPENA8DJ_HOT_STREAM_STATS_INTERVAL;
    uint64_t playbackStatsCounter = atomic_fetch_add(&_playbackHotStreamStatsCounter, 1) + 1;
    if (playbackStatsInterval == 1 || (playbackStatsCounter % playbackStatsInterval) == 0) {
#if OPENA8DJ_ENABLE_STREAM_STATS_ATOMIC_ACCUMULATORS
        AtomicTimingRecord(&_atomicStreamStats.playbackCompletionDelta, playbackCompletionDelta);
        atomic_fetch_add_explicit(&_atomicStreamStats.playbackTransfers,
                                  1,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.playbackTransactions,
                                  playbackTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.playbackBytes,
                                  playbackBytes,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.playbackTransactionFailures,
                                  failedTransactions,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&_atomicStreamStats.playbackShortTransfers,
                                  shortTransfers,
                                  memory_order_relaxed);
#else
        pthread_mutex_lock(&_streamStatsMutex);
        StreamStatsAddTimingLocked(&_streamStats,
                                   offsetof(OpenA8DJStreamStatsPayload, playbackCompletionDeltaMin),
                                   offsetof(OpenA8DJStreamStatsPayload, playbackCompletionDeltaMax),
                                   offsetof(OpenA8DJStreamStatsPayload, playbackCompletionDeltaSum),
                                   offsetof(OpenA8DJStreamStatsPayload, playbackCompletionDeltaSamples),
                                   playbackCompletionDelta);
        _streamStats.playbackTransfers += 1;
        _streamStats.playbackTransactions += playbackTransactions;
        _streamStats.playbackBytes += playbackBytes;
        _streamStats.playbackTransactionFailures += failedTransactions;
        _streamStats.playbackShortTransfers += shortTransfers;
        pthread_mutex_unlock(&_streamStatsMutex);
#endif
    }
#else
    (void)playbackCompletionDelta;
    (void)playbackTransactions;
    (void)playbackBytes;
    (void)failedTransactions;
    (void)shortTransfers;
#endif
    [self releasePooledTransfer:transfer];
#if !OPENA8DJ_PLAYBACK_CAPTURE_PACED || OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
    if (atomic_load(&_streaming)) {
        [self fillPlaybackQueue];
    }
#elif OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC
    if (atomic_load(&_streaming) && ![self captureISOEnabled]) {
        [self fillPlaybackQueue];
    }
#endif
#if OPENA8DJ_ENABLE_HOT_PATH_TIMING
    uint64_t hotPathPlaybackCompletionEndTime = mach_absolute_time();
    if (hotPathPlaybackCompletionEndTime > hotPathPlaybackCompletionStartTime) {
        [self addHotPathTimingMinOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackCompletionTicksMin)
                              maxOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackCompletionTicksMax)
                              sumOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackCompletionTicksSum)
                          samplesOffset:offsetof(OpenA8DJStreamStatsPayload, hotPathPlaybackCompletionTicksSamples)
                                  delta:hotPathPlaybackCompletionEndTime - hotPathPlaybackCompletionStartTime];
    }
#endif
}

- (uint32_t)readInput:(float *)outInterleaved frames:(uint32_t)frames channels:(uint32_t)channels
{
    BOOL decodeEnabled = atomic_load(&_inputDecodeEnabled);
    atomic_store(&_inputDecodeActive, decodeEnabled);
    if (channels != kChannels) {
        memset(outInterleaved, 0, (size_t)frames * channels * sizeof(float));
        return 0;
    }
    if (!decodeEnabled) {
        memset(outInterleaved, 0, (size_t)frames * channels * sizeof(float));
        return 0;
    }
    if (kInputMaxLatencyFrames > 0) {
        uint32_t maxFrames = kInputMaxLatencyFrames;
        if (maxFrames < frames) {
            maxFrames = frames;
        }
        RingTrimToLatest(&_inputRing, maxFrames);
    }
    return RingRead(&_inputRing, outInterleaved, frames, true);
}

- (void)setInputDecodeEnabled:(BOOL)enabled
{
    atomic_store(&gInputDecodeEnabledPreference, enabled);
    atomic_store(&_inputDecodeEnabled, enabled);
    if (!enabled) {
        atomic_store(&_inputDecodeActive, false);
        RingClear(&_inputRing);
    }
}

- (void)setInputDecodeActive:(BOOL)active
{
    BOOL decodeEnabled = atomic_load(&_inputDecodeEnabled);
    bool nextActive = active && decodeEnabled;
#if OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC
    bool wasActive = atomic_exchange(&_inputDecodeActive, nextActive);
    if (nextActive && !wasActive && atomic_load(&_streaming) && _queue != nil) {
        uint_fast64_t generation = atomic_load(&_streamGeneration);
        __weak OpenA8DJUSBEngine *weakSelf = self;
        dispatch_async(_queue, ^{
            OpenA8DJUSBEngine *strongSelf = weakSelf;
            if (strongSelf != nil && atomic_load(&strongSelf->_streamGeneration) == generation &&
                [strongSelf captureISOEnabled]) {
                [strongSelf queueInitialCaptureTransfers];
            }
        });
    }
#else
    atomic_store(&_inputDecodeActive, nextActive);
#endif
}

- (void)writeOutput:(const float *)inInterleaved
              frames:(uint32_t)frames
            channels:(uint32_t)channels
          sampleTime:(double)sampleTime
     sampleTimeValid:(BOOL)sampleTimeValid
{
    if (channels != kChannels || inInterleaved == NULL) {
        return;
    }
#if OPENA8DJ_ENABLE_TRACE || OPENA8DJ_IDLE_PLAYBACK_GATE
    float peak = 0.0f;
    size_t sampleCount = (size_t)frames * channels;
    for (size_t sample = 0; sample < sampleCount; sample++) {
        float magnitude = fabsf(inInterleaved[sample]);
        if (magnitude > peak) {
            peak = magnitude;
#if !OPENA8DJ_ENABLE_TRACE
            if (peak > OPENA8DJ_IDLE_PLAYBACK_GATE_THRESHOLD) {
                break;
            }
#endif
        }
    }
#endif
#if !OPENA8DJ_ENABLE_OUTPUT_FIFO
    bool writeTimelineSilence = false;
#endif
#if OPENA8DJ_IDLE_PLAYBACK_GATE
    bool resumePlayback = false;
    if (peak <= OPENA8DJ_IDLE_PLAYBACK_GATE_THRESHOLD) {
        _idlePlaybackSilentFrames += frames;
        if (atomic_load(&_idlePlaybackGateActive) ||
            _idlePlaybackSilentFrames >= (uint64_t)kIdlePlaybackGateHoldFrames) {
            if (!atomic_exchange(&_idlePlaybackGateActive, true)) {
#if !OPENA8DJ_ENABLE_OUTPUT_FIFO
                OutputTimelineClear(&_outputTimeline);
#endif
                atomic_store_explicit(&_idlePlaybackResetPending, true, memory_order_release);
            }
            _idlePlaybackSilentFrames = 0;
            return;
        }
#if !OPENA8DJ_ENABLE_OUTPUT_FIFO
        writeTimelineSilence = true;
#endif
    } else {
        _idlePlaybackSilentFrames = 0;
        resumePlayback = atomic_load(&_idlePlaybackGateActive);
    }
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    [self appendDiagnosticFrames:&_diagnosticWrittenBuffer counter:&_diagnosticWrittenFrames frames:inInterleaved count:frames];
#endif
#if OPENA8DJ_ENABLE_TRACE
    if (peak > _debugOutputPeak) {
        _debugOutputPeak = peak;
    }
#endif
    int64_t startFrame = 0;
    uint32_t timelineResets = 0;
    uint32_t lateWriteFrames = 0;
#if OPENA8DJ_ENABLE_OUTPUT_FIFO
    (void)sampleTime;
    (void)sampleTimeValid;
    uint32_t dropped = 0;
    RingWriteWithDropped(&_outputFifo, inInterleaved, frames, &dropped, 0);
    if (dropped > 0) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, outputRingOverruns)
                               value:dropped];
    }
#else
    const float *timelineFrames = writeTimelineSilence ? NULL : inInterleaved;
    uint32_t dropped = OutputTimelineWrite(&_outputTimeline,
                                           timelineFrames,
                                           frames,
                                           sampleTime,
                                           sampleTimeValid,
                                           kOutputStartLatencyFrames,
                                           kOutputRestartLatencyFrames,
                                           kOutputTargetLatencyFrames,
                                           &startFrame,
                                           &timelineResets,
                                           &lateWriteFrames);
    if (timelineResets > 0) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, outputTimelineResets)
                               value:timelineResets];
    }
    if (dropped > 0) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, outputElasticDrops)
                               value:dropped];
    }
    if (lateWriteFrames > 0) {
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, outputLateWriteFrames)
                               value:lateWriteFrames];
        [self addStreamStatAtOffset:offsetof(OpenA8DJStreamStatsPayload, outputLateWriteBatches)
                               value:1];
    }
#endif
#if OPENA8DJ_IDLE_PLAYBACK_GATE
    if (resumePlayback) {
        atomic_store_explicit(&_idlePlaybackGateActive, false, memory_order_release);
    }
#endif
#if OPENA8DJ_ENABLE_DIAGNOSTIC_CAPTURE
    uint16_t diagnosticFlags = 0;
    if (sampleTimeValid) diagnosticFlags |= kDiagnosticFlagSampleTimeValid;
    if (timelineResets > 0) diagnosticFlags |= kDiagnosticFlagTimelineReset;
    if (dropped > 0) diagnosticFlags |= kDiagnosticFlagDropped;
    [self appendDiagnosticEventType:kDiagnosticEventWrite
                        frameNumber:startFrame
                              count:frames
                              flags:diagnosticFlags
                              value:dropped
                              extra:timelineResets];
#endif
#if OPENA8DJ_ENABLE_OUTPUT_WRITE_STATS
    atomic_fetch_add(&_outputFramesWrittenAtomic, frames);
#else
    (void)frames;
#endif
#if OPENA8DJ_ENABLE_TRACE
    _debugOutputFramesWritten += frames;
#endif
#if !OPENA8DJ_PLAYBACK_CAPTURE_PACED || OPENA8DJ_OUTPUT_ONLY_NO_CAPTURE_ISOC || OPENA8DJ_CAPTURE_PACED_PLAYBACK_REFILL
    if (atomic_load(&_streaming) && _queue != nil) {
        uint_fast64_t generation = atomic_load(&_streamGeneration);
        __weak OpenA8DJUSBEngine *weakSelf = self;
        dispatch_async(_queue, ^{
            OpenA8DJUSBEngine *strongSelf = weakSelf;
            if (strongSelf != nil && atomic_load(&strongSelf->_streamGeneration) == generation) {
                [strongSelf fillPlaybackQueue];
            }
        });
    }
#endif
}

- (void)writeOutput:(const float *)inInterleaved frames:(uint32_t)frames channels:(uint32_t)channels
{
    [self writeOutput:inInterleaved
               frames:frames
             channels:channels
           sampleTime:0.0
      sampleTimeValid:NO];
}

@end

static pthread_mutex_t gEngineMutex = PTHREAD_MUTEX_INITIALIZER;
static OpenA8DJUSBEngine *gEngine = nil;

// A writer waits for any current audio callbacks to finish before detaching
// the engine. USB commands and retirement waits run outside this lock.
static pthread_rwlock_t gAudioEngineLock = PTHREAD_RWLOCK_INITIALIZER;
static OpenA8DJUSBEngine *gAudioEngine = nil;

static void PublishAudioEngine(OpenA8DJUSBEngine *engine)
{
    pthread_rwlock_wrlock(&gAudioEngineLock);
    gAudioEngine = engine;
    pthread_rwlock_unlock(&gAudioEngineLock);
}

bool OpenA8DJUSBStart(double sampleRate)
{
    pthread_mutex_lock(&gEngineMutex);
    if (gEngine == nil) {
        gEngine = [[OpenA8DJUSBEngine alloc] initWithSampleRate:sampleRate];
    }
    BOOL ok = gEngine != nil &&
        (fabs(gEngine.sampleRate - sampleRate) <= 0.5 ||
         [gEngine configureIdleSampleRate:sampleRate]) && [gEngine start];
    if (ok && gAudioEngine != gEngine) {
        PublishAudioEngine(gEngine);
    }
    pthread_mutex_unlock(&gEngineMutex);
    return ok;
}

bool OpenA8DJUSBSetSampleRate(double sampleRate)
{
    pthread_mutex_lock(&gEngineMutex);
    PublishAudioEngine(nil);
    BOOL ok = gEngine == nil ||
        ([gEngine stop] && [gEngine configureIdleSampleRate:sampleRate]);
    pthread_mutex_unlock(&gEngineMutex);
    return ok;
}

bool OpenA8DJUSBEnsureOpen(double sampleRate)
{
    pthread_mutex_lock(&gEngineMutex);
    if (gEngine == nil) {
        gEngine = [[OpenA8DJUSBEngine alloc] initWithSampleRate:sampleRate];
    }
    BOOL ok = gEngine != nil && [gEngine configureIdleSampleRate:sampleRate] &&
        [gEngine ensureOpen];
    pthread_mutex_unlock(&gEngineMutex);
    return ok;
}

bool OpenA8DJUSBDevicePresent(void)
{
    io_service_t service = FindDeviceService();
    if (service == IO_OBJECT_NULL) {
        return false;
    }
    IOObjectRelease(service);
    return true;
}

void OpenA8DJUSBSetInputDecodeActive(bool active)
{
    if (pthread_rwlock_tryrdlock(&gAudioEngineLock) == 0) {
        [gAudioEngine setInputDecodeActive:active ? YES : NO];
        pthread_rwlock_unlock(&gAudioEngineLock);
    }
}

bool OpenA8DJUSBApplyPlaybackProfile(void)
{
    pthread_mutex_lock(&gEngineMutex);
    BOOL ok = [gEngine applyPlaybackProfileDefaults];
    pthread_mutex_unlock(&gEngineMutex);
    return ok;
}

bool OpenA8DJUSBStop(void)
{
    pthread_mutex_lock(&gEngineMutex);
    PublishAudioEngine(nil);
    BOOL stopped = gEngine == nil || [gEngine stop];
    pthread_mutex_unlock(&gEngineMutex);
    return stopped;
}

void OpenA8DJUSBClose(void)
{
    pthread_mutex_lock(&gEngineMutex);
    PublishAudioEngine(nil);
    if ([gEngine close]) {
        gEngine = nil;
    }
    pthread_mutex_unlock(&gEngineMutex);
}

bool OpenA8DJUSBGetClockAnchor(OpenA8DJUSBClockAnchor *outAnchor)
{
    if (outAnchor == NULL) {
        return false;
    }
    memset(outAnchor, 0, sizeof(*outAnchor));
    if (pthread_rwlock_tryrdlock(&gAudioEngineLock) != 0) {
        return false;
    }
    BOOL valid = [gAudioEngine getClockAnchor:outAnchor];
    pthread_rwlock_unlock(&gAudioEngineLock);
    return valid;
}

bool OpenA8DJUSBGetDiagnostics(OpenA8DJUSBDiagnostics *outDiagnostics)
{
    if (outDiagnostics == NULL) {
        return false;
    }
    pthread_mutex_lock(&gEngineMutex);
    BOOL ok = [gEngine getDiagnostics:outDiagnostics];
    pthread_mutex_unlock(&gEngineMutex);
    if (!ok) {
        memset(outDiagnostics, 0, sizeof(*outDiagnostics));
        outDiagnostics->size = (uint32_t)sizeof(*outDiagnostics);
    }
    return ok;
}

uint32_t OpenA8DJUSBReadInput(float *outInterleaved, uint32_t frames, uint32_t channels)
{
    if (outInterleaved == NULL) {
        return 0;
    }
    if (pthread_rwlock_tryrdlock(&gAudioEngineLock) == 0) {
        if (gAudioEngine != nil) {
            uint32_t read = [gAudioEngine readInput:outInterleaved frames:frames channels:channels];
            pthread_rwlock_unlock(&gAudioEngineLock);
            return read;
        }
        pthread_rwlock_unlock(&gAudioEngineLock);
    }
    memset(outInterleaved, 0, (size_t)frames * channels * sizeof(float));
    return 0;
}

void OpenA8DJUSBWriteOutput(const float *inInterleaved, uint32_t frames, uint32_t channels)
{
    OpenA8DJUSBWriteOutputAtSampleTime(inInterleaved, frames, channels, 0.0, false);
}

void OpenA8DJUSBWriteOutputAtSampleTime(const float *inInterleaved,
                                        uint32_t frames,
                                        uint32_t channels,
                                        double sampleTime,
                                        bool sampleTimeValid)
{
    if (pthread_rwlock_tryrdlock(&gAudioEngineLock) == 0) {
        [gAudioEngine writeOutput:inInterleaved
                          frames:frames
                        channels:channels
                      sampleTime:sampleTime
                 sampleTimeValid:sampleTimeValid ? YES : NO];
        pthread_rwlock_unlock(&gAudioEngineLock);
    }
}

__attribute__((destructor))
static void OpenA8DJUSBDestructor(void)
{
    OpenA8DJUSBClose();
}

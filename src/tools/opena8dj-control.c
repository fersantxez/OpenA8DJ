#include <CoreAudio/AudioHardware.h>
#include <CoreFoundation/CoreFoundation.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <ctype.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static const char *kSocketPath = "/tmp/opena8dj-control.sock";

enum {
    kIPCVersion = 1,
    kIPCMagic = 0x4a443841,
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

enum {
    kInputPairs = 4
};

enum {
    kInputTransformPairMask = 0x0f
};

typedef struct OpenA8DJIPCHeader {
    uint32_t magic;
    uint8_t version;
    uint8_t type;
    uint16_t length;
} __attribute__((packed)) OpenA8DJIPCHeader;

typedef struct OpenA8DJControlPayload {
    uint8_t inputMode;
    uint8_t gndLiftTCVinyl;
    uint8_t gndLiftTCCDLine;
    uint8_t gndLiftPhono;
    uint8_t softwareLock;
    uint8_t inputSwapMask;
    uint8_t inputInvertLeftMask;
    uint8_t inputInvertRightMask;
    uint8_t inputSource[kInputPairs];
    uint8_t inputDecodeEnabled;
} __attribute__((packed)) OpenA8DJControlPayload;

typedef struct OpenA8DJInputStatsPayload {
    uint64_t frames[kInputPairs];
    double leftSquare[kInputPairs];
    double rightSquare[kInputPairs];
    double cross[kInputPairs];
    double leftPeak[kInputPairs];
    double rightPeak[kInputPairs];
} __attribute__((packed)) OpenA8DJInputStatsPayload;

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
} __attribute__((packed)) OpenA8DJTransferLedgerEntry;

typedef struct OpenA8DJWakeState {
    AudioDeviceID device;
    AudioDeviceIOProcID ioProcID;
} OpenA8DJWakeState;

static OpenA8DJWakeState gWakeState = {
    .device = kAudioObjectUnknown,
    .ioProcID = NULL
};
static bool gWakeCleanupRegistered = false;

static bool ParseBool(const char *text, uint8_t *outValue);

static const char *InputModeName(uint8_t mode)
{
    switch (mode) {
        case 0:
            return "timecode-vinyl";
        case 1:
            return "timecode-cd-line";
        case 2:
            return "phono";
        default:
            return "unknown";
    }
}

static bool ParseInputMode(const char *text, uint8_t *outMode)
{
    if (strcmp(text, "0") == 0 ||
        strcmp(text, "timecode-vinyl") == 0 ||
        strcmp(text, "tc-vinyl") == 0) {
        *outMode = 0;
        return true;
    }
    if (strcmp(text, "1") == 0 ||
        strcmp(text, "timecode-cd-line") == 0 ||
        strcmp(text, "timecode-cd") == 0 ||
        strcmp(text, "cd-line") == 0 ||
        strcmp(text, "line") == 0) {
        *outMode = 1;
        return true;
    }
    if (strcmp(text, "2") == 0 || strcmp(text, "phono") == 0) {
        *outMode = 2;
        return true;
    }
    return false;
}

static int ParseInputPair(const char *text)
{
    if (text == NULL || text[0] == '\0' || text[1] != '\0') {
        return -1;
    }
    if (text[0] >= 'A' && text[0] <= 'D') {
        return text[0] - 'A';
    }
    if (text[0] >= 'a' && text[0] <= 'd') {
        return text[0] - 'a';
    }
    return -1;
}

static uint8_t InputTransformForPair(const OpenA8DJControlPayload *state, int pair)
{
    uint8_t pairBit = (uint8_t)(1u << pair);
    uint8_t transform = 0;
    if ((state->inputSwapMask & pairBit) != 0) {
        transform |= 1u << 0;
    }
    if ((state->inputInvertLeftMask & pairBit) != 0) {
        transform |= 1u << 1;
    }
    if ((state->inputInvertRightMask & pairBit) != 0) {
        transform |= 1u << 2;
    }
    return transform;
}

static const char *InputTransformName(uint8_t transform)
{
    switch (transform) {
        case 0:
            return "normal";
        case 1:
            return "swap";
        case 2:
            return "invert-left";
        case 4:
            return "invert-right";
        case 6:
            return "invert-both";
        case 3:
            return "swap-invert-left";
        case 5:
            return "swap-invert-right";
        case 7:
            return "swap-invert-both";
        default:
            return "unknown";
    }
}

static bool ParseInputTransform(const char *text, uint8_t *outTransform)
{
    if (strcmp(text, "normal") == 0 || strcmp(text, "none") == 0 || strcmp(text, "off") == 0) {
        *outTransform = 0;
        return true;
    }
    if (strcmp(text, "swap") == 0 || strcmp(text, "swap-lr") == 0) {
        *outTransform = 1;
        return true;
    }
    if (strcmp(text, "invert-left") == 0 || strcmp(text, "invert-l") == 0) {
        *outTransform = 2;
        return true;
    }
    if (strcmp(text, "invert-right") == 0 || strcmp(text, "invert-r") == 0) {
        *outTransform = 4;
        return true;
    }
    if (strcmp(text, "invert-both") == 0 || strcmp(text, "invert") == 0 || strcmp(text, "phase") == 0) {
        *outTransform = 6;
        return true;
    }
    if (strcmp(text, "swap-invert-left") == 0 || strcmp(text, "swap-invert-l") == 0) {
        *outTransform = 3;
        return true;
    }
    if (strcmp(text, "swap-invert-right") == 0 || strcmp(text, "swap-invert-r") == 0) {
        *outTransform = 5;
        return true;
    }
    if (strcmp(text, "swap-invert-both") == 0 || strcmp(text, "swap-invert") == 0) {
        *outTransform = 7;
        return true;
    }
    return false;
}

static void SetInputTransform(OpenA8DJControlPayload *state, int pair, uint8_t transform)
{
    uint8_t pairBit = (uint8_t)(1u << pair);
    state->inputSwapMask &= (uint8_t)~pairBit;
    state->inputInvertLeftMask &= (uint8_t)~pairBit;
    state->inputInvertRightMask &= (uint8_t)~pairBit;
    if ((transform & (1u << 0)) != 0) {
        state->inputSwapMask |= pairBit;
    }
    if ((transform & (1u << 1)) != 0) {
        state->inputInvertLeftMask |= pairBit;
    }
    if ((transform & (1u << 2)) != 0) {
        state->inputInvertRightMask |= pairBit;
    }
    state->inputSwapMask &= kInputTransformPairMask;
    state->inputInvertLeftMask &= kInputTransformPairMask;
    state->inputInvertRightMask &= kInputTransformPairMask;
}

static void ResetInputTransforms(OpenA8DJControlPayload *state)
{
    state->inputSwapMask = 0;
    state->inputInvertLeftMask = 0;
    state->inputInvertRightMask = 0;
    for (uint8_t pair = 0; pair < kInputPairs; pair++) {
        state->inputSource[pair] = pair;
    }
}

static bool ApplyProfile(const char *name, OpenA8DJControlPayload *state)
{
    if (strcmp(name, "playback") == 0 ||
        strcmp(name, "output-only") == 0 ||
        strcmp(name, "spotify") == 0 ||
        strcmp(name, "vlc") == 0) {
        state->inputMode = 1;
        state->gndLiftTCVinyl = 0;
        state->gndLiftTCCDLine = 0;
        state->gndLiftPhono = 0;
        state->softwareLock = 0;
        state->inputDecodeEnabled = 0;
        ResetInputTransforms(state);
        return true;
    }
    if (strcmp(name, "timecode-vinyl") == 0 || strcmp(name, "tc-vinyl") == 0) {
        state->inputMode = 0;
        state->gndLiftTCVinyl = 1;
        state->gndLiftTCCDLine = 0;
        state->gndLiftPhono = 0;
        state->softwareLock = 1;
        state->inputDecodeEnabled = 1;
        ResetInputTransforms(state);
        return true;
    }
    if (strcmp(name, "timecode-vinyl-low-noise") == 0 ||
        strcmp(name, "tc-vinyl-low-noise") == 0 ||
        strcmp(name, "dvs-low-noise") == 0) {
        state->inputMode = 0;
        state->gndLiftTCVinyl = 0;
        state->gndLiftTCCDLine = 0;
        state->gndLiftPhono = 0;
        state->softwareLock = 1;
        state->inputDecodeEnabled = 1;
        ResetInputTransforms(state);
        return true;
    }
    if (strcmp(name, "timecode-cd-line") == 0 ||
        strcmp(name, "timecode-cd") == 0 ||
        strcmp(name, "cd-line") == 0 ||
        strcmp(name, "line") == 0) {
        state->inputMode = 1;
        state->gndLiftTCVinyl = 0;
        state->gndLiftTCCDLine = 1;
        state->gndLiftPhono = 0;
        state->softwareLock = 1;
        state->inputDecodeEnabled = 1;
        ResetInputTransforms(state);
        return true;
    }
    if (strcmp(name, "phono") == 0) {
        state->inputMode = 2;
        state->gndLiftTCVinyl = 0;
        state->gndLiftTCCDLine = 0;
        state->gndLiftPhono = 1;
        state->softwareLock = 1;
        state->inputDecodeEnabled = 1;
        ResetInputTransforms(state);
        return true;
    }
    if (strcmp(name, "unlock") == 0) {
        state->softwareLock = 0;
        return true;
    }
    return false;
}

typedef struct OpenA8DJPreset {
    const char *name;
    const char *title;
    const char *surface;
    const char *summary;
} OpenA8DJPreset;

static const OpenA8DJPreset kBuiltInPresets[] = {
    {
        "playback-4out",
        "Playback / 4 Stereo Outputs",
        "playback",
        "Outputs A/B/C/D active, input decode off"
    },
    {
        "traktor-dvs-vinyl",
        "Traktor DVS Vinyl",
        "dvs",
        "A/B timecode vinyl, input mode 0, low-noise ground state, software lock"
    },
    {
        "traktor-dvs-cd-line",
        "Traktor DVS CD-Line",
        "dvs",
        "A/B timecode CD or line players, input mode 1, CD-line ground lift, software lock"
    },
    {
        "vinyl-recording",
        "Vinyl Recording",
        "recording",
        "A/B phono capture, input mode 2, phono ground lift, software lock"
    },
    {
        "dj-set-recording",
        "DJ Set Recording",
        "recording",
        "C/D line capture workflow, input decode on, preserves A/B input mode"
    },
    {
        "effects-loop",
        "External Effects Loop",
        "duplex",
        "C/D duplex effects workflow, input decode on, preserves A/B input mode"
    },
    {
        "microphone",
        "Microphone",
        "input",
        "Front XLR mic workflow, input decode on, physical MIC/LINE switch required"
    },
    {
        "midi-only",
        "MIDI Only",
        "midi",
        "MIDI bridge workflow, playback-safe audio state"
    },
    {
        "ground-diagnostics",
        "Ground Diagnostics",
        "diagnostics",
        "Input/noise measurement workflow, input decode on, software lock"
    },
    {
        "engineering-diagnostics",
        "Engineering Diagnostics",
        "diagnostics",
        "Full input/output diagnostics, input decode on, software lock"
    }
};

static const size_t kBuiltInPresetCount = sizeof(kBuiltInPresets) / sizeof(kBuiltInPresets[0]);

static bool ApplyPreset(const char *name, OpenA8DJControlPayload *state)
{
    if (strcmp(name, "playback-4out") == 0 ||
        strcmp(name, "playback") == 0 ||
        strcmp(name, "output-only") == 0) {
        return ApplyProfile("playback", state);
    }
    if (strcmp(name, "traktor-dvs-vinyl") == 0 ||
        strcmp(name, "dvs-vinyl") == 0 ||
        strcmp(name, "timecode-vinyl") == 0) {
        return ApplyProfile("timecode-vinyl-low-noise", state);
    }
    if (strcmp(name, "traktor-dvs-cd-line") == 0 ||
        strcmp(name, "dvs-cd-line") == 0 ||
        strcmp(name, "timecode-cd-line") == 0) {
        return ApplyProfile("timecode-cd-line", state);
    }
    if (strcmp(name, "vinyl-recording") == 0 ||
        strcmp(name, "phono-recording") == 0 ||
        strcmp(name, "phono") == 0) {
        return ApplyProfile("phono", state);
    }
    if (strcmp(name, "dj-set-recording") == 0 ||
        strcmp(name, "effects-loop") == 0 ||
        strcmp(name, "microphone") == 0) {
        state->inputDecodeEnabled = 1;
        state->softwareLock = 0;
        ResetInputTransforms(state);
        return true;
    }
    if (strcmp(name, "midi-only") == 0) {
        return ApplyProfile("playback", state);
    }
    if (strcmp(name, "ground-diagnostics") == 0 ||
        strcmp(name, "engineering-diagnostics") == 0) {
        state->inputDecodeEnabled = 1;
        state->softwareLock = 1;
        ResetInputTransforms(state);
        return true;
    }
    return false;
}

static void PrintProfiles(void)
{
    printf("OpenA8DJ built-in presets\n");
    for (size_t i = 0; i < kBuiltInPresetCount; i++) {
        printf("  %s\n", kBuiltInPresets[i].name);
        printf("    title:   %s\n", kBuiltInPresets[i].title);
        printf("    surface: %s\n", kBuiltInPresets[i].surface);
        printf("    summary: %s\n", kBuiltInPresets[i].summary);
    }
}

static const char *BoolJSON(uint8_t value)
{
    return value ? "true" : "false";
}

static char PairLetter(uint8_t value, int fallback)
{
    return (char)('A' + (value < kInputPairs ? value : fallback));
}

static const char *InferredPresetName(const OpenA8DJControlPayload *state)
{
    if (state->inputDecodeEnabled == 0) {
        return "playback-4out";
    }
    if (state->inputMode == 0 && state->softwareLock) {
        return "traktor-dvs-vinyl";
    }
    if (state->inputMode == 1 && state->gndLiftTCCDLine && state->softwareLock) {
        return "traktor-dvs-cd-line";
    }
    if (state->inputMode == 2 && state->gndLiftPhono && state->softwareLock) {
        return "vinyl-recording";
    }
    return "custom";
}

static void ExportConfig(FILE *out, const OpenA8DJControlPayload *state)
{
    fprintf(out, "{\n");
    fprintf(out, "  \"schema\": \"org.opena8dj.control.v1\",\n");
    fprintf(out, "  \"preset\": \"%s\",\n", InferredPresetName(state));
    fprintf(out, "  \"inputMode\": \"%s\",\n", InputModeName(state->inputMode));
    fprintf(out, "  \"inputModeValue\": %u,\n", state->inputMode);
    fprintf(out, "  \"inputDecode\": %s,\n", BoolJSON(state->inputDecodeEnabled));
    fprintf(out, "  \"softwareLock\": %s,\n", BoolJSON(state->softwareLock));
    fprintf(out, "  \"groundLiftVinyl\": %s,\n", BoolJSON(state->gndLiftTCVinyl));
    fprintf(out, "  \"groundLiftCDLine\": %s,\n", BoolJSON(state->gndLiftTCCDLine));
    fprintf(out, "  \"groundLiftPhono\": %s,\n", BoolJSON(state->gndLiftPhono));
    fprintf(out, "  \"inputSourceA\": \"%c\",\n", PairLetter(state->inputSource[0], 0));
    fprintf(out, "  \"inputSourceB\": \"%c\",\n", PairLetter(state->inputSource[1], 1));
    fprintf(out, "  \"inputSourceC\": \"%c\",\n", PairLetter(state->inputSource[2], 2));
    fprintf(out, "  \"inputSourceD\": \"%c\",\n", PairLetter(state->inputSource[3], 3));
    fprintf(out, "  \"inputTransformA\": \"%s\",\n", InputTransformName(InputTransformForPair(state, 0)));
    fprintf(out, "  \"inputTransformB\": \"%s\",\n", InputTransformName(InputTransformForPair(state, 1)));
    fprintf(out, "  \"inputTransformC\": \"%s\",\n", InputTransformName(InputTransformForPair(state, 2)));
    fprintf(out, "  \"inputTransformD\": \"%s\",\n", InputTransformName(InputTransformForPair(state, 3)));
    fprintf(out, "  \"inputSources\": {\n");
    fprintf(out, "    \"A\": \"%c\",\n", PairLetter(state->inputSource[0], 0));
    fprintf(out, "    \"B\": \"%c\",\n", PairLetter(state->inputSource[1], 1));
    fprintf(out, "    \"C\": \"%c\",\n", PairLetter(state->inputSource[2], 2));
    fprintf(out, "    \"D\": \"%c\"\n", PairLetter(state->inputSource[3], 3));
    fprintf(out, "  },\n");
    fprintf(out, "  \"inputTransforms\": {\n");
    fprintf(out, "    \"A\": \"%s\",\n", InputTransformName(InputTransformForPair(state, 0)));
    fprintf(out, "    \"B\": \"%s\",\n", InputTransformName(InputTransformForPair(state, 1)));
    fprintf(out, "    \"C\": \"%s\",\n", InputTransformName(InputTransformForPair(state, 2)));
    fprintf(out, "    \"D\": \"%s\"\n", InputTransformName(InputTransformForPair(state, 3)));
    fprintf(out, "  }\n");
    fprintf(out, "}\n");
}

static bool WriteConfigFile(const char *path, const OpenA8DJControlPayload *state)
{
    FILE *file = fopen(path, "w");
    if (file == NULL) {
        return false;
    }
    ExportConfig(file, state);
    return fclose(file) == 0;
}

static char *ReadTextFile(const char *path)
{
    FILE *file = fopen(path, "r");
    if (file == NULL) {
        return NULL;
    }
    if (fseek(file, 0, SEEK_END) != 0) {
        fclose(file);
        return NULL;
    }
    long length = ftell(file);
    if (length < 0 || length > 1024 * 1024) {
        fclose(file);
        return NULL;
    }
    if (fseek(file, 0, SEEK_SET) != 0) {
        fclose(file);
        return NULL;
    }
    char *buffer = (char *)calloc((size_t)length + 1, 1);
    if (buffer == NULL) {
        fclose(file);
        return NULL;
    }
    size_t readLength = fread(buffer, 1, (size_t)length, file);
    fclose(file);
    buffer[readLength] = '\0';
    return buffer;
}

static const char *FindJSONValue(const char *json, const char *key)
{
    char pattern[128];
    int written = snprintf(pattern, sizeof(pattern), "\"%s\"", key);
    if (written < 0 || (size_t)written >= sizeof(pattern)) {
        return NULL;
    }
    const char *match = strstr(json, pattern);
    if (match == NULL) {
        return NULL;
    }
    const char *colon = strchr(match + written, ':');
    if (colon == NULL) {
        return NULL;
    }
    const char *value = colon + 1;
    while (*value != '\0' && isspace((unsigned char)*value)) {
        value++;
    }
    return value;
}

static bool ReadJSONString(const char *json, const char *key, char *out, size_t outSize)
{
    const char *value = FindJSONValue(json, key);
    if (value == NULL || *value != '"' || outSize == 0) {
        return false;
    }
    value++;
    size_t i = 0;
    while (*value != '\0' && *value != '"' && i + 1 < outSize) {
        if (*value == '\\' && value[1] != '\0') {
            value++;
        }
        out[i++] = *value++;
    }
    out[i] = '\0';
    return *value == '"';
}

static bool ReadJSONBool(const char *json, const char *key, uint8_t *out)
{
    const char *value = FindJSONValue(json, key);
    if (value == NULL) {
        return false;
    }
    if (strncmp(value, "true", 4) == 0 || strncmp(value, "1", 1) == 0) {
        *out = 1;
        return true;
    }
    if (strncmp(value, "false", 5) == 0 || strncmp(value, "0", 1) == 0) {
        *out = 0;
        return true;
    }
    char text[16];
    if (ReadJSONString(json, key, text, sizeof(text)) && ParseBool(text, out)) {
        return true;
    }
    return false;
}

static bool ApplyConfigJSON(const char *json, OpenA8DJControlPayload *state)
{
    char text[64];
    if (ReadJSONString(json, "preset", text, sizeof(text)) && strcmp(text, "custom") != 0) {
        if (!ApplyPreset(text, state)) {
            return false;
        }
    }
    if (ReadJSONString(json, "inputMode", text, sizeof(text))) {
        uint8_t mode = 0;
        if (!ParseInputMode(text, &mode)) {
            return false;
        }
        state->inputMode = mode;
    }
    uint8_t value = 0;
    if (ReadJSONBool(json, "inputDecode", &value)) {
        state->inputDecodeEnabled = value;
    }
    if (ReadJSONBool(json, "softwareLock", &value)) {
        state->softwareLock = value;
    }
    if (ReadJSONBool(json, "groundLiftVinyl", &value)) {
        state->gndLiftTCVinyl = value;
    }
    if (ReadJSONBool(json, "groundLiftCDLine", &value)) {
        state->gndLiftTCCDLine = value;
    }
    if (ReadJSONBool(json, "groundLiftPhono", &value)) {
        state->gndLiftPhono = value;
    }
    for (int pair = 0; pair < kInputPairs; pair++) {
        char key[32];
        snprintf(key, sizeof(key), "inputSource%c", 'A' + pair);
        if (ReadJSONString(json, key, text, sizeof(text))) {
            int source = ParseInputPair(text);
            if (source < 0) {
                return false;
            }
            state->inputSource[pair] = (uint8_t)source;
        }
        snprintf(key, sizeof(key), "inputTransform%c", 'A' + pair);
        if (ReadJSONString(json, key, text, sizeof(text))) {
            uint8_t transform = 0;
            if (!ParseInputTransform(text, &transform)) {
                return false;
            }
            SetInputTransform(state, pair, transform);
        }
    }
    return true;
}

static bool ReadFull(int fd, void *buffer, size_t length)
{
    uint8_t *bytes = buffer;
    size_t offset = 0;
    while (offset < length) {
        ssize_t count = read(fd, bytes + offset, length - offset);
        if (count <= 0) return false;
        offset += (size_t)count;
    }
    return true;
}

static bool WriteFull(int fd, const void *buffer, size_t length)
{
    const uint8_t *bytes = buffer;
    size_t offset = 0;
    while (offset < length) {
        ssize_t count = write(fd, bytes + offset, length - offset);
        if (count <= 0) return false;
        offset += (size_t)count;
    }
    return true;
}

static bool SendIPC(int fd, uint8_t type, const void *payload, uint16_t length)
{
    OpenA8DJIPCHeader header = {
        .magic = kIPCMagic,
        .version = kIPCVersion,
        .type = type,
        .length = length
    };
    return WriteFull(fd, &header, sizeof(header)) &&
           (length == 0 || WriteFull(fd, payload, length));
}

static int ConnectSocket(void)
{
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;

    const struct timeval timeout = { .tv_sec = 2 };
    const int noSigPipe = 1;
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) != 0 ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) != 0 ||
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe)) != 0) {
        close(fd);
        return -1;
    }

    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, kSocketPath, sizeof(address.sun_path));
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

static OSStatus WakeIOProc(AudioObjectID deviceID,
                           const AudioTimeStamp *now,
                           const AudioBufferList *inputData,
                           const AudioTimeStamp *inputTime,
                           AudioBufferList *outputData,
                           const AudioTimeStamp *outputTime,
                           void *clientData)
{
    (void)deviceID;
    (void)now;
    (void)inputData;
    (void)inputTime;
    (void)outputTime;
    (void)clientData;
    if (outputData != NULL) {
        for (UInt32 i = 0; i < outputData->mNumberBuffers; i++) {
            if (outputData->mBuffers[i].mData != NULL) {
                memset(outputData->mBuffers[i].mData, 0, outputData->mBuffers[i].mDataByteSize);
            }
        }
    }
    return noErr;
}

static AudioDeviceID FindOpenA8DJDevice(void)
{
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    OSStatus status = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,
                                                     &address,
                                                     0,
                                                     NULL,
                                                     &size);
    if (status != noErr || size == 0) {
        return kAudioObjectUnknown;
    }

    UInt32 count = size / sizeof(AudioDeviceID);
    AudioDeviceID *devices = calloc(count, sizeof(AudioDeviceID));
    if (devices == NULL) {
        return kAudioObjectUnknown;
    }

    status = AudioObjectGetPropertyData(kAudioObjectSystemObject,
                                        &address,
                                        0,
                                        NULL,
                                        &size,
                                        devices);
    if (status != noErr) {
        free(devices);
        return kAudioObjectUnknown;
    }

    AudioDeviceID result = kAudioObjectUnknown;
    for (UInt32 i = 0; i < count; i++) {
        CFStringRef uid = NULL;
        UInt32 uidSize = sizeof(uid);
        AudioObjectPropertyAddress uidAddress = {
            kAudioDevicePropertyDeviceUID,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        status = AudioObjectGetPropertyData(devices[i],
                                            &uidAddress,
                                            0,
                                            NULL,
                                            &uidSize,
                                            &uid);
        if (status == noErr && uid != NULL) {
            if (CFStringCompare(uid, CFSTR("org.opena8dj.Audio8DJ"), 0) == kCFCompareEqualTo) {
                result = devices[i];
            }
            CFRelease(uid);
        }
        if (result != kAudioObjectUnknown) {
            break;
        }
    }

    free(devices);
    return result;
}

static void StopHALWake(void)
{
    if (gWakeState.device != kAudioObjectUnknown && gWakeState.ioProcID != NULL) {
        AudioDeviceStop(gWakeState.device, gWakeState.ioProcID);
        AudioDeviceDestroyIOProcID(gWakeState.device, gWakeState.ioProcID);
    }
    gWakeState.device = kAudioObjectUnknown;
    gWakeState.ioProcID = NULL;
}

static bool StartHALWake(void)
{
    if (gWakeState.ioProcID != NULL) {
        return true;
    }

    AudioDeviceID device = FindOpenA8DJDevice();
    if (device == kAudioObjectUnknown) {
        fprintf(stderr, "OpenA8DJ Core Audio device not found\n");
        return false;
    }

    AudioDeviceIOProcID ioProcID = NULL;
    OSStatus status = AudioDeviceCreateIOProcID(device, WakeIOProc, NULL, &ioProcID);
    if (status != noErr) {
        fprintf(stderr, "Could not wake OpenA8DJ HAL bridge: AudioDeviceCreateIOProcID failed: %d\n", (int)status);
        return false;
    }

    status = AudioDeviceStart(device, ioProcID);
    if (status != noErr) {
        fprintf(stderr, "Could not wake OpenA8DJ HAL bridge: AudioDeviceStart failed: %d\n", (int)status);
        AudioDeviceDestroyIOProcID(device, ioProcID);
        return false;
    }

    gWakeState.device = device;
    gWakeState.ioProcID = ioProcID;
    if (!gWakeCleanupRegistered) {
        atexit(StopHALWake);
        gWakeCleanupRegistered = true;
    }
    return true;
}

static bool EnvFlagEnabled(const char *name)
{
    const char *value = getenv(name);
    return value != NULL &&
        (strcmp(value, "1") == 0 ||
         strcmp(value, "true") == 0 ||
         strcmp(value, "yes") == 0 ||
         strcmp(value, "on") == 0);
}

static int ConnectSocketWithWake(bool allowWake)
{
    int fd = ConnectSocket();
    if (fd >= 0 || !allowWake) {
        return fd;
    }

    fprintf(stderr, "OpenA8DJ HAL bridge is not available; waking the device...\n");
    if (!StartHALWake()) {
        return -1;
    }

    for (int attempt = 0; attempt < 120; attempt++) {
        fd = ConnectSocket();
        if (fd >= 0) {
            return fd;
        }
        usleep(100000);
    }
    return -1;
}

static bool ReadOneState(int fd, OpenA8DJControlPayload *state)
{
    while (true) {
        OpenA8DJIPCHeader header;
        if (!ReadFull(fd, &header, sizeof(header))) {
            return false;
        }
        if (header.magic != kIPCMagic || header.version != kIPCVersion || header.length > 4096) {
            return false;
        }
        uint8_t payload[4096];
        if (header.length > 0 && !ReadFull(fd, payload, header.length)) {
            return false;
        }
        if (header.type == kIPCTypeControlState &&
            header.length >= offsetof(OpenA8DJControlPayload, inputDecodeEnabled)) {
            memset(state, 0, sizeof(*state));
            size_t copyLength = header.length < sizeof(*state) ? header.length : sizeof(*state);
            memcpy(state, payload, copyLength);
            if (header.length < sizeof(*state)) {
                state->inputDecodeEnabled = 1;
            }
            return true;
        }
    }
}

static bool ReadState(int fd, OpenA8DJControlPayload *state)
{
    if (!SendIPC(fd, kIPCTypeControlGet, NULL, 0)) {
        return false;
    }
    if (!ReadOneState(fd, state)) {
        return false;
    }

    while (true) {
        fd_set readSet;
        FD_ZERO(&readSet);
        FD_SET(fd, &readSet);
        struct timeval timeout = {
            .tv_sec = 0,
            .tv_usec = 20000
        };
        int ready = select(fd + 1, &readSet, NULL, NULL, &timeout);
        if (ready <= 0 || !FD_ISSET(fd, &readSet)) {
            break;
        }
        OpenA8DJControlPayload latest;
        if (!ReadOneState(fd, &latest)) {
            return false;
        }
        *state = latest;
    }
    return true;
}

static bool ConnectAndReadState(bool allowWake, int *outFd, OpenA8DJControlPayload *state)
{
    *outFd = -1;
    for (int attempt = 0; attempt < 3; attempt++) {
        int fd = ConnectSocketWithWake(allowWake);
        if (fd < 0) {
            return false;
        }
        if (ReadState(fd, state)) {
            *outFd = fd;
            return true;
        }
        close(fd);
        usleep(150000);
    }
    return false;
}

static bool SendStateAndReadBack(int *fd, bool allowWake, OpenA8DJControlPayload *state)
{
    for (int attempt = 0; attempt < 3; attempt++) {
        if (*fd >= 0 && SendIPC(*fd, kIPCTypeControlSet, state, sizeof(*state)) && ReadState(*fd, state)) {
            return true;
        }
        if (*fd >= 0) {
            close(*fd);
            *fd = -1;
        }
        usleep(150000);
        *fd = ConnectSocketWithWake(allowWake);
        if (*fd < 0) {
            return false;
        }
    }
    return false;
}

static bool ReadStats(int fd, OpenA8DJInputStatsPayload *stats)
{
    if (!SendIPC(fd, kIPCTypeInputStatsGet, NULL, 0)) {
        return false;
    }
    while (true) {
        OpenA8DJIPCHeader header;
        if (!ReadFull(fd, &header, sizeof(header))) {
            return false;
        }
        if (header.magic != kIPCMagic || header.version != kIPCVersion || header.length > 4096) {
            return false;
        }
        uint8_t payload[4096];
        if (header.length > 0 && !ReadFull(fd, payload, header.length)) {
            return false;
        }
        if (header.type == kIPCTypeInputStats && header.length >= sizeof(*stats)) {
            memcpy(stats, payload, sizeof(*stats));
            return true;
        }
    }
}

static bool ReadStreamStats(int fd, OpenA8DJStreamStatsPayload *stats, size_t *payloadLength)
{
    if (!SendIPC(fd, kIPCTypeStreamStatsGet, NULL, 0)) {
        return false;
    }
    while (true) {
        OpenA8DJIPCHeader header;
        if (!ReadFull(fd, &header, sizeof(header))) {
            return false;
        }
        if (header.magic != kIPCMagic || header.version != kIPCVersion || header.length > 4096) {
            return false;
        }
        uint8_t payload[4096];
        if (header.length > 0 && !ReadFull(fd, payload, header.length)) {
            return false;
        }
        if (header.type == kIPCTypeStreamStats) {
            memset(stats, 0, sizeof(*stats));
            size_t copyLength = header.length < sizeof(*stats) ? header.length : sizeof(*stats);
            memcpy(stats, payload, copyLength);
            if (payloadLength != NULL) {
                *payloadLength = header.length;
            }
            return true;
        }
    }
}

static bool ReadTransferLedger(int fd,
                               uint32_t maxEntries,
                               uint64_t startSequence,
                               uint8_t *payload,
                               size_t payloadCapacity,
                               size_t *payloadLength)
{
    OpenA8DJTransferLedgerRequest request;
    memset(&request, 0, sizeof(request));
    request.maxEntries = maxEntries;
    request.startSequence = startSequence;
    if (!SendIPC(fd, kIPCTypeTransferLedgerGet, &request, sizeof(request))) {
        return false;
    }
    while (true) {
        OpenA8DJIPCHeader header;
        if (!ReadFull(fd, &header, sizeof(header))) {
            return false;
        }
        if (header.magic != kIPCMagic || header.version != kIPCVersion || header.length > 4096) {
            return false;
        }
        uint8_t incoming[4096];
        if (header.length > 0 && !ReadFull(fd, incoming, header.length)) {
            return false;
        }
        if (header.type == kIPCTypeTransferLedger) {
            if ((size_t)header.length > payloadCapacity) {
                return false;
            }
            if (header.length > 0) {
                memcpy(payload, incoming, header.length);
            }
            if (payloadLength != NULL) {
                *payloadLength = header.length;
            }
            return true;
        }
    }
}

static void PrintState(const OpenA8DJControlPayload *state)
{
    printf("Audio 8 DJ controls\n");
    printf("  input-mode:        %u (%s)\n", state->inputMode, InputModeName(state->inputMode));
    printf("  gnd-vinyl:         %s\n", state->gndLiftTCVinyl ? "on" : "off");
    printf("  gnd-cd-line:       %s\n", state->gndLiftTCCDLine ? "on" : "off");
    printf("  gnd-phono:         %s\n", state->gndLiftPhono ? "on" : "off");
    printf("  software-lock:     %s\n", state->softwareLock ? "on" : "off");
    printf("  input-decode:      %s\n", state->inputDecodeEnabled ? "on" : "off");
    printf("  input-transform:   A=%s B=%s C=%s D=%s\n",
           InputTransformName(InputTransformForPair(state, 0)),
           InputTransformName(InputTransformForPair(state, 1)),
           InputTransformName(InputTransformForPair(state, 2)),
           InputTransformName(InputTransformForPair(state, 3)));
    printf("  input-source:      A=%c B=%c C=%c D=%c\n",
           'A' + (state->inputSource[0] < kInputPairs ? state->inputSource[0] : 0),
           'A' + (state->inputSource[1] < kInputPairs ? state->inputSource[1] : 1),
           'A' + (state->inputSource[2] < kInputPairs ? state->inputSource[2] : 2),
           'A' + (state->inputSource[3] < kInputPairs ? state->inputSource[3] : 3));
}

static void PrintInputStats(const OpenA8DJInputStatsPayload *stats)
{
    printf("Audio 8 DJ input stats since last read\n");
    for (int i = 0; i < kInputPairs; i++) {
        double rmsL = 0.0;
        double rmsR = 0.0;
        double corr = 0.0;
        if (stats->frames[i] > 0) {
            rmsL = sqrt(stats->leftSquare[i] / (double)stats->frames[i]);
            rmsR = sqrt(stats->rightSquare[i] / (double)stats->frames[i]);
            double denom = sqrt(stats->leftSquare[i] * stats->rightSquare[i]);
            if (denom > 0.0) {
                corr = stats->cross[i] / denom;
            }
        }
        printf("  Input %c: frames=%llu rmsL=%.8f rmsR=%.8f peakL=%.8f peakR=%.8f corr=%.4f\n",
               'A' + i,
               (unsigned long long)stats->frames[i],
               rmsL,
               rmsR,
               stats->leftPeak[i],
               stats->rightPeak[i],
               corr);
    }
}

static const char *TransferLedgerEventName(uint32_t event)
{
    switch (event) {
        case 1:
            return "capture_queue";
        case 2:
            return "capture_complete";
        case 3:
            return "playback_queue";
        case 4:
            return "playback_complete";
        default:
            return "unknown";
    }
}

static bool DecodeTransferLedgerHeader(const uint8_t *payload,
                                       size_t payloadLength,
                                       OpenA8DJTransferLedgerDumpHeader *header)
{
    if (payloadLength < sizeof(OpenA8DJTransferLedgerDumpHeader)) {
        fprintf(stderr, "transfer ledger payload is too short\n");
        return false;
    }

    memcpy(header, payload, sizeof(*header));
    if (header->entrySize != sizeof(OpenA8DJTransferLedgerEntry)) {
        fprintf(stderr, "unsupported transfer ledger entry size: %u\n", header->entrySize);
        return false;
    }
    return true;
}

static void PrintTransferLedgerMetadata(const OpenA8DJTransferLedgerDumpHeader *header,
                                        uint64_t startSequence,
                                        uint64_t count)
{
    printf("OpenA8DJ transfer ledger\n");
    printf("latestSequence=%llu\n", (unsigned long long)header->latestSequence);
    printf("overwritten=%llu\n", (unsigned long long)header->overwritten);
    printf("startSequence=%llu\n", (unsigned long long)startSequence);
    printf("capacity=%u\n", header->capacity);
    printf("count=%llu\n", (unsigned long long)count);
    printf("entrySize=%u\n", header->entrySize);
    printf("sequence\tevent\thostTime\tfirstFrameNumber\toutputReadStartFrame\toutputReadEndFrame\ttransferBytes\tcompletedBytes\tfailedTransactions\tshortTransactions\toutputFramesRead\toutputStartupSilenceFrames\toutputActiveUnderrunFrames\toutputElasticDropFrames\toutputElasticReplayFrames\ttransactionCount\tinFlight\tstatus\tpooled\n");
}

static size_t PrintTransferLedgerRows(const uint8_t *payload,
                                      size_t payloadLength,
                                      const OpenA8DJTransferLedgerDumpHeader *header,
                                      uint64_t maxSequence,
                                      uint64_t *lastSequence)
{
    size_t availableEntries =
        (payloadLength - sizeof(OpenA8DJTransferLedgerDumpHeader)) / sizeof(OpenA8DJTransferLedgerEntry);
    if (header->count < availableEntries) {
        availableEntries = header->count;
    }
    for (size_t index = 0; index < availableEntries; index++) {
        OpenA8DJTransferLedgerEntry entry;
        memcpy(&entry,
               payload + sizeof(OpenA8DJTransferLedgerDumpHeader) + (index * sizeof(entry)),
               sizeof(entry));
        if (entry.sequence > maxSequence) {
            break;
        }
        printf("%llu\t%s\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%u\t%u\t0x%08x\t%u\n",
               (unsigned long long)entry.sequence,
               TransferLedgerEventName(entry.event),
               (unsigned long long)entry.hostTime,
               (unsigned long long)entry.firstFrameNumber,
               (unsigned long long)entry.outputReadStartFrame,
               (unsigned long long)entry.outputReadEndFrame,
               (unsigned long long)entry.transferBytes,
               (unsigned long long)entry.completedBytes,
               (unsigned long long)entry.failedTransactions,
               (unsigned long long)entry.shortTransactions,
               (unsigned long long)entry.outputFramesRead,
               (unsigned long long)entry.outputStartupSilenceFrames,
               (unsigned long long)entry.outputActiveUnderrunFrames,
               (unsigned long long)entry.outputElasticDropFrames,
               (unsigned long long)entry.outputElasticReplayFrames,
               entry.transactionCount,
               entry.inFlight,
               entry.status,
               entry.pooled);
        if (lastSequence != NULL) {
            *lastSequence = entry.sequence;
        }
    }
    return availableEntries;
}

static bool PrintTransferLedger(const uint8_t *payload, size_t payloadLength)
{
    OpenA8DJTransferLedgerDumpHeader header;
    if (!DecodeTransferLedgerHeader(payload, payloadLength, &header)) {
        return false;
    }
    PrintTransferLedgerMetadata(&header, header.startSequence, header.count);
    (void)PrintTransferLedgerRows(payload, payloadLength, &header, UINT64_MAX, NULL);
    return true;
}

static bool StreamStatsHasField(size_t payloadLength, size_t offset, size_t fieldSize)
{
    return offset <= payloadLength && fieldSize <= payloadLength - offset;
}

#define STREAM_STATS_HAS_FIELD(payloadLength, field) \
    StreamStatsHasField((payloadLength), offsetof(OpenA8DJStreamStatsPayload, field), sizeof(((OpenA8DJStreamStatsPayload *)0)->field))

static double AverageTicks(uint64_t sum, uint64_t samples)
{
    return samples > 0 ? (double)sum / (double)samples : 0.0;
}

#define PRINT_HOT_PATH_TIMING(stats, label, fieldPrefix) \
    printf("  hot-path-ticks:        %-20s min=%llu max=%llu avg=%.1f samples=%llu\n", \
           (label), \
           (unsigned long long)(stats)->fieldPrefix##TicksMin, \
           (unsigned long long)(stats)->fieldPrefix##TicksMax, \
           AverageTicks((stats)->fieldPrefix##TicksSum, (stats)->fieldPrefix##TicksSamples), \
           (unsigned long long)(stats)->fieldPrefix##TicksSamples)

static void PrintStreamStats(const OpenA8DJStreamStatsPayload *stats, size_t payloadLength)
{
    printf("OpenA8DJ stream stats\n");
    printf("  streaming:              %s\n", stats->streaming ? "yes" : "no");
    printf("  sample-rate:            %.0f\n", stats->sampleRate);
    printf("  output-ring:            %u / target %u frames\n",
           stats->outputRingFrames,
           stats->outputTargetLatencyFrames);
    printf("  output-byte-position:   %u\n", stats->outputByteInFrame);
    printf("  playback-lead:          %u frames\n", stats->playbackLeadFrames);
    if (STREAM_STATS_HAS_FIELD(payloadLength, captureQueueDepth)) {
        printf("  transport-geometry:     logical-iso=%u capture-iso=%u playback-base-iso=%u playback-iso=%u coalesce=%u capture-queue=%u\n",
               stats->logicalIsoFramesPerTransfer,
               stats->captureIsoFramesPerTransfer,
               stats->playbackBaseIsoFramesPerTransfer,
               stats->playbackIsoFramesPerTransfer,
               stats->playbackCoalesceTransfers,
               stats->captureQueueDepth);
    }
    printf("  playback-queue:         in-flight=%u / target %u next-frame=%llu\n",
           stats->playbackTransfersInFlight,
           stats->playbackQueueTarget,
           (unsigned long long)stats->playbackNextFrameNumber);
    printf("  clock-anchor:           %s sample=%.0f host=%llu seed=%llu accepted=%llu rejected=%llu resets=%llu\n",
           stats->clockAnchorValid ? "valid" : "fallback",
           stats->clockSampleTime,
           (unsigned long long)stats->clockHostTime,
           (unsigned long long)stats->clockSeed,
           (unsigned long long)stats->clockAcceptedAnchors,
           (unsigned long long)stats->clockRejectedAnchors,
           (unsigned long long)stats->clockAnchorResets);
    printf("  usb-frame-clock:        frame=%llu host=%llu ticks/frame=%.3f samples=%llu resyncs=%llu\n",
           (unsigned long long)stats->clockUSBFrameNumber,
           (unsigned long long)stats->clockUSBFrameHostTime,
           stats->clockHostTicksPerUSBFrame,
           (unsigned long long)stats->clockUSBFrameSamples,
           (unsigned long long)stats->clockUSBFrameResyncs);
    printf("  capture:                transfers=%llu tx=%llu bytes=%llu failed=%llu short=%llu filtered=%llu qfail=%llu\n",
           (unsigned long long)stats->captureTransfers,
           (unsigned long long)stats->captureTransactions,
           (unsigned long long)stats->captureBytes,
           (unsigned long long)stats->captureTransactionFailures,
           (unsigned long long)stats->captureShortTransfers,
           (unsigned long long)stats->filteredCaptureTransactions,
           (unsigned long long)stats->captureQueueFailures);
    printf("  capture-detail:         status-failed=%llu zero-complete=%llu expected=%llu other-size=%llu\n",
           (unsigned long long)stats->captureStatusFailures,
           (unsigned long long)stats->captureZeroCompleteTransactions,
           (unsigned long long)stats->captureExpectedTransactions,
           (unsigned long long)stats->captureOtherByteCountTransactions);
    printf("  playback:               submitted=%llu completed=%llu tx=%llu bytes=%llu failed=%llu short=%llu qfail=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackTransfersSubmitted) ?
                                stats->playbackTransfersSubmitted :
                                (STREAM_STATS_HAS_FIELD(payloadLength, playbackQueueAttempts) ?
                                 stats->playbackQueueAttempts : stats->playbackTransfers)),
           (unsigned long long)stats->playbackTransfers,
           (unsigned long long)stats->playbackTransactions,
           (unsigned long long)stats->playbackBytes,
           (unsigned long long)stats->playbackTransactionFailures,
           (unsigned long long)stats->playbackShortTransfers,
           (unsigned long long)stats->playbackQueueFailures);
    if (STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes)) {
        printf("  prepared-runtime:       submit=%llu cap-submit=%llu play-submit=%llu completion=%llu cap-complete=%llu play-complete=%llu cancel=%llu failures=%llu live-limit=%llu descriptor-mismatch=%llu fallback-alloc=%llu invalid-complete=%llu stale-complete=%llu late-complete=%llu live=%llu max-live=%llu submitted-frames=%llu completed-frames=%llu cancelled-frames=%llu submitted-bytes=%llu completed-bytes=%llu cancelled-bytes=%llu\n",
               (unsigned long long)stats->preparedRuntimeSubmitCalls,
               (unsigned long long)stats->preparedRuntimeCaptureSubmitCalls,
               (unsigned long long)stats->preparedRuntimePlaybackSubmitCalls,
               (unsigned long long)stats->preparedRuntimeCompletionCalls,
               (unsigned long long)stats->preparedRuntimeCaptureCompletionCalls,
               (unsigned long long)stats->preparedRuntimePlaybackCompletionCalls,
               (unsigned long long)stats->preparedRuntimeCancelCalls,
               (unsigned long long)stats->preparedRuntimeSubmitFailures,
               (unsigned long long)stats->preparedRuntimeLiveLimitFailures,
               (unsigned long long)stats->preparedRuntimeDescriptorMismatches,
               (unsigned long long)stats->preparedRuntimeFallbackAllocations,
               (unsigned long long)stats->preparedRuntimeInvalidCompletions,
               (unsigned long long)stats->preparedRuntimeStaleCompletions,
               (unsigned long long)stats->preparedRuntimeLateCompletionsAfterCancel,
               (unsigned long long)stats->preparedRuntimeLiveRequests,
               (unsigned long long)stats->preparedRuntimeMaxLiveRequests,
               (unsigned long long)stats->preparedRuntimeSubmittedFrames,
               (unsigned long long)stats->preparedRuntimeCompletedFrames,
               (unsigned long long)stats->preparedRuntimeCancelledFrames,
               (unsigned long long)stats->preparedRuntimeSubmittedBytes,
               (unsigned long long)stats->preparedRuntimeCompletedBytes,
               (unsigned long long)stats->preparedRuntimeCancelledBytes);
    }
    if (STREAM_STATS_HAS_FIELD(payloadLength, preparedPlaybackRejectDataBytesSum)) {
        printf("  prepared-playback-reject: bridge-null=%llu tx-count=%llu modulo=%llu tx-count-sum=%llu data-bytes-sum=%llu\n",
               (unsigned long long)stats->preparedPlaybackRejectBridgeNull,
               (unsigned long long)stats->preparedPlaybackRejectTransactionCount,
               (unsigned long long)stats->preparedPlaybackRejectModulo,
               (unsigned long long)stats->preparedPlaybackRejectTransactionCountSum,
               (unsigned long long)stats->preparedPlaybackRejectDataBytesSum);
    }
    if (STREAM_STATS_HAS_FIELD(payloadLength, playbackTransferPoolFallbackAllocations)) {
        printf("  transfer-pool:          capture-fallback-alloc=%llu playback-fallback-alloc=%llu\n",
               (unsigned long long)stats->captureTransferPoolFallbackAllocations,
               (unsigned long long)stats->playbackTransferPoolFallbackAllocations);
    }
    if (STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames)) {
        printf("  transfer-ledger:        capacity=%llu written=%llu overwritten=%llu cap-q=%llu cap-c=%llu play-q=%llu play-c=%llu implicit-first-frame=%llu first-frame-min=%llu first-frame-max=%llu\n",
               (unsigned long long)stats->transferLedgerCapacity,
               (unsigned long long)stats->transferLedgerEntriesWritten,
               (unsigned long long)stats->transferLedgerEntriesOverwritten,
               (unsigned long long)stats->transferLedgerCaptureQueueEntries,
               (unsigned long long)stats->transferLedgerCaptureCompleteEntries,
               (unsigned long long)stats->transferLedgerPlaybackQueueEntries,
               (unsigned long long)stats->transferLedgerPlaybackCompleteEntries,
               (unsigned long long)stats->transferLedgerPlaybackImplicitFirstFrameNumbers,
               (unsigned long long)stats->transferLedgerPlaybackFirstFrameMin,
               (unsigned long long)stats->transferLedgerPlaybackFirstFrameMax);
        printf("  transfer-ledger-output: read=%llu startup-silence=%llu active-underrun=%llu elastic-drop=%llu elastic-replay=%llu\n",
               (unsigned long long)stats->transferLedgerOutputReadFrames,
               (unsigned long long)stats->transferLedgerOutputStartupSilenceFrames,
               (unsigned long long)stats->transferLedgerOutputActiveUnderrunFrames,
               (unsigned long long)stats->transferLedgerOutputElasticDropFrames,
               (unsigned long long)stats->transferLedgerOutputElasticReplayFrames);
    }
    if (STREAM_STATS_HAS_FIELD(payloadLength, playbackPayloadGuardMismatches)) {
        printf("  playback-payload-guard: checks=%llu mismatches=%llu\n",
               (unsigned long long)stats->playbackPayloadGuardChecks,
               (unsigned long long)stats->playbackPayloadGuardMismatches);
    }
    printf("  output:                 written=%llu read=%llu underruns=%llu active-underruns=%llu startup-silence=%llu overruns=%llu elastic-drops=%llu elastic-replays=%llu timeline-resets=%llu late-write-frames=%llu late-write-batches=%llu\n",
           (unsigned long long)stats->outputFramesWritten,
           (unsigned long long)stats->outputFramesRead,
           (unsigned long long)stats->outputUnderruns,
           (unsigned long long)stats->outputActiveUnderruns,
           (unsigned long long)stats->outputStartupSilenceFrames,
           (unsigned long long)stats->outputRingOverruns,
           (unsigned long long)stats->outputElasticDrops,
           (unsigned long long)stats->outputElasticReplays,
           (unsigned long long)stats->outputTimelineResets,
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, outputLateWriteBatches) ? stats->outputLateWriteFrames : 0),
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, outputLateWriteBatches) ? stats->outputLateWriteBatches : 0));
    if (STREAM_STATS_HAS_FIELD(payloadLength, captureRingTicksPerSecond) &&
        stats->captureRingTicksPerSecond > 0.0) {
        double msPerTick = 1000.0 / stats->captureRingTicksPerSecond;
        printf("  capture-ring:           writes=%llu dropped=%llu short-read=%llu depth=%llu peak-depth=%llu timed-reads=%llu age-ms=%.3f peak-age-ms=%.3f\n",
               (unsigned long long)stats->captureRingWriteCalls,
               (unsigned long long)stats->captureRingDroppedFrames,
               (unsigned long long)stats->captureRingShortReadFrames,
               (unsigned long long)stats->captureRingDepthAtRead,
               (unsigned long long)stats->captureRingPeakDepthAtRead,
               (unsigned long long)stats->captureRingTimedReads,
               stats->captureRingAgeTicks * msPerTick,
               stats->captureRingPeakAgeTicks * msPerTick);
    }
    if (STREAM_STATS_HAS_FIELD(payloadLength, captureRejectedSizeTransactions)) {
        printf("  capture-fractional-size: upper=%llu lower=%llu rejected=%llu\n",
               (unsigned long long)stats->captureNominalSizeTransactions,
               (unsigned long long)stats->captureAlternateSizeTransactions,
               (unsigned long long)stats->captureRejectedSizeTransactions);
    }
    printf("  output-level:           peak=%.6f near-clip=%llu clipped=%llu\n",
           stats->outputPeak,
           (unsigned long long)stats->outputNearClipSamples,
           (unsigned long long)stats->outputClippedSamples);
    printf("  scheduling:             explicit=%s reschedules=%llu resets=%llu too-old=%llu too-new=%llu out-of-window=%llu fallbacks=%llu\n",
           stats->playbackExplicitScheduling ? "on" : "off",
           (unsigned long long)stats->playbackReschedules,
           (unsigned long long)stats->playbackScheduleResets,
           (unsigned long long)stats->playbackScheduleTooOld,
           (unsigned long long)stats->playbackScheduleTooNew,
           (unsigned long long)stats->playbackScheduleOutOfWindow,
           (unsigned long long)stats->playbackScheduleFallbacks);
    if (STREAM_STATS_HAS_FIELD(payloadLength, playbackQueueFailureStartupSilenceFrames)) {
        printf("  scheduling-failures:    last=0x%08llx no-error=%llu too-old=%llu too-new=%llu other=%llu explicit=%llu consumed=%llu startup-silence=%llu\n",
               (unsigned long long)stats->playbackQueueFailureLastStatus,
               (unsigned long long)stats->playbackQueueFailureNoError,
               (unsigned long long)stats->playbackQueueFailureTooOld,
               (unsigned long long)stats->playbackQueueFailureTooNew,
               (unsigned long long)stats->playbackQueueFailureOther,
               (unsigned long long)stats->playbackQueueFailureExplicit,
               (unsigned long long)stats->playbackQueueFailureConsumedFrames,
               (unsigned long long)stats->playbackQueueFailureStartupSilenceFrames);
    }
    double captureDeltaAvg = stats->captureCompletionDeltaSamples > 0 ?
        (double)stats->captureCompletionDeltaSum / (double)stats->captureCompletionDeltaSamples : 0.0;
    double playbackDeltaAvg = stats->playbackCompletionDeltaSamples > 0 ?
        (double)stats->playbackCompletionDeltaSum / (double)stats->playbackCompletionDeltaSamples : 0.0;
    double captureToPlaybackAvg = stats->captureToPlaybackQueueDeltaSamples > 0 ?
        (double)stats->captureToPlaybackQueueDeltaSum / (double)stats->captureToPlaybackQueueDeltaSamples : 0.0;
    printf("  timing-ticks:           capture-delta min=%llu max=%llu avg=%.1f samples=%llu playback-delta min=%llu max=%llu avg=%.1f samples=%llu cap-to-play min=%llu max=%llu avg=%.1f samples=%llu\n",
           (unsigned long long)stats->captureCompletionDeltaMin,
           (unsigned long long)stats->captureCompletionDeltaMax,
           captureDeltaAvg,
           (unsigned long long)stats->captureCompletionDeltaSamples,
           (unsigned long long)stats->playbackCompletionDeltaMin,
           (unsigned long long)stats->playbackCompletionDeltaMax,
           playbackDeltaAvg,
           (unsigned long long)stats->playbackCompletionDeltaSamples,
           (unsigned long long)stats->captureToPlaybackQueueDeltaMin,
           (unsigned long long)stats->captureToPlaybackQueueDeltaMax,
           captureToPlaybackAvg,
           (unsigned long long)stats->captureToPlaybackQueueDeltaSamples);
    if (STREAM_STATS_HAS_FIELD(payloadLength, hotPathPlaybackCompletionTicksSamples)) {
        PRINT_HOT_PATH_TIMING(stats, "capture-handler", hotPathCaptureHandler);
        PRINT_HOT_PATH_TIMING(stats, "capture-decode", hotPathCaptureDecode);
        PRINT_HOT_PATH_TIMING(stats, "capture-requeue", hotPathCaptureRequeue);
        if (STREAM_STATS_HAS_FIELD(payloadLength, hotPathCaptureEnqueueTicksSamples)) {
            PRINT_HOT_PATH_TIMING(stats, "capture-enqueue", hotPathCaptureEnqueue);
        }
        PRINT_HOT_PATH_TIMING(stats, "playback-queue", hotPathPlaybackQueue);
        PRINT_HOT_PATH_TIMING(stats, "playback-fill", hotPathPlaybackFill);
        PRINT_HOT_PATH_TIMING(stats, "playback-enqueue", hotPathPlaybackEnqueue);
        PRINT_HOT_PATH_TIMING(stats, "playback-completion", hotPathPlaybackCompletion);
    }
    printf("  mode2:                  input-check-errors=%llu output-panic-flags=%llu\n",
           (unsigned long long)stats->inputCheckErrors,
           (unsigned long long)stats->outputPanicFlags);
    if (STREAM_STATS_HAS_FIELD(payloadLength, playbackLayoutSignatureSum)) {
        double captureOutlierAvg = stats->captureCompletionDeltaOutliers > 0 ?
            (double)stats->captureCompletionDeltaOutlierSum / (double)stats->captureCompletionDeltaOutliers : 0.0;
        double playbackOutlierAvg = stats->playbackCompletionDeltaOutliers > 0 ?
            (double)stats->playbackCompletionDeltaOutlierSum / (double)stats->playbackCompletionDeltaOutliers : 0.0;
        double captureToPlaybackOutlierAvg = stats->captureToPlaybackQueueDeltaOutliers > 0 ?
            (double)stats->captureToPlaybackQueueDeltaOutlierSum / (double)stats->captureToPlaybackQueueDeltaOutliers : 0.0;
        printf("  cadence-outliers:       expected-transfer=%llu capture count=%llu max=%llu avg=%.1f playback count=%llu max=%llu avg=%.1f cap-to-play count=%llu max=%llu avg=%.1f\n",
               (unsigned long long)stats->cadenceExpectedTransferTicks,
               (unsigned long long)stats->captureCompletionDeltaOutliers,
               (unsigned long long)stats->captureCompletionDeltaOutlierMax,
               captureOutlierAvg,
               (unsigned long long)stats->playbackCompletionDeltaOutliers,
               (unsigned long long)stats->playbackCompletionDeltaOutlierMax,
               playbackOutlierAvg,
               (unsigned long long)stats->captureToPlaybackQueueDeltaOutliers,
               (unsigned long long)stats->captureToPlaybackQueueDeltaOutlierMax,
               captureToPlaybackOutlierAvg);
        double usbTimestampAvg = stats->captureUSBTimestampDeltaSamples > 0 ?
            (double)stats->captureUSBTimestampDeltaSum / (double)stats->captureUSBTimestampDeltaSamples : 0.0;
        double captureRequestAvg = stats->captureRequestCountSamples > 0 ?
            (double)stats->captureRequestCountSum / (double)stats->captureRequestCountSamples : 0.0;
        double captureCompleteAvg = stats->captureCompleteCountSamples > 0 ?
            (double)stats->captureCompleteCountSum / (double)stats->captureCompleteCountSamples : 0.0;
        double captureOffsetAvg = stats->captureOffsetSamples > 0 ?
            (double)stats->captureOffsetSum / (double)stats->captureOffsetSamples : 0.0;
        printf("  cadence-capture:        usb-ts min=%llu max=%llu avg=%.1f samples=%llu zero=%llu repeated=%llu out-of-order=%llu request min=%llu max=%llu avg=%.1f complete min=%llu max=%llu avg=%.1f offset min=%llu max=%llu avg=%.1f layout-sum=%llu\n",
               (unsigned long long)stats->captureUSBTimestampDeltaMin,
               (unsigned long long)stats->captureUSBTimestampDeltaMax,
               usbTimestampAvg,
               (unsigned long long)stats->captureUSBTimestampDeltaSamples,
               (unsigned long long)stats->captureUSBTimestampZero,
               (unsigned long long)stats->captureUSBTimestampRepeated,
               (unsigned long long)stats->captureUSBTimestampOutOfOrder,
               (unsigned long long)stats->captureRequestCountMin,
               (unsigned long long)stats->captureRequestCountMax,
               captureRequestAvg,
               (unsigned long long)stats->captureCompleteCountMin,
               (unsigned long long)stats->captureCompleteCountMax,
               captureCompleteAvg,
               (unsigned long long)stats->captureOffsetMin,
               (unsigned long long)stats->captureOffsetMax,
               captureOffsetAvg,
               (unsigned long long)stats->captureLayoutSignatureSum);
        double queueBytesAvg = stats->playbackQueueBytesSamples > 0 ?
            (double)stats->playbackQueueBytesSum / (double)stats->playbackQueueBytesSamples : 0.0;
        double queueTransactionsAvg = stats->playbackQueueTransactionsSamples > 0 ?
            (double)stats->playbackQueueTransactionsSum / (double)stats->playbackQueueTransactionsSamples : 0.0;
        double queueRequestAvg = stats->playbackQueueRequestCountSamples > 0 ?
            (double)stats->playbackQueueRequestCountSum / (double)stats->playbackQueueRequestCountSamples : 0.0;
        double inFlightQueueAvg = stats->playbackInFlightAtQueueSamples > 0 ?
            (double)stats->playbackInFlightAtQueueSum / (double)stats->playbackInFlightAtQueueSamples : 0.0;
        printf("  cadence-playback-queue: attempts=%llu bytes min=%llu max=%llu avg=%.1f tx min=%llu max=%llu avg=%.1f request min=%llu max=%llu avg=%.1f inflight min=%llu max=%llu avg=%.1f layout-sum=%llu\n",
               (unsigned long long)stats->playbackQueueAttempts,
               (unsigned long long)stats->playbackQueueBytesMin,
               (unsigned long long)stats->playbackQueueBytesMax,
               queueBytesAvg,
               (unsigned long long)stats->playbackQueueTransactionsMin,
               (unsigned long long)stats->playbackQueueTransactionsMax,
               queueTransactionsAvg,
               (unsigned long long)stats->playbackQueueRequestCountMin,
               (unsigned long long)stats->playbackQueueRequestCountMax,
               queueRequestAvg,
               (unsigned long long)stats->playbackInFlightAtQueueMin,
               (unsigned long long)stats->playbackInFlightAtQueueMax,
               inFlightQueueAvg,
               (unsigned long long)stats->playbackQueueLayoutSignatureSum);
        double inFlightCompletionAvg = stats->playbackInFlightAtCompletionSamples > 0 ?
            (double)stats->playbackInFlightAtCompletionSum / (double)stats->playbackInFlightAtCompletionSamples : 0.0;
        double playbackRequestAvg = stats->playbackRequestCountSamples > 0 ?
            (double)stats->playbackRequestCountSum / (double)stats->playbackRequestCountSamples : 0.0;
        double playbackCompleteAvg = stats->playbackCompleteCountSamples > 0 ?
            (double)stats->playbackCompleteCountSum / (double)stats->playbackCompleteCountSamples : 0.0;
        printf("  cadence-playback-complete: inflight min=%llu max=%llu avg=%.1f request min=%llu max=%llu avg=%.1f complete min=%llu max=%llu avg=%.1f zero-complete=%llu layout-sum=%llu\n",
               (unsigned long long)stats->playbackInFlightAtCompletionMin,
               (unsigned long long)stats->playbackInFlightAtCompletionMax,
               inFlightCompletionAvg,
               (unsigned long long)stats->playbackRequestCountMin,
               (unsigned long long)stats->playbackRequestCountMax,
               playbackRequestAvg,
               (unsigned long long)stats->playbackCompleteCountMin,
               (unsigned long long)stats->playbackCompleteCountMax,
               playbackCompleteAvg,
               (unsigned long long)stats->playbackZeroCompleteTransactions,
               (unsigned long long)stats->playbackLayoutSignatureSum);
    }

    uint64_t playbackScheduleErrors = stats->playbackScheduleTooOld +
        stats->playbackScheduleTooNew +
        stats->playbackScheduleOutOfWindow +
        stats->playbackScheduleFallbacks;
    printf("streaming=%u\n", stats->streaming);
    printf("captureSubmitAttempts=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, captureSubmitAttempts) ?
                                stats->captureSubmitAttempts :
                                (STREAM_STATS_HAS_FIELD(payloadLength, captureTransfersSubmitted) ?
                                 stats->captureTransfersSubmitted : stats->captureTransfers)));
    printf("captureTransfersSubmitted=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, captureTransfersSubmitted) ?
                                stats->captureTransfersSubmitted : stats->captureTransfers));
    printf("captureTransfersCompleted=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, captureTransfersCompletedRaw) ?
                                stats->captureTransfersCompletedRaw : stats->captureTransfers));
    printf("captureTransfersSampled=%llu\n", (unsigned long long)stats->captureTransfers);
    printf("captureTransactionErrors=%llu\n", (unsigned long long)stats->captureTransactionFailures);
    printf("captureStatusFailures=%llu\n", (unsigned long long)stats->captureStatusFailures);
    printf("captureZeroCompleteTransactions=%llu\n", (unsigned long long)stats->captureZeroCompleteTransactions);
    printf("captureExpectedTransactions=%llu\n", (unsigned long long)stats->captureExpectedTransactions);
    if (STREAM_STATS_HAS_FIELD(payloadLength, captureRejectedSizeTransactions)) {
        printf("captureNominalSizeTransactions=%llu\n",
               (unsigned long long)stats->captureNominalSizeTransactions);
        printf("captureAlternateSizeTransactions=%llu\n",
               (unsigned long long)stats->captureAlternateSizeTransactions);
        printf("captureRejectedSizeTransactions=%llu\n",
               (unsigned long long)stats->captureRejectedSizeTransactions);
    }
    printf("captureOtherByteCountTransactions=%llu\n", (unsigned long long)stats->captureOtherByteCountTransactions);
    printf("captureShortTransfers=%llu\n", (unsigned long long)stats->captureShortTransfers);
    printf("filteredCaptureTransactions=%llu\n", (unsigned long long)stats->filteredCaptureTransactions);
    printf("playbackSubmitAttempts=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackSubmitAttempts) ?
                                stats->playbackSubmitAttempts :
                                (STREAM_STATS_HAS_FIELD(payloadLength, playbackTransfersSubmitted) ?
                                 stats->playbackTransfersSubmitted :
                                 (STREAM_STATS_HAS_FIELD(payloadLength, playbackQueueAttempts) ?
                                  stats->playbackQueueAttempts : stats->playbackTransfers))));
    printf("playbackTransfersSubmitted=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackTransfersSubmitted) ?
                                stats->playbackTransfersSubmitted :
                                (STREAM_STATS_HAS_FIELD(payloadLength, playbackQueueAttempts) ?
                                 stats->playbackQueueAttempts : stats->playbackTransfers)));
    printf("playbackTransfersCompleted=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackTransfersCompletedRaw) ?
                                stats->playbackTransfersCompletedRaw : stats->playbackTransfers));
    printf("playbackTransfersSampled=%llu\n", (unsigned long long)stats->playbackTransfers);
    printf("playbackTransferErrors=%llu\n", (unsigned long long)stats->playbackTransactionFailures);
    printf("preparedRuntimeSubmitCalls=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeSubmitCalls : 0));
    printf("preparedRuntimeCaptureSubmitCalls=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeCaptureSubmitCalls : 0));
    printf("preparedRuntimePlaybackSubmitCalls=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimePlaybackSubmitCalls : 0));
    printf("preparedRuntimeCompletionCalls=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeCompletionCalls : 0));
    printf("preparedRuntimeSubmitFailures=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeSubmitFailures : 0));
    printf("preparedRuntimeLiveLimitFailures=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeLiveLimitFailures : 0));
    printf("preparedRuntimeDescriptorMismatches=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeDescriptorMismatches : 0));
    printf("preparedRuntimeFallbackAllocations=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeFallbackAllocations : 0));
    printf("preparedRuntimeLiveRequests=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeLiveRequests : 0));
    printf("preparedRuntimeMaxLiveRequests=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeMaxLiveRequests : 0));
    printf("preparedRuntimeSubmittedFrames=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeSubmittedFrames : 0));
    printf("preparedRuntimeSubmittedBytes=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedRuntimeCancelledBytes) ?
                                stats->preparedRuntimeSubmittedBytes : 0));
    printf("preparedPlaybackRejectBridgeNull=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedPlaybackRejectDataBytesSum) ?
                                stats->preparedPlaybackRejectBridgeNull : 0));
    printf("preparedPlaybackRejectTransactionCount=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedPlaybackRejectDataBytesSum) ?
                                stats->preparedPlaybackRejectTransactionCount : 0));
    printf("preparedPlaybackRejectModulo=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedPlaybackRejectDataBytesSum) ?
                                stats->preparedPlaybackRejectModulo : 0));
    printf("preparedPlaybackRejectTransactionCountSum=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedPlaybackRejectDataBytesSum) ?
                                stats->preparedPlaybackRejectTransactionCountSum : 0));
    printf("preparedPlaybackRejectDataBytesSum=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, preparedPlaybackRejectDataBytesSum) ?
                                stats->preparedPlaybackRejectDataBytesSum : 0));
    printf("captureTransferPoolFallbackAllocations=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackTransferPoolFallbackAllocations) ?
                                stats->captureTransferPoolFallbackAllocations : 0));
    printf("playbackTransferPoolFallbackAllocations=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackTransferPoolFallbackAllocations) ?
                                stats->playbackTransferPoolFallbackAllocations : 0));
    printf("transferLedgerCapacity=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerCapacity : 0));
    printf("transferLedgerEntriesWritten=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerEntriesWritten : 0));
    printf("transferLedgerEntriesOverwritten=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerEntriesOverwritten : 0));
    printf("transferLedgerCaptureQueueEntries=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerCaptureQueueEntries : 0));
    printf("transferLedgerCaptureCompleteEntries=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerCaptureCompleteEntries : 0));
    printf("transferLedgerPlaybackQueueEntries=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerPlaybackQueueEntries : 0));
    printf("transferLedgerPlaybackCompleteEntries=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerPlaybackCompleteEntries : 0));
    printf("transferLedgerPlaybackImplicitFirstFrameNumbers=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerPlaybackImplicitFirstFrameNumbers : 0));
    printf("transferLedgerPlaybackFirstFrameMin=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerPlaybackFirstFrameMin : 0));
    printf("transferLedgerPlaybackFirstFrameMax=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerPlaybackFirstFrameMax : 0));
    printf("transferLedgerOutputReadFrames=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerOutputReadFrames : 0));
    printf("transferLedgerOutputStartupSilenceFrames=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerOutputStartupSilenceFrames : 0));
    printf("transferLedgerOutputActiveUnderrunFrames=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerOutputActiveUnderrunFrames : 0));
    printf("transferLedgerOutputElasticDropFrames=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerOutputElasticDropFrames : 0));
    printf("transferLedgerOutputElasticReplayFrames=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, transferLedgerOutputElasticReplayFrames) ?
                                stats->transferLedgerOutputElasticReplayFrames : 0));
    printf("playbackPayloadGuardChecks=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackPayloadGuardMismatches) ?
                                stats->playbackPayloadGuardChecks : 0));
    printf("playbackPayloadGuardMismatches=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, playbackPayloadGuardMismatches) ?
                                stats->playbackPayloadGuardMismatches : 0));
    printf("playbackScheduleErrors=%llu\n", (unsigned long long)playbackScheduleErrors);
    if (STREAM_STATS_HAS_FIELD(payloadLength, playbackQueueFailureStartupSilenceFrames)) {
        printf("playbackQueueFailureConsumedFrames=%llu\n",
               (unsigned long long)stats->playbackQueueFailureConsumedFrames);
        printf("playbackQueueFailureStartupSilenceFrames=%llu\n",
               (unsigned long long)stats->playbackQueueFailureStartupSilenceFrames);
        printf("playbackQueueFailureExplicit=%llu\n",
               (unsigned long long)stats->playbackQueueFailureExplicit);
    }
    printf("playbackReschedules=%llu\n", (unsigned long long)stats->playbackReschedules);
    if (STREAM_STATS_HAS_FIELD(payloadLength, captureQueueDepth)) {
        printf("logicalIsoFramesPerTransfer=%u\n", stats->logicalIsoFramesPerTransfer);
        printf("captureIsoFramesPerTransfer=%u\n", stats->captureIsoFramesPerTransfer);
        printf("playbackBaseIsoFramesPerTransfer=%u\n", stats->playbackBaseIsoFramesPerTransfer);
        printf("playbackIsoFramesPerTransfer=%u\n", stats->playbackIsoFramesPerTransfer);
        printf("playbackCoalesceTransfers=%u\n", stats->playbackCoalesceTransfers);
        printf("captureQueueDepth=%u\n", stats->captureQueueDepth);
        printf("playbackQueueTarget=%u\n", stats->playbackQueueTarget);
    }
    printf("outputRingFrames=%u\n", stats->outputRingFrames);
    printf("outputFramesWritten=%llu\n", (unsigned long long)stats->outputFramesWritten);
    printf("outputFramesRead=%llu\n", (unsigned long long)stats->outputFramesRead);
    printf("outputUnderruns=%llu\n", (unsigned long long)stats->outputUnderruns);
    printf("outputActiveUnderruns=%llu\n", (unsigned long long)stats->outputActiveUnderruns);
    printf("outputElasticDrops=%llu\n", (unsigned long long)stats->outputElasticDrops);
    printf("outputElasticReplays=%llu\n", (unsigned long long)stats->outputElasticReplays);
    printf("outputTimelineResets=%llu\n", (unsigned long long)stats->outputTimelineResets);
    printf("outputLateWriteFrames=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, outputLateWriteBatches) ? stats->outputLateWriteFrames : 0));
    printf("outputLateWriteBatches=%llu\n",
           (unsigned long long)(STREAM_STATS_HAS_FIELD(payloadLength, outputLateWriteBatches) ? stats->outputLateWriteBatches : 0));
    printf("outputPanicFlags=%llu\n", (unsigned long long)stats->outputPanicFlags);
    printf("clockAnchorValid=%u\n", stats->clockAnchorValid);
    printf("clockAcceptedAnchors=%llu\n", (unsigned long long)stats->clockAcceptedAnchors);
    printf("clockRejectedAnchors=%llu\n", (unsigned long long)stats->clockRejectedAnchors);
    printf("clockAnchorResets=%llu\n", (unsigned long long)stats->clockAnchorResets);
    if (STREAM_STATS_HAS_FIELD(payloadLength, playbackLayoutSignatureSum)) {
        printf("cadenceExpectedTransferTicks=%llu\n", (unsigned long long)stats->cadenceExpectedTransferTicks);
        printf("captureCompletionDeltaOutliers=%llu\n", (unsigned long long)stats->captureCompletionDeltaOutliers);
        printf("playbackCompletionDeltaOutliers=%llu\n", (unsigned long long)stats->playbackCompletionDeltaOutliers);
        printf("captureToPlaybackQueueDeltaOutliers=%llu\n", (unsigned long long)stats->captureToPlaybackQueueDeltaOutliers);
        printf("captureUSBTimestampOutOfOrder=%llu\n", (unsigned long long)stats->captureUSBTimestampOutOfOrder);
        printf("captureUSBTimestampRepeated=%llu\n", (unsigned long long)stats->captureUSBTimestampRepeated);
        printf("captureUSBTimestampZero=%llu\n", (unsigned long long)stats->captureUSBTimestampZero);
        printf("playbackZeroCompleteTransactions=%llu\n", (unsigned long long)stats->playbackZeroCompleteTransactions);
        printf("playbackQueueAttempts=%llu\n", (unsigned long long)stats->playbackQueueAttempts);
        printf("playbackInFlightAtQueueMax=%llu\n", (unsigned long long)stats->playbackInFlightAtQueueMax);
        printf("playbackInFlightAtCompletionMax=%llu\n", (unsigned long long)stats->playbackInFlightAtCompletionMax);
        printf("captureLayoutSignatureSum=%llu\n", (unsigned long long)stats->captureLayoutSignatureSum);
        printf("playbackQueueLayoutSignatureSum=%llu\n", (unsigned long long)stats->playbackQueueLayoutSignatureSum);
        printf("playbackLayoutSignatureSum=%llu\n", (unsigned long long)stats->playbackLayoutSignatureSum);
    }
    if (STREAM_STATS_HAS_FIELD(payloadLength, hotPathPlaybackCompletionTicksSamples)) {
        printf("hotPathCaptureHandlerTicksMin=%llu\n", (unsigned long long)stats->hotPathCaptureHandlerTicksMin);
        printf("hotPathCaptureHandlerTicksMax=%llu\n", (unsigned long long)stats->hotPathCaptureHandlerTicksMax);
        printf("hotPathCaptureHandlerTicksSum=%llu\n", (unsigned long long)stats->hotPathCaptureHandlerTicksSum);
        printf("hotPathCaptureHandlerTicksSamples=%llu\n", (unsigned long long)stats->hotPathCaptureHandlerTicksSamples);
        printf("hotPathCaptureDecodeTicksMin=%llu\n", (unsigned long long)stats->hotPathCaptureDecodeTicksMin);
        printf("hotPathCaptureDecodeTicksMax=%llu\n", (unsigned long long)stats->hotPathCaptureDecodeTicksMax);
        printf("hotPathCaptureDecodeTicksSum=%llu\n", (unsigned long long)stats->hotPathCaptureDecodeTicksSum);
        printf("hotPathCaptureDecodeTicksSamples=%llu\n", (unsigned long long)stats->hotPathCaptureDecodeTicksSamples);
        printf("hotPathCaptureRequeueTicksMin=%llu\n", (unsigned long long)stats->hotPathCaptureRequeueTicksMin);
        printf("hotPathCaptureRequeueTicksMax=%llu\n", (unsigned long long)stats->hotPathCaptureRequeueTicksMax);
        printf("hotPathCaptureRequeueTicksSum=%llu\n", (unsigned long long)stats->hotPathCaptureRequeueTicksSum);
        printf("hotPathCaptureRequeueTicksSamples=%llu\n", (unsigned long long)stats->hotPathCaptureRequeueTicksSamples);
        if (STREAM_STATS_HAS_FIELD(payloadLength, hotPathCaptureEnqueueTicksSamples)) {
            printf("hotPathCaptureEnqueueTicksMin=%llu\n", (unsigned long long)stats->hotPathCaptureEnqueueTicksMin);
            printf("hotPathCaptureEnqueueTicksMax=%llu\n", (unsigned long long)stats->hotPathCaptureEnqueueTicksMax);
            printf("hotPathCaptureEnqueueTicksSum=%llu\n", (unsigned long long)stats->hotPathCaptureEnqueueTicksSum);
            printf("hotPathCaptureEnqueueTicksSamples=%llu\n", (unsigned long long)stats->hotPathCaptureEnqueueTicksSamples);
        }
        printf("hotPathPlaybackQueueTicksMin=%llu\n", (unsigned long long)stats->hotPathPlaybackQueueTicksMin);
        printf("hotPathPlaybackQueueTicksMax=%llu\n", (unsigned long long)stats->hotPathPlaybackQueueTicksMax);
        printf("hotPathPlaybackQueueTicksSum=%llu\n", (unsigned long long)stats->hotPathPlaybackQueueTicksSum);
        printf("hotPathPlaybackQueueTicksSamples=%llu\n", (unsigned long long)stats->hotPathPlaybackQueueTicksSamples);
        printf("hotPathPlaybackFillTicksMin=%llu\n", (unsigned long long)stats->hotPathPlaybackFillTicksMin);
        printf("hotPathPlaybackFillTicksMax=%llu\n", (unsigned long long)stats->hotPathPlaybackFillTicksMax);
        printf("hotPathPlaybackFillTicksSum=%llu\n", (unsigned long long)stats->hotPathPlaybackFillTicksSum);
        printf("hotPathPlaybackFillTicksSamples=%llu\n", (unsigned long long)stats->hotPathPlaybackFillTicksSamples);
        printf("hotPathPlaybackEnqueueTicksMin=%llu\n", (unsigned long long)stats->hotPathPlaybackEnqueueTicksMin);
        printf("hotPathPlaybackEnqueueTicksMax=%llu\n", (unsigned long long)stats->hotPathPlaybackEnqueueTicksMax);
        printf("hotPathPlaybackEnqueueTicksSum=%llu\n", (unsigned long long)stats->hotPathPlaybackEnqueueTicksSum);
        printf("hotPathPlaybackEnqueueTicksSamples=%llu\n", (unsigned long long)stats->hotPathPlaybackEnqueueTicksSamples);
        printf("hotPathPlaybackCompletionTicksMin=%llu\n", (unsigned long long)stats->hotPathPlaybackCompletionTicksMin);
        printf("hotPathPlaybackCompletionTicksMax=%llu\n", (unsigned long long)stats->hotPathPlaybackCompletionTicksMax);
        printf("hotPathPlaybackCompletionTicksSum=%llu\n", (unsigned long long)stats->hotPathPlaybackCompletionTicksSum);
        printf("hotPathPlaybackCompletionTicksSamples=%llu\n", (unsigned long long)stats->hotPathPlaybackCompletionTicksSamples);
    }
}

#undef STREAM_STATS_HAS_FIELD
#undef PRINT_HOT_PATH_TIMING

static bool ParseBool(const char *text, uint8_t *outValue)
{
    if (strcmp(text, "on") == 0 || strcmp(text, "1") == 0 || strcmp(text, "true") == 0) {
        *outValue = 1;
        return true;
    }
    if (strcmp(text, "off") == 0 || strcmp(text, "0") == 0 || strcmp(text, "false") == 0) {
        *outValue = 0;
        return true;
    }
    return false;
}

static void Usage(const char *argv0)
{
    fprintf(stderr, "Usage:\n");
    fprintf(stderr, "  %s\n", argv0);
    fprintf(stderr, "  %s input-stats\n", argv0);
    fprintf(stderr, "  %s stream-stats\n", argv0);
    fprintf(stderr, "  %s transfer-ledger [count] [--from sequence] [--all]\n", argv0);
    fprintf(stderr, "    Stats and transfer ledger commands only connect to an existing bridge.\n");
    fprintf(stderr, "    Set OPENA8DJ_CONTROL_NO_WAKE=1 to prevent other commands from starting audio.\n");
    fprintf(stderr, "  %s list-profiles\n", argv0);
    fprintf(stderr, "  %s export-config [path]\n", argv0);
    fprintf(stderr, "  %s import-config path\n", argv0);
    fprintf(stderr, "  %s apply-preset name\n", argv0);
    fprintf(stderr, "  %s profile playback|timecode-vinyl|timecode-vinyl-low-noise|timecode-cd-line|phono|unlock\n", argv0);
    fprintf(stderr, "  %s input-mode 0|1|2|timecode-vinyl|timecode-cd-line|phono\n", argv0);
    fprintf(stderr, "  %s gnd-vinyl on|off\n", argv0);
    fprintf(stderr, "  %s gnd-cd-line on|off\n", argv0);
    fprintf(stderr, "  %s gnd-phono on|off\n", argv0);
    fprintf(stderr, "  %s software-lock on|off\n", argv0);
    fprintf(stderr, "  %s input-decode on|off\n", argv0);
    fprintf(stderr, "  %s input-transform A|B|C|D normal|swap|invert-left|invert-right|invert-both|swap-invert-left|swap-invert-right|swap-invert-both\n", argv0);
    fprintf(stderr, "  %s input-source A|B|C|D A|B|C|D\n", argv0);
}

int main(int argc, char **argv)
{
    if (argc == 2 && (strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0)) {
        Usage(argv[0]);
        return 0;
    }

    if (argc == 2 && strcmp(argv[1], "list-profiles") == 0) {
        PrintProfiles();
        return 0;
    }

    bool diagnostics = argc >= 2 &&
        (strcmp(argv[1], "input-stats") == 0 ||
         strcmp(argv[1], "stream-stats") == 0 ||
         strcmp(argv[1], "transfer-ledger") == 0);
    bool allowWake = !diagnostics && !EnvFlagEnabled("OPENA8DJ_CONTROL_NO_WAKE");
    int fd = -1;
    OpenA8DJControlPayload state;
    if (!ConnectAndReadState(allowWake, &fd, &state)) {
        fprintf(stderr, "OpenA8DJ HAL bridge is not available at %s\n", kSocketPath);
        return 1;
    }

    if (argc == 1) {
        PrintState(&state);
        close(fd);
        return 0;
    }

    if (argc == 2 && strcmp(argv[1], "input-stats") == 0) {
        OpenA8DJInputStatsPayload stats;
        if (!ReadStats(fd, &stats)) {
            fprintf(stderr, "Could not read Audio 8 DJ input stats\n");
            close(fd);
            return 1;
        }
        PrintInputStats(&stats);
        close(fd);
        return 0;
    }

    if (argc == 2 && strcmp(argv[1], "stream-stats") == 0) {
        OpenA8DJStreamStatsPayload stats;
        size_t payloadLength = 0;
        if (!ReadStreamStats(fd, &stats, &payloadLength)) {
            fprintf(stderr, "Could not read OpenA8DJ stream stats\n");
            close(fd);
            return 1;
        }
        PrintStreamStats(&stats, payloadLength);
        close(fd);
        return 0;
    }

    if (argc >= 2 && strcmp(argv[1], "transfer-ledger") == 0) {
        uint32_t maxEntries = 0;
        uint64_t startSequence = 0;
        bool dumpAll = false;
        for (int argi = 2; argi < argc; argi++) {
            if (strcmp(argv[argi], "--all") == 0) {
                dumpAll = true;
                continue;
            }
            if (strcmp(argv[argi], "--from") == 0 && argi + 1 < argc) {
                char *end = NULL;
                unsigned long long parsed = strtoull(argv[++argi], &end, 10);
                if (end == argv[argi] || *end != '\0') {
                    Usage(argv[0]);
                    close(fd);
                    return 2;
                }
                startSequence = (uint64_t)parsed;
                continue;
            }
            char *end = NULL;
            unsigned long parsed = strtoul(argv[argi], &end, 10);
            if (end == argv[argi] || *end != '\0' || parsed > UINT32_MAX) {
                Usage(argv[0]);
                close(fd);
                return 2;
            }
            maxEntries = (uint32_t)parsed;
        }
        uint8_t payload[4096];
        size_t payloadLength = 0;
        if (!dumpAll) {
            if (!ReadTransferLedger(fd, maxEntries, startSequence, payload, sizeof(payload), &payloadLength)) {
                fprintf(stderr, "Could not read OpenA8DJ transfer ledger\n");
                close(fd);
                return 1;
            }
            bool printed = PrintTransferLedger(payload, payloadLength);
            close(fd);
            return printed ? 0 : 1;
        }

        if (!ReadTransferLedger(fd, 1, 0, payload, sizeof(payload), &payloadLength)) {
            fprintf(stderr, "Could not read OpenA8DJ transfer ledger\n");
            close(fd);
            return 1;
        }
        OpenA8DJTransferLedgerDumpHeader header;
        if (!DecodeTransferLedgerHeader(payload, payloadLength, &header)) {
            close(fd);
            return 1;
        }
        uint64_t latest = header.latestSequence;
        uint64_t firstAvailable = latest > 0 ? header.overwritten + 1 : 0;
        if (startSequence != 0 && (firstAvailable == 0 || startSequence > firstAvailable)) {
            firstAvailable = startSequence;
        }
        uint64_t total = latest >= firstAvailable && firstAvailable != 0 ? latest - firstAvailable + 1 : 0;
        PrintTransferLedgerMetadata(&header, firstAvailable, total);

        uint64_t current = firstAvailable;
        while (current != 0 && current <= latest) {
            if (!ReadTransferLedger(fd, maxEntries, current, payload, sizeof(payload), &payloadLength)) {
                fprintf(stderr, "Could not read OpenA8DJ transfer ledger chunk from sequence %llu\n",
                        (unsigned long long)current);
                close(fd);
                return 1;
            }
            if (!DecodeTransferLedgerHeader(payload, payloadLength, &header)) {
                close(fd);
                return 1;
            }
            uint64_t lastSequence = current - 1;
            size_t printed = PrintTransferLedgerRows(payload, payloadLength, &header, latest, &lastSequence);
            if (printed == 0 || lastSequence < current) {
                break;
            }
            current = lastSequence + 1;
        }
        close(fd);
        return 0;
    }

    if ((argc == 2 || argc == 3) && strcmp(argv[1], "export-config") == 0) {
        if (argc == 2 || strcmp(argv[2], "-") == 0) {
            ExportConfig(stdout, &state);
        } else if (!WriteConfigFile(argv[2], &state)) {
            fprintf(stderr, "Could not write config to %s\n", argv[2]);
            close(fd);
            return 1;
        }
        close(fd);
        return 0;
    }

    if (argc == 4 && strcmp(argv[1], "input-transform") == 0) {
        int pair = ParseInputPair(argv[2]);
        uint8_t transform = 0;
        if (pair < 0 || !ParseInputTransform(argv[3], &transform)) {
            Usage(argv[0]);
            close(fd);
            return 2;
        }
        SetInputTransform(&state, pair, transform);
    } else if (argc == 4 && strcmp(argv[1], "input-source") == 0) {
        int pair = ParseInputPair(argv[2]);
        int source = ParseInputPair(argv[3]);
        if (pair < 0 || source < 0) {
            Usage(argv[0]);
            close(fd);
            return 2;
        }
        state.inputSource[pair] = (uint8_t)source;
    } else if (argc == 3 && strcmp(argv[1], "import-config") == 0) {
        char *json = ReadTextFile(argv[2]);
        if (json == NULL) {
            fprintf(stderr, "Could not read config from %s\n", argv[2]);
            close(fd);
            return 1;
        }
        bool ok = ApplyConfigJSON(json, &state);
        free(json);
        if (!ok) {
            fprintf(stderr, "Could not parse or apply config from %s\n", argv[2]);
            close(fd);
            return 2;
        }
    } else if (argc != 3) {
        Usage(argv[0]);
        close(fd);
        return 2;
    } else if (strcmp(argv[1], "input-mode") == 0) {
        uint8_t mode = 0;
        if (!ParseInputMode(argv[2], &mode)) {
            Usage(argv[0]);
            close(fd);
            return 2;
        }
        state.inputMode = mode;
    } else if (strcmp(argv[1], "profile") == 0) {
        if (!ApplyProfile(argv[2], &state)) {
            Usage(argv[0]);
            close(fd);
            return 2;
        }
    } else if (strcmp(argv[1], "apply-preset") == 0) {
        if (!ApplyPreset(argv[2], &state)) {
            fprintf(stderr, "Unknown preset: %s\n", argv[2]);
            Usage(argv[0]);
            close(fd);
            return 2;
        }
    } else {
        uint8_t value = 0;
        if (!ParseBool(argv[2], &value)) {
            Usage(argv[0]);
            close(fd);
            return 2;
        }
        if (strcmp(argv[1], "gnd-vinyl") == 0) {
            state.gndLiftTCVinyl = value;
        } else if (strcmp(argv[1], "gnd-cd-line") == 0) {
            state.gndLiftTCCDLine = value;
        } else if (strcmp(argv[1], "gnd-phono") == 0) {
            state.gndLiftPhono = value;
        } else if (strcmp(argv[1], "software-lock") == 0) {
            state.softwareLock = value;
        } else if (strcmp(argv[1], "input-decode") == 0) {
            state.inputDecodeEnabled = value;
        } else {
            Usage(argv[0]);
            close(fd);
            return 2;
        }
    }

    if (!SendStateAndReadBack(&fd, allowWake, &state)) {
        fprintf(stderr, "Could not write Audio 8 DJ controls\n");
        if (fd >= 0) {
            close(fd);
        }
        return 1;
    }
    PrintState(&state);
    close(fd);
    return 0;
}

// Exercise the macOS decoder and FIFO without opening the USB device.
#import <objc/runtime.h>
#define OPENA8DJ_INPUT_SPSC_RING 0
#define OPENA8DJ_ENABLE_INPUT_DECODE 1
#define OPENA8DJ_ENABLE_INPUT_CHECKS 0
#import "../src/hal/OpenA8DJUSB.m"
#include <assert.h>

@interface OpenA8DJUSBEngine (CaptureTest)
- (uint32_t)decodeCaptureBytes:(const uint8_t *)bytes
                       length:(NSUInteger)length
                    timestamp:(uint64_t)timestamp;
@end

static void CheckRingOverflow(void)
{
    FloatRing ring;
    RingInit(&ring, 4, 2, true);
    const float input[] = {1, -1, 2, -2, 3, -3, 4, -4, 5, -5, 6, -6};
    float output[10];
    uint32_t dropped = 0;
    uint64_t timestamp = mach_absolute_time();

    assert(RingWriteWithDropped(&ring, input, 2, &dropped, timestamp) == 2);
    assert(dropped == 0);
    assert(RingRead(&ring, output, 1, true) == 1);
    assert(output[0] == 1 && output[1] == -1);

    assert(RingWriteWithDropped(&ring, input + 4, 4, &dropped, timestamp) == 4);
    assert(dropped == 1 && ring.captureStats.droppedFrames == 1);
    assert(RingRead(&ring, output, 5, true) == 4);
    assert(memcmp(output, input + 4, 8 * sizeof(float)) == 0);
    assert(output[8] == 0 && output[9] == 0);
    assert(ring.captureStats.timedReads == 2);
    assert(ring.captureStats.peakDepthAtRead == 4);
    assert(ring.captureStats.shortReadFrames == 1);
    assert(ring.captureStats.writeCalls == 2);

    RingClear(&ring);
    assert(RingRead(&ring, output, 5, true) == 0);
    assert(ring.captureStats.timedReads == 0 && ring.captureStats.writeCalls == 0);
    RingDestroy(&ring);
}

static int32_t SampleValue(uint32_t frame, uint32_t channel)
{
    return ((int32_t)(8 * frame + channel) - 30) * 12345;
}

static void CheckDecodeAcrossTransactions(void)
{
    enum { frameCount = 23 };
    uint8_t bytes[frameCount * kOutputUSBBytesPerFrame] = {0};
    for (uint32_t frame = 0; frame < frameCount; frame++) {
        for (uint32_t stream = 0; stream < kStreams; stream++) {
            for (uint32_t byte = 0; byte < 6; byte++) {
                uint32_t channel = 2 * stream + byte / 3;
                uint32_t value = (uint32_t)SampleValue(frame, channel);
                size_t index = frame * kOutputUSBBytesPerFrame +
                    (byte + (byte >= 3 ? 2 : 1)) * kStreams + stream;
                bytes[index] = (uint8_t)(value >> (8 * (2 - byte % 3)));
            }
        }
    }

    OpenA8DJUSBEngine *engine = [[OpenA8DJUSBEngine alloc] initWithSampleRate:48000];
    // Select mode 2 in the fixture without opening the device.
    Ivar specIvar = class_getInstanceVariable([OpenA8DJUSBEngine class], "_spec");
    assert(specIvar != NULL);
    CaiaqDeviceSpec spec = { .dataAlignment = 2 };
    memcpy((uint8_t *)(__bridge void *)engine + ivar_getOffset(specIvar), &spec, sizeof(spec));

    [engine setInputDecodeActive:YES];
    float output[frameCount * kChannels];
    uint64_t timestamp = mach_absolute_time();
    size_t split = 6 * kOutputUSBBytesPerFrame + 11;

    assert([engine decodeCaptureBytes:bytes length:split timestamp:timestamp] == 6);
    assert([engine readInput:output frames:6 channels:kChannels] == 6);
    assert([engine decodeCaptureBytes:bytes + split length:sizeof(bytes) - split
                            timestamp:timestamp] == frameCount - 6);
    assert([engine readInput:output + 6 * kChannels frames:frameCount - 6
                    channels:kChannels] == frameCount - 6);
    for (uint32_t frame = 0; frame < frameCount; frame++) {
        for (uint32_t channel = 0; channel < kChannels; channel++) {
            assert(output[frame * kChannels + channel] ==
                   (float)SampleValue(frame, channel) / 8388608.0f);
        }
    }
}

int main(void)
{
    @autoreleasepool {
        CheckRingOverflow();
        CheckDecodeAcrossTransactions();
    }
    puts("HAL capture batch OK");
    return 0;
}

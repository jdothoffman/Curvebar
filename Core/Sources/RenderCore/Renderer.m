#import "RenderCore.h"

#include <Accelerate/Accelerate.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

enum { kRingSize = AORendererHistoryLimit * 2 };  // power of two; the spare half keeps readers clear of the writer

typedef struct {
    AudioBufferList list;
    AudioBuffer second;
} StereoBufferList;

struct AORenderer {
    uint32_t maxFrames;
    uint32_t outputChannel[2];
    float *dry[2];
    float *wet[2];
    StereoBufferList dryList;
    StereoBufferList wetList;
    float gain[2];
    float gate;

    CFTypeRef block;  // AVAudioEngineManualRenderingBlock, retained

    _Atomic float targetGain[2];
    _Atomic float targetGate;
    _Atomic bool hasSignal;
    _Atomic uint64_t callbacks;
    _Atomic uint64_t missed;

    _Atomic uint64_t written;
    _Atomic float ring[kRingSize];
};

typedef struct {
    float *data;
    uint32_t stride;
} Channel;

static void PointList(StereoBufferList *list, float *const channels[2], uint32_t frames) {
    list->list.mNumberBuffers = 2;
    for (int c = 0; c < 2; c++) {
        list->list.mBuffers[c] = (AudioBuffer){1, frames * (uint32_t)sizeof(float), channels[c]};
    }
}

static uint32_t ChannelCount(const AudioBufferList *list) {
    uint32_t count = 0;
    for (uint32_t i = 0; i < list->mNumberBuffers; i++) count += list->mBuffers[i].mNumberChannels;
    return count;
}

static uint32_t FrameCount(const AudioBufferList *list) {
    for (uint32_t i = 0; i < list->mNumberBuffers; i++) {
        const AudioBuffer *b = &list->mBuffers[i];
        if (b->mNumberChannels > 0 && b->mData) {
            return b->mDataByteSize / (b->mNumberChannels * (uint32_t)sizeof(float));
        }
    }
    return 0;
}

// Finds a channel by its index across all buffers, interleaved or not.
static Channel FindChannel(const AudioBufferList *list, uint32_t index) {
    for (uint32_t i = 0; i < list->mNumberBuffers; i++) {
        const AudioBuffer *b = &list->mBuffers[i];
        if (index < b->mNumberChannels) {
            return (Channel){b->mData ? (float *)b->mData + index : NULL, b->mNumberChannels};
        }
        index -= b->mNumberChannels;
    }
    return (Channel){NULL, 0};
}

AORenderer *AORendererCreate(uint32_t maxFrames) {
    if (maxFrames == 0) return NULL;
    AORenderer *r = calloc(1, sizeof(AORenderer));
    if (!r) return NULL;
    r->maxFrames = maxFrames;
    r->outputChannel[1] = 1;
    for (int c = 0; c < 2; c++) {
        r->dry[c] = calloc(maxFrames, sizeof(float));
        r->wet[c] = calloc(maxFrames, sizeof(float));
        r->gain[c] = 1;
        atomic_init(&r->targetGain[c], 1);
        if (!r->dry[c] || !r->wet[c]) {
            AORendererDestroy(r);
            return NULL;
        }
    }
    return r;
}

void AORendererDestroy(AORenderer *r) {
    for (int c = 0; c < 2; c++) {
        free(r->dry[c]);
        free(r->wet[c]);
    }
    if (r->block) CFRelease(r->block);
    free(r);
}

void AORendererSetOutputChannels(AORenderer *r, uint32_t left, uint32_t right) {
    r->outputChannel[0] = left;
    r->outputChannel[1] = right;
}

void AORendererSetGains(AORenderer *r, float left, float right) {
    atomic_store_explicit(&r->targetGain[0], left, memory_order_relaxed);
    atomic_store_explicit(&r->targetGain[1], right, memory_order_relaxed);
}

void AORendererSetOutputEnabled(AORenderer *r, bool enabled) {
    atomic_store_explicit(&r->targetGate, enabled ? 1.0f : 0.0f, memory_order_relaxed);
}

bool AORendererTakeSignal(AORenderer *r) {
    return atomic_exchange_explicit(&r->hasSignal, false, memory_order_relaxed);
}

uint64_t AORendererCallbackCount(const AORenderer *r) {
    return atomic_load_explicit(&r->callbacks, memory_order_relaxed);
}

uint64_t AORendererMissedCount(const AORenderer *r) {
    return atomic_load_explicit(&r->missed, memory_order_relaxed);
}

void AORendererCopyRecent(const AORenderer *r, float *output, uint32_t count) {
    if (count > AORendererHistoryLimit) count = AORendererHistoryLimit;
    uint64_t start = atomic_load_explicit(&r->written, memory_order_acquire) + kRingSize - count;
    for (uint32_t i = 0; i < count; i++) {
        output[i] = atomic_load_explicit(&r->ring[(start + i) & (kRingSize - 1)], memory_order_relaxed);
    }
}

// Runs the EQ over the dry buffers. On any failure the dry signal passes through, never a dropout.
static void RenderSlice(AORenderer *r, uint32_t frames) {
    PointList(&r->wetList, r->wet, frames);
    OSStatus error = noErr;
    AVAudioEngineManualRenderingStatus status = AVAudioEngineManualRenderingStatusError;
    if (r->block) {
        __unsafe_unretained AVAudioEngineManualRenderingBlock block =
            (__bridge AVAudioEngineManualRenderingBlock)r->block;
        status = block(frames, &r->wetList.list, &error);
    }
    if (status != AVAudioEngineManualRenderingStatusSuccess) {
        for (int c = 0; c < 2; c++) memcpy(r->wet[c], r->dry[c], frames * sizeof(float));
        atomic_fetch_add_explicit(&r->missed, 1, memory_order_relaxed);
    } else {
        // The engine may hand back its own memory instead of filling ours.
        for (int c = 0; c < 2; c++) {
            float *rendered = r->wetList.list.mBuffers[c].mData;
            if (rendered && rendered != r->wet[c]) memcpy(r->wet[c], rendered, frames * sizeof(float));
        }
    }
}

OSStatus AORendererIOProc(AudioObjectID device, const AudioTimeStamp *now,
                          const AudioBufferList *input, const AudioTimeStamp *inputTime,
                          AudioBufferList *output, const AudioTimeStamp *outputTime, void *client) {
    AORenderer *r = client;
    for (uint32_t i = 0; i < output->mNumberBuffers; i++) {
        if (output->mBuffers[i].mData) memset(output->mBuffers[i].mData, 0, output->mBuffers[i].mDataByteSize);
    }
    atomic_fetch_add_explicit(&r->callbacks, 1, memory_order_relaxed);

    uint32_t inputChannels = ChannelCount(input);
    uint32_t total = FrameCount(output);
    if (inputChannels < 2 || total == 0) return noErr;

    Channel tap[2], out[2];
    for (uint32_t c = 0; c < 2; c++) {
        tap[c] = FindChannel(input, inputChannels - 2 + c);
        out[c] = FindChannel(output, r->outputChannel[c]);
        if (!tap[c].data) return noErr;
    }
    uint32_t available = FrameCount(input);
    if (available < total) total = available;

    for (uint32_t offset = 0; offset < total;) {
        uint32_t frames = total - offset;
        if (frames > r->maxFrames) frames = r->maxFrames;

        for (int c = 0; c < 2; c++) {
            const float *source = tap[c].data + (size_t)offset * tap[c].stride;
            if (!atomic_load_explicit(&r->hasSignal, memory_order_relaxed)) {
                float peak = 0;
                vDSP_maxmgv(source, tap[c].stride, &peak, frames);
                if (peak > 0) atomic_store_explicit(&r->hasSignal, true, memory_order_relaxed);
            }
            float start = r->gain[c];
            float target = atomic_load_explicit(&r->targetGain[c], memory_order_relaxed);
            float step = (target - start) / (float)frames;
            vDSP_vrampmul(source, tap[c].stride, &start, &step, r->dry[c], 1, frames);
            r->gain[c] = target;
        }

        RenderSlice(r, frames);

        float gateTarget = atomic_load_explicit(&r->targetGate, memory_order_relaxed);
        float gateStep = (gateTarget - r->gate) / (float)frames;
        const float low = -1, high = 1;
        for (int c = 0; c < 2; c++) {
            float start = r->gate;
            vDSP_vrampmul(r->wet[c], 1, &start, &gateStep, r->wet[c], 1, frames);
            vDSP_vclip(r->wet[c], 1, &low, &high, r->wet[c], 1, frames);
            if (out[c].data) {
                float *destination = out[c].data + (size_t)offset * out[c].stride;
                for (uint32_t i = 0; i < frames; i++) destination[i * out[c].stride] = r->wet[c][i];
            }
        }
        r->gate = gateTarget;

        uint64_t written = atomic_load_explicit(&r->written, memory_order_relaxed);
        for (uint32_t i = 0; i < frames; i++) {
            atomic_store_explicit(&r->ring[(written + i) & (kRingSize - 1)],
                                  0.5f * (r->wet[0][i] + r->wet[1][i]), memory_order_relaxed);
        }
        atomic_store_explicit(&r->written, written + frames, memory_order_release);
        offset += frames;
    }
    return noErr;
}

BOOL AORendererSetInput(AORenderer *r, AVAudioEngine *engine, AVAudioFormat *format) {
    return [engine.inputNode setManualRenderingInputPCMFormat:format
                                                   inputBlock:^const AudioBufferList *(AVAudioFrameCount frames) {
        if (frames > r->maxFrames) return NULL;
        PointList(&r->dryList, r->dry, frames);
        return &r->dryList.list;
    }];
}

void AORendererAttachEngine(AORenderer *r, AVAudioEngine *engine) {
    if (r->block) CFRelease(r->block);
    r->block = CFBridgingRetain(engine.manualRenderingBlock);
}

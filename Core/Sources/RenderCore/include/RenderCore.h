// The audio-thread half of Curvebar. After setup nothing here allocates, locks, or calls Swift.
#pragma once

#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>

CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN

typedef struct AORenderer AORenderer;

// `maxFrames` is the largest slice handed to the EQ; longer device buffers are split.
AORenderer *_Nullable AORendererCreate(uint32_t maxFrames);
// Only call once the IOProc has been destroyed.
void AORendererDestroy(AORenderer *renderer);

// Setup, before the IOProc starts. Zero-based output channels that carry left and right.
void AORendererSetOutputChannels(AORenderer *renderer, uint32_t left, uint32_t right);

// Safe from any thread while running. Changes are ramped over one slice.
void AORendererSetGains(AORenderer *renderer, float left, float right);
void AORendererSetOutputEnabled(AORenderer *renderer, bool enabled);

// Whether the tap has delivered a non-zero sample since the last call. Without permission it delivers only zeros.
bool AORendererTakeSignal(AORenderer *renderer);
uint64_t AORendererCallbackCount(const AORenderer *renderer);
// Slices the EQ declined to render, which were passed through unprocessed.
uint64_t AORendererMissedCount(const AORenderer *renderer);

// Most recent mono output, oldest first. At most AORendererHistoryLimit samples.
#define AORendererHistoryLimit 8192
void AORendererCopyRecent(const AORenderer *renderer, float *output, uint32_t count);

// AudioDeviceIOProc. `client` is the AORenderer. The tap is the last two input channels.
OSStatus AORendererIOProc(AudioObjectID device, const AudioTimeStamp *now,
                          const AudioBufferList *input, const AudioTimeStamp *inputTime,
                          AudioBufferList *output, const AudioTimeStamp *outputTime,
                          void *_Nullable client);

CF_EXTERN_C_END
CF_ASSUME_NONNULL_END

#ifdef __OBJC__
#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN
// Makes `engine` (already in realtime manual rendering mode) the renderer's EQ stage.
// Done in Objective-C so the render and input blocks reach the audio thread without Swift thunks.
FOUNDATION_EXPORT BOOL AORendererSetInput(AORenderer *renderer, AVAudioEngine *engine, AVAudioFormat *format);
// Call after the engine has started.
FOUNDATION_EXPORT void AORendererAttachEngine(AORenderer *renderer, AVAudioEngine *engine);
NS_ASSUME_NONNULL_END
#endif

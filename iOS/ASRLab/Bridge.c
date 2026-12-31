#include "Bridge.h"
#include "whisper.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include <stdbool.h>
#ifdef __APPLE__
#include <AudioToolbox/AudioToolbox.h>
#include <CoreFoundation/CoreFoundation.h>
#endif

enum { rate = 16000, limit = 60 * rate };
struct EMRecognition {
    atomic_bool cancelled;
    struct whisper_context *ctx;
};

EMRecognition *EMCreate(void) {
    EMRecognition *job = calloc(1, sizeof(*job));
    if (job) atomic_init(&job->cancelled, false);
    return job;
}
void EMRelease(EMRecognition *job) {
    if (!job) return;
    if (job->ctx) whisper_free(job->ctx);
    free(job);
}
void EMAbort(EMRecognition *job) { atomic_store(&job->cancelled, true); }
static bool stopped(void *job) {
    return atomic_load(&((EMRecognition *)job)->cancelled);
}

static bool EMHasSignal(const float *samples, int count) {
    if (!samples || count < rate / 4 || count > limit) return false;
    int loud = 0;
    for (int i = 0; i < count; ++i) {
        if (!isfinite(samples[i])) return false;
        if (fabsf(samples[i]) > 0.003f) ++loud;
    }
    return loud >= 240;
}

#ifdef __APPLE__
static int readAudio(EMRecognition *job, const char *path, float *samples) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL,(const UInt8 *)path,
                                                          (CFIndex)strlen(path),false);
    if (!url) return -1;
    ExtAudioFileRef audio = NULL;
    OSStatus rc = ExtAudioFileOpenURL(url,&audio);
    CFRelease(url);
    if (rc != noErr || !audio) return -1;
    AudioStreamBasicDescription fmt = {0};
    fmt.mSampleRate = rate;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagsNativeFloatPacked;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = 1;
    fmt.mBitsPerChannel = 32;
    fmt.mBytesPerFrame = fmt.mBytesPerPacket = sizeof(float);
    rc = ExtAudioFileSetProperty(audio,kExtAudioFileProperty_ClientDataFormat,sizeof(fmt),&fmt);
    int total = 0;
    while (rc == noErr && total <= limit && !stopped(job)) {
        UInt32 frames = (UInt32)(limit + 1 - total);
        if (frames > 8192) frames = 8192;
        AudioBufferList out = {0};
        out.mNumberBuffers = 1;
        out.mBuffers[0].mNumberChannels = 1;
        out.mBuffers[0].mDataByteSize = frames * sizeof(float);
        out.mBuffers[0].mData = samples + total;
        rc = ExtAudioFileRead(audio,&frames,&out);
        if (rc != noErr || !frames) break;
        total += (int)frames;
    }
    ExtAudioFileDispose(audio);
    return rc == noErr && total <= limit && !stopped(job) ? total : -1;
}
#endif

static int recognize(EMRecognition *job, const char *model, const float *samples, int count) {
    if (!EMHasSignal(samples,count) || stopped(job) || job->ctx) return 0;
    struct whisper_context_params options = whisper_context_default_params();
    options.use_gpu = false;
    job->ctx = whisper_init_from_file_with_params(model,options);
    if (!job->ctx || stopped(job)) return 0;
    struct whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = 2;
    p.language = "en";
    p.translate = false;
    p.no_context = true;
    p.no_timestamps = false;
    p.single_segment = false;
    p.greedy.best_of = 1;
    p.temperature_inc = 0;
    p.print_progress = p.print_realtime = p.print_timestamps = p.print_special = false;
    p.abort_callback = stopped;
    p.abort_callback_user_data = job;
    if (whisper_full(job->ctx,p,samples,count) != 0 || stopped(job)) return 0;
    return whisper_full_n_segments(job->ctx);
}

#ifdef __APPLE__
int EMRun(EMRecognition *job, const char *model, const char *file) {
    if (!job || !model || !file || stopped(job)) return 0;
    float *samples = malloc((limit + 1) * sizeof(float));
    if (!samples) return 0;
    int count = readAudio(job,file,samples);
    int segments = recognize(job,model,samples,count);
    free(samples);
    return segments;
}
#endif
const char *EMText(const EMRecognition *job, int i) {
    return whisper_full_get_segment_text(job->ctx,i);
}
static int millis(int64_t frames) { return frames >= 0 && frames <= 6015 ? (int)frames * 10 : -1; }
int EMStart(const EMRecognition *job, int i) { return millis(whisper_full_get_segment_t0(job->ctx,i)); }
int EMEnd(const EMRecognition *job, int i) { return millis(whisper_full_get_segment_t1(job->ctx,i)); }

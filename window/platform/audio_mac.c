// FM-1 window live audio output.
//
// On macOS this uses the default-output AudioUnit. The Blood side pushes
// interleaved stereo float frames sourced from the board's 44,117.647 Hz
// (24 MHz / 544) 24-bit DMA ring; the render callback on the real-time thread
// linearly resamples them to the requested client rate and feeds the system
// output unit (which converts to the actual hardware rate).
//
// The queue is a lock-free single-producer/single-consumer ring of stereo
// frames. The UI thread only pushes and reads atomic counters; the audio
// thread never allocates, locks, or calls back into Blood. On non-Apple hosts
// every entry point stays linkable and open() reports unavailability.

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(__APPLE__)
#include <AudioToolbox/AudioToolbox.h>
#include <AudioUnit/AudioUnit.h>
#include <CoreAudio/CoreAudio.h>
#endif

#define FM1_AUDIO_RING_FRAMES 32768u
#define FM1_AUDIO_RING_MASK (FM1_AUDIO_RING_FRAMES - 1u)
#define FM1_BOARD_RATE_HZ (24000000.0 / 544.0)

typedef struct {
    _Atomic uint32_t read_pos;
    _Atomic uint32_t write_pos;
    _Atomic uint64_t underruns;
    _Atomic uint64_t overruns;
    _Atomic uint32_t had_data;
    _Atomic uint32_t active;
    _Atomic int32_t last_error;
    uint32_t rate_hz;
    double resample_ratio;
    float *ring; // interleaved L, R frames, FM1_AUDIO_RING_FRAMES * 2 floats
    // Consumer-only resampler state (only the audio thread touches these).
    double phase;
    float prev_l;
    float prev_r;
    uint32_t starving;
#if defined(__APPLE__)
    AudioUnit unit;
#endif
} Fm1AudioState;

static Fm1AudioState g_audio;

static void fm1_audio_reset_ring(uint32_t rate_hz) {
    atomic_store_explicit(&g_audio.read_pos, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_audio.write_pos, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_audio.underruns, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_audio.overruns, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_audio.had_data, 0u, memory_order_relaxed);
    g_audio.rate_hz = rate_hz;
    g_audio.resample_ratio = FM1_BOARD_RATE_HZ / (double)rate_hz;
    g_audio.phase = 1.0;
    g_audio.prev_l = 0.0f;
    g_audio.prev_r = 0.0f;
    g_audio.starving = 0u;
}

static void fm1_audio_record_underrun(void) {
    if (atomic_load_explicit(&g_audio.had_data, memory_order_relaxed) != 0u && g_audio.starving == 0u) {
        atomic_fetch_add_explicit(&g_audio.underruns, 1u, memory_order_relaxed);
        g_audio.starving = 1u;
    }
}

#if defined(__APPLE__)

static OSStatus fm1_audio_render(
    void *ref_con,
    AudioUnitRenderActionFlags *action_flags,
    const AudioTimeStamp *time_stamp,
    UInt32 bus_number,
    UInt32 frame_count,
    AudioBufferList *io_data
) {
    (void)ref_con;
    (void)action_flags;
    (void)time_stamp;
    (void)bus_number;
    if (io_data == NULL || io_data->mNumberBuffers == 0u || io_data->mBuffers[0].mData == NULL) {
        return noErr;
    }
    float *out = (float *)io_data->mBuffers[0].mData;
    io_data->mBuffers[0].mDataByteSize = frame_count * 2u * (UInt32)sizeof(float);

    uint32_t read = atomic_load_explicit(&g_audio.read_pos, memory_order_relaxed);
    uint32_t write = atomic_load_explicit(&g_audio.write_pos, memory_order_acquire);
    const float *ring = g_audio.ring;
    int starved = 0;
    UInt32 i = 0u;

    for (; i < frame_count; i += 1u) {
        while (g_audio.phase >= 1.0) {
            if (read == write) {
                starved = 1;
                break;
            }
            uint32_t idx = read & FM1_AUDIO_RING_MASK;
            g_audio.prev_l = ring[idx * 2u];
            g_audio.prev_r = ring[idx * 2u + 1u];
            read += 1u;
            g_audio.phase -= 1.0;
        }
        if (starved != 0) {
            break;
        }
        if (read == write) {
            starved = 1;
            break;
        }
        uint32_t idx = read & FM1_AUDIO_RING_MASK;
        double t = g_audio.phase;
        double inv = 1.0 - t;
        out[i * 2u] = (float)((double)g_audio.prev_l * inv + (double)ring[idx * 2u] * t);
        out[i * 2u + 1u] = (float)((double)g_audio.prev_r * inv + (double)ring[idx * 2u + 1u] * t);
        g_audio.phase += g_audio.resample_ratio;
    }

    if (starved != 0) {
        for (UInt32 j = i; j < frame_count; j += 1u) {
            out[j * 2u] = 0.0f;
            out[j * 2u + 1u] = 0.0f;
        }
    }

    atomic_store_explicit(&g_audio.read_pos, read, memory_order_release);

    if (starved != 0) {
        fm1_audio_record_underrun();
    } else if (frame_count > 0u) {
        g_audio.starving = 0u;
    }
    return noErr;
}

#endif

int32_t fm1_audio_open(uint32_t rate_hz) {
    if (rate_hz < 8000u || rate_hz > 192000u) {
        atomic_store_explicit(&g_audio.last_error, -2, memory_order_relaxed);
        return -2;
    }
    if (atomic_load_explicit(&g_audio.active, memory_order_relaxed) != 0u) {
        return 0;
    }
#if !defined(__APPLE__)
    atomic_store_explicit(&g_audio.last_error, -3, memory_order_relaxed);
    return -3;
#else
    float *ring = (float *)calloc((size_t)FM1_AUDIO_RING_FRAMES * 2u, sizeof(float));
    if (ring == NULL) {
        atomic_store_explicit(&g_audio.last_error, -4, memory_order_relaxed);
        return -4;
    }
    g_audio.ring = ring;
    g_audio.unit = NULL;
    fm1_audio_reset_ring(rate_hz);

    AudioComponentDescription desc;
    memset(&desc, 0, sizeof(desc));
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_DefaultOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;

    AudioComponent component = AudioComponentFindNext(NULL, &desc);
    if (component == NULL) {
        atomic_store_explicit(&g_audio.last_error, -3, memory_order_relaxed);
        free(ring);
        g_audio.ring = NULL;
        return -3;
    }
    OSStatus status = AudioComponentInstanceNew(component, &g_audio.unit);
    if (status != noErr) {
        atomic_store_explicit(&g_audio.last_error, status, memory_order_relaxed);
        g_audio.unit = NULL;
        free(ring);
        g_audio.ring = NULL;
        return -3;
    }

    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = (Float64)rate_hz;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    fmt.mFramesPerPacket = 1u;
    fmt.mChannelsPerFrame = 2u;
    fmt.mBitsPerChannel = 32u;
    fmt.mBytesPerFrame = 2u * (UInt32)sizeof(float);
    fmt.mBytesPerPacket = fmt.mBytesPerFrame;
    status = AudioUnitSetProperty(
        g_audio.unit,
        kAudioUnitProperty_StreamFormat,
        kAudioUnitScope_Input,
        0u,
        &fmt,
        sizeof(fmt)
    );
    if (status == noErr) {
        AURenderCallbackStruct cb;
        memset(&cb, 0, sizeof(cb));
        cb.inputProc = fm1_audio_render;
        cb.inputProcRefCon = &g_audio;
        status = AudioUnitSetProperty(
            g_audio.unit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0u,
            &cb,
            sizeof(cb)
        );
    }
    if (status == noErr) {
        status = AudioUnitInitialize(g_audio.unit);
    }
    if (status == noErr) {
        status = AudioOutputUnitStart(g_audio.unit);
    }
    if (status != noErr) {
        if (g_audio.unit != NULL) {
            AudioUnitUninitialize(g_audio.unit);
            AudioComponentInstanceDispose(g_audio.unit);
            g_audio.unit = NULL;
        }
        free(ring);
        g_audio.ring = NULL;
        atomic_store_explicit(&g_audio.last_error, status, memory_order_relaxed);
        return -3;
    }
    atomic_store_explicit(&g_audio.last_error, 0, memory_order_relaxed);
    atomic_store_explicit(&g_audio.active, 1u, memory_order_release);
    return 0;
#endif
}

void fm1_audio_close(void) {
#if defined(__APPLE__)
    if (atomic_load_explicit(&g_audio.active, memory_order_relaxed) != 0u) {
        if (g_audio.unit != NULL) {
            AudioOutputUnitStop(g_audio.unit);
            AudioUnitUninitialize(g_audio.unit);
            AudioComponentInstanceDispose(g_audio.unit);
            g_audio.unit = NULL;
        }
    }
#endif
    atomic_store_explicit(&g_audio.active, 0u, memory_order_release);
    if (g_audio.ring != NULL) {
        free(g_audio.ring);
        g_audio.ring = NULL;
    }
    atomic_store_explicit(&g_audio.read_pos, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_audio.write_pos, 0u, memory_order_relaxed);
}

uint64_t fm1_audio_push(const float *samples, size_t samples_len, uint64_t frame_count) {
    (void)samples_len;
    if (samples == NULL || frame_count == 0u) {
        return 0u;
    }
    if (atomic_load_explicit(&g_audio.active, memory_order_acquire) == 0u || g_audio.ring == NULL) {
        return 0u;
    }
    uint32_t read = atomic_load_explicit(&g_audio.read_pos, memory_order_acquire);
    uint32_t write = atomic_load_explicit(&g_audio.write_pos, memory_order_relaxed);
    uint32_t used = write - read;
    uint32_t space = (used >= FM1_AUDIO_RING_FRAMES) ? 0u : (FM1_AUDIO_RING_FRAMES - used);
    uint64_t accepted = frame_count;
    if (accepted > (uint64_t)space) {
        uint64_t dropped = accepted - (uint64_t)space;
        atomic_fetch_add_explicit(&g_audio.overruns, dropped, memory_order_relaxed);
        accepted = (uint64_t)space;
    }
    float *ring = g_audio.ring;
    for (uint64_t i = 0u; i < accepted; i += 1u) {
        uint32_t idx = write & FM1_AUDIO_RING_MASK;
        ring[idx * 2u] = samples[i * 2u];
        ring[idx * 2u + 1u] = samples[i * 2u + 1u];
        write += 1u;
    }
    atomic_store_explicit(&g_audio.write_pos, write, memory_order_release);
    if (accepted > 0u) {
        atomic_store_explicit(&g_audio.had_data, 1u, memory_order_relaxed);
    }
    return accepted;
}

uint32_t fm1_audio_active(void) {
    return atomic_load_explicit(&g_audio.active, memory_order_acquire);
}

uint32_t fm1_audio_rate(void) {
    return g_audio.rate_hz;
}

uint64_t fm1_audio_queued(void) {
    if (atomic_load_explicit(&g_audio.active, memory_order_acquire) == 0u) {
        return 0u;
    }
    uint32_t read = atomic_load_explicit(&g_audio.read_pos, memory_order_acquire);
    uint32_t write = atomic_load_explicit(&g_audio.write_pos, memory_order_acquire);
    uint32_t used = write - read;
    if (used > FM1_AUDIO_RING_FRAMES) {
        return (uint64_t)FM1_AUDIO_RING_FRAMES;
    }
    return (uint64_t)used;
}

uint64_t fm1_audio_underruns(void) {
    return atomic_load_explicit(&g_audio.underruns, memory_order_relaxed);
}

uint64_t fm1_audio_overruns(void) {
    return atomic_load_explicit(&g_audio.overruns, memory_order_relaxed);
}

int32_t fm1_audio_last_error(void) {
    return atomic_load_explicit(&g_audio.last_error, memory_order_relaxed);
}

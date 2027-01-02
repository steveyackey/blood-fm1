// FM-1 window live MIDI input.
//
// On macOS this opens a CoreMIDI client + input port and connects every MIDI
// source. The CoreMIDI read callback parses a MIDI 1.0 byte stream (channel
// voice messages, system common, clock/start/continue/stop; SysEx and active
// sensing/reset are ignored) and pushes complete messages into a lock-free
// single-producer/single-consumer ring of raw MIDI bytes. The UI thread drains
// the ring and injects bytes into the emulated FM-1 UART1 MIDI jack.
//
// The callback takes no locks, allocates nothing, and never calls back into
// Blood; it only touches per-source parser state, atomics and the ring. Ring
// overflow drops the newest message and counts it. Source hotplug is reported
// by a CoreMIDI notification callback that sets an atomic flag; the UI thread
// rescans sources when it next calls fm1_midi_refresh().
//
// On non-Apple hosts (or with FM1_MIDI_FORCE_STUB) every entry point stays
// linkable and open() reports unavailability (-3).

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#if defined(__APPLE__) && !defined(FM1_MIDI_FORCE_STUB)
#define FM1_MIDI_APPLE 1
#include <CoreFoundation/CoreFoundation.h>
#include <CoreMIDI/CoreMIDI.h>
#else
#define FM1_MIDI_APPLE 0
#endif

#define FM1_MIDI_RING_CAP 4096u
#define FM1_MIDI_RING_MASK (FM1_MIDI_RING_CAP - 1u)
#define FM1_MIDI_MAX_SOURCES 32u
#define FM1_MIDI_NAME_MAX 64u
#define FM1_MIDI_ACTIVITY_NONE UINT64_MAX

typedef struct {
#if FM1_MIDI_APPLE
    MIDIEndpointRef endpoint;
#else
    uintptr_t endpoint;
#endif
    char name[FM1_MIDI_NAME_MAX];
    uint8_t connected;
    // Per-source stream parser state (only the CoreMIDI callback touches it
    // for a connected source; reset before connecting).
    uint8_t status;
    uint8_t want;
    uint8_t have;
    uint8_t data[2];
    uint8_t in_sysex;
} Fm1MidiSource;

typedef struct {
    _Atomic uint32_t active;
    _Atomic int32_t last_error;
    _Atomic uint32_t rescan;
    _Atomic uint32_t source_gen;
    _Atomic uint32_t source_count;
    _Atomic uint64_t overflow;
    _Atomic uint64_t rx_bytes;
    _Atomic uint64_t rx_messages;
    _Atomic uint64_t last_activity_ms;
    _Atomic uint64_t last_rescan_ms;
    _Atomic uint32_t read_pos;
    _Atomic uint32_t write_pos;
    uint8_t ring[FM1_MIDI_RING_CAP];
    Fm1MidiSource sources[FM1_MIDI_MAX_SOURCES];
#if FM1_MIDI_APPLE
    MIDIClientRef client;
    MIDIPortRef port;
#endif
} Fm1MidiState;

static Fm1MidiState g_midi;

#if FM1_MIDI_APPLE

static uint64_t fm1_midi_now_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0u;
    }
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

static uint8_t fm1_midi_channel_data_len(uint8_t status) {
    uint8_t hi = status & 0xF0u;
    if (hi == 0xC0u || hi == 0xD0u) {
        return 1u;
    }
    return 2u;
}

// Producer side: append one complete MIDI message, or drop the newest message
// if the ring has no room. Runs on the CoreMIDI callback thread.
static void fm1_midi_emit(Fm1MidiSource *src, const uint8_t *msg, uint8_t len) {
    (void)src;
    if (len == 0u || len > 3u) {
        return;
    }
    atomic_store_explicit(&g_midi.last_activity_ms, fm1_midi_now_ms(), memory_order_relaxed);
    uint32_t read = atomic_load_explicit(&g_midi.read_pos, memory_order_acquire);
    uint32_t write = atomic_load_explicit(&g_midi.write_pos, memory_order_relaxed);
    uint32_t used = write - read;
    if (used + (uint32_t)len > FM1_MIDI_RING_CAP) {
        atomic_fetch_add_explicit(&g_midi.overflow, 1u, memory_order_relaxed);
        return;
    }
    for (uint8_t i = 0u; i < len; i += 1u) {
        g_midi.ring[(write + (uint32_t)i) & FM1_MIDI_RING_MASK] = msg[i];
    }
    atomic_store_explicit(&g_midi.write_pos, write + (uint32_t)len, memory_order_release);
    atomic_fetch_add_explicit(&g_midi.rx_bytes, (uint64_t)len, memory_order_relaxed);
    atomic_fetch_add_explicit(&g_midi.rx_messages, 1u, memory_order_relaxed);
}

// Parse one MIDI 1.0 stream byte. Real-time messages pass through anywhere;
// SysEx blocks are skipped until EOX (0xF7); running status is expanded into
// full messages (status byte + data bytes) for the emulated MIDI jack.
static void fm1_midi_handle_byte(Fm1MidiSource *src, uint8_t b) {
    if (b >= 0xF8u) {
        if (b == 0xF8u || b == 0xFAu || b == 0xFBu || b == 0xFCu) {
            uint8_t m[1] = { b };
            fm1_midi_emit(src, m, 1u);
        }
        return;
    }
    if (src->in_sysex != 0u) {
        if (b == 0xF7u) {
            src->in_sysex = 0u;
            src->status = 0u;
            src->want = 0u;
            src->have = 0u;
        }
        return;
    }
    if ((b & 0x80u) != 0u) {
        if (b == 0xF0u) {
            src->in_sysex = 1u;
            src->status = 0u;
            src->want = 0u;
            src->have = 0u;
            return;
        }
        if (b == 0xF6u) {
            uint8_t m[1] = { b };
            fm1_midi_emit(src, m, 1u);
            src->status = 0u;
            src->want = 0u;
            src->have = 0u;
            return;
        }
        if (b >= 0xF1u && b <= 0xF3u) {
            src->status = b;
            src->want = (b == 0xF2u) ? 2u : 1u;
            src->have = 0u;
            src->data[0] = 0u;
            src->data[1] = 0u;
            return;
        }
        if (b >= 0x80u && b <= 0xEFu) {
            src->status = b;
            src->want = fm1_midi_channel_data_len(b);
            src->have = 0u;
            src->data[0] = 0u;
            src->data[1] = 0u;
            return;
        }
        // 0xF4, 0xF5, 0xF7, 0xF9, 0xFD, 0xFE, 0xFF: ignore and clear state.
        src->status = 0u;
        src->want = 0u;
        src->have = 0u;
        return;
    }
    if (src->status == 0u || src->want == 0u) {
        return;
    }
    if (src->have >= src->want) {
        src->have = 0u;
    }
    src->data[src->have] = b;
    src->have += 1u;
    if (src->have < src->want) {
        return;
    }
    uint8_t m[3];
    m[0] = src->status;
    m[1] = src->data[0];
    m[2] = src->data[1];
    uint8_t len = (uint8_t)(1u + src->want);
    fm1_midi_emit(src, m, len);
    src->have = 0u;
    if (src->status >= 0xF0u) {
        // System common cancels running status.
        src->status = 0u;
        src->want = 0u;
    }
}

static void fm1_midi_read_proc(
    const MIDIPacketList *pktlist,
    void *read_proc_ref_con,
    void *src_conn_ref_con
) {
    (void)read_proc_ref_con;
    Fm1MidiSource *src = (Fm1MidiSource *)src_conn_ref_con;
    if (pktlist == NULL || src == NULL) {
        return;
    }
    const MIDIPacket *pkt = &pktlist->packet[0];
    for (UInt32 i = 0u; i < pktlist->numPackets; i += 1u) {
        for (UInt16 j = 0u; j < pkt->length; j += 1u) {
            fm1_midi_handle_byte(src, pkt->data[j]);
        }
        pkt = MIDIPacketNext(pkt);
    }
}

static void fm1_midi_notify_proc(const MIDINotification *message, void *ref_con) {
    (void)message;
    (void)ref_con;
    atomic_store_explicit(&g_midi.rescan, 1u, memory_order_release);
}

static void fm1_midi_display_name(MIDIEndpointRef ep, uint32_t index, char *out, size_t out_len) {
    if (out_len == 0u) {
        return;
    }
    out[0] = '\0';
    CFStringRef cf = NULL;
    OSStatus st = MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &cf);
    if (st != noErr || cf == NULL) {
        cf = NULL;
        st = MIDIObjectGetStringProperty(ep, kMIDIPropertyName, &cf);
    }
    if (st == noErr && cf != NULL) {
        char tmp[256];
        Boolean ok = CFStringGetCString(cf, tmp, (CFIndex)sizeof(tmp), kCFStringEncodingUTF8);
        CFRelease(cf);
        if (ok != 0) {
            size_t n = 0u;
            for (size_t i = 0u; tmp[i] != '\0' && n + 1u < out_len; i += 1u) {
                unsigned char c = (unsigned char)tmp[i];
                out[n] = (c >= 0x20u && c <= 0x7Eu) ? (char)c : '?';
                n += 1u;
            }
            out[n] = '\0';
            if (n > 0u) {
                return;
            }
        }
    }
    (void)snprintf(out, out_len, "Source %u", (unsigned)index);
}

// UI thread: reconcile connected sources with CoreMIDI's current source list.
static void fm1_midi_rescan_sources(void) {
    if (g_midi.port == 0) {
        return;
    }
    ItemCount raw_count = MIDIGetNumberOfSources();
    ItemCount limit = raw_count > (ItemCount)FM1_MIDI_MAX_SOURCES
        ? (ItemCount)FM1_MIDI_MAX_SOURCES
        : raw_count;
    uint32_t changed = 0u;

    // Disconnect sources that disappeared.
    for (uint32_t i = 0u; i < FM1_MIDI_MAX_SOURCES; i += 1u) {
        Fm1MidiSource *s = &g_midi.sources[i];
        if (s->connected == 0u) {
            continue;
        }
        int present = 0;
        for (ItemCount j = 0u; j < limit; j += 1u) {
            if (MIDIGetSource(j) == s->endpoint) {
                present = 1;
                break;
            }
        }
        if (present == 0) {
            (void)MIDIPortDisconnectSource(g_midi.port, s->endpoint);
            s->connected = 0u;
            s->endpoint = 0;
            s->name[0] = '\0';
            s->status = 0u;
            s->want = 0u;
            s->have = 0u;
            s->in_sysex = 0u;
            changed = 1u;
        }
    }

    // Connect newly appearing sources into free slots.
    for (ItemCount j = 0u; j < limit; j += 1u) {
        MIDIEndpointRef ep = MIDIGetSource(j);
        if (ep == 0) {
            continue;
        }
        int already = 0;
        int free_slot = -1;
        for (uint32_t i = 0u; i < FM1_MIDI_MAX_SOURCES; i += 1u) {
            Fm1MidiSource *s = &g_midi.sources[i];
            if (s->connected != 0u) {
                if (s->endpoint == ep) {
                    already = 1;
                    break;
                }
            } else if (free_slot < 0) {
                free_slot = (int)i;
            }
        }
        if (already != 0 || free_slot < 0) {
            continue;
        }
        Fm1MidiSource *s = &g_midi.sources[free_slot];
        s->endpoint = ep;
        fm1_midi_display_name(ep, (uint32_t)j, s->name, sizeof(s->name));
        s->status = 0u;
        s->want = 0u;
        s->have = 0u;
        s->data[0] = 0u;
        s->data[1] = 0u;
        s->in_sysex = 0u;
        OSStatus st = MIDIPortConnectSource(g_midi.port, ep, (void *)s);
        if (st == noErr) {
            s->connected = 1u;
            changed = 1u;
        } else {
            s->endpoint = 0;
            s->name[0] = '\0';
            atomic_store_explicit(&g_midi.last_error, (int32_t)st, memory_order_relaxed);
        }
    }

    uint32_t connected = 0u;
    for (uint32_t i = 0u; i < FM1_MIDI_MAX_SOURCES; i += 1u) {
        if (g_midi.sources[i].connected != 0u) {
            connected += 1u;
        }
    }
    atomic_store_explicit(&g_midi.source_count, connected, memory_order_relaxed);
    if (changed != 0u) {
        atomic_fetch_add_explicit(&g_midi.source_gen, 1u, memory_order_relaxed);
    }
}

#endif // FM1_MIDI_APPLE

int32_t fm1_midi_open(void) {
    if (atomic_load_explicit(&g_midi.active, memory_order_acquire) != 0u) {
        return 0;
    }
#if !FM1_MIDI_APPLE
    atomic_store_explicit(&g_midi.last_error, -3, memory_order_relaxed);
    return -3;
#else
    memset(g_midi.ring, 0, sizeof(g_midi.ring));
    memset(g_midi.sources, 0, sizeof(g_midi.sources));
    atomic_store_explicit(&g_midi.read_pos, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.write_pos, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.overflow, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.rx_bytes, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.rx_messages, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.last_activity_ms, FM1_MIDI_ACTIVITY_NONE, memory_order_relaxed);
    atomic_store_explicit(&g_midi.last_rescan_ms, fm1_midi_now_ms(), memory_order_relaxed);
    atomic_store_explicit(&g_midi.source_count, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.source_gen, 1u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.rescan, 0u, memory_order_relaxed);
    g_midi.client = 0;
    g_midi.port = 0;
    atomic_store_explicit(&g_midi.last_error, 0, memory_order_relaxed);

    OSStatus st = MIDIClientCreate(CFSTR("FM-1 Window MIDI"), fm1_midi_notify_proc, NULL, &g_midi.client);
    if (st != noErr) {
        g_midi.client = 0;
        atomic_store_explicit(&g_midi.last_error, (int32_t)st, memory_order_relaxed);
        return -3;
    }
    st = MIDIInputPortCreate(
        g_midi.client,
        CFSTR("FM-1 Window MIDI Input"),
        fm1_midi_read_proc,
        NULL,
        &g_midi.port
    );
    if (st != noErr) {
        g_midi.port = 0;
        MIDIClientDispose(g_midi.client);
        g_midi.client = 0;
        atomic_store_explicit(&g_midi.last_error, (int32_t)st, memory_order_relaxed);
        return -3;
    }
    fm1_midi_rescan_sources();
    atomic_store_explicit(&g_midi.active, 1u, memory_order_release);
    return 0;
#endif
}

void fm1_midi_close(void) {
#if FM1_MIDI_APPLE
    if (g_midi.port != 0) {
        for (uint32_t i = 0u; i < FM1_MIDI_MAX_SOURCES; i += 1u) {
            Fm1MidiSource *s = &g_midi.sources[i];
            if (s->connected != 0u) {
                (void)MIDIPortDisconnectSource(g_midi.port, s->endpoint);
                s->connected = 0u;
                s->endpoint = 0;
                s->name[0] = '\0';
            }
        }
        MIDIPortDispose(g_midi.port);
        g_midi.port = 0;
    }
    if (g_midi.client != 0) {
        MIDIClientDispose(g_midi.client);
        g_midi.client = 0;
    }
#endif
    atomic_store_explicit(&g_midi.active, 0u, memory_order_release);
    atomic_store_explicit(&g_midi.source_count, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.source_gen, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.rescan, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.read_pos, 0u, memory_order_relaxed);
    atomic_store_explicit(&g_midi.write_pos, 0u, memory_order_relaxed);
}

uint32_t fm1_midi_active(void) {
    return atomic_load_explicit(&g_midi.active, memory_order_acquire);
}

uint32_t fm1_midi_refresh(void) {
#if FM1_MIDI_APPLE
    if (atomic_load_explicit(&g_midi.active, memory_order_acquire) == 0u) {
        return 0u;
    }
    int rescan = atomic_exchange_explicit(&g_midi.rescan, 0u, memory_order_acq_rel) != 0u;
    uint64_t now = fm1_midi_now_ms();
    uint64_t last = atomic_load_explicit(&g_midi.last_rescan_ms, memory_order_relaxed);
    if (rescan == 0 && now >= last && (now - last) >= 500u) {
        rescan = 1;
    }
    if (rescan != 0) {
        atomic_store_explicit(&g_midi.last_rescan_ms, now, memory_order_relaxed);
        fm1_midi_rescan_sources();
    }
    return atomic_load_explicit(&g_midi.source_count, memory_order_relaxed);
#else
    return 0u;
#endif
}

uint32_t fm1_midi_sources(void) {
    return atomic_load_explicit(&g_midi.source_count, memory_order_relaxed);
}

uint32_t fm1_midi_source_gen(void) {
    return atomic_load_explicit(&g_midi.source_gen, memory_order_relaxed);
}

uint32_t fm1_midi_source_name(uint32_t index, char *out, size_t out_len) {
    if (out == NULL || out_len == 0u) {
        return 0u;
    }
    out[0] = '\0';
    if (index >= atomic_load_explicit(&g_midi.source_count, memory_order_relaxed)) {
        return 0u;
    }
    const char *name = g_midi.sources[index].name;
    size_t n = strlen(name);
    if (n >= out_len) {
        n = out_len - 1u;
    }
    memcpy(out, name, n);
    out[n] = '\0';
    return (uint32_t)n;
}

uint64_t fm1_midi_read(uint8_t *out, size_t max_len) {
    if (out == NULL || max_len == 0u) {
        return 0u;
    }
    if (atomic_load_explicit(&g_midi.active, memory_order_acquire) == 0u) {
        return 0u;
    }
    uint32_t read = atomic_load_explicit(&g_midi.read_pos, memory_order_relaxed);
    uint32_t write = atomic_load_explicit(&g_midi.write_pos, memory_order_acquire);
    uint64_t n = 0u;
    while (n < (uint64_t)max_len && read != write) {
        out[n] = g_midi.ring[read & FM1_MIDI_RING_MASK];
        read += 1u;
        n += 1u;
    }
    if (n > 0u) {
        atomic_store_explicit(&g_midi.read_pos, read, memory_order_release);
    }
    return n;
}

uint64_t fm1_midi_rx_bytes(void) {
    return atomic_load_explicit(&g_midi.rx_bytes, memory_order_relaxed);
}

uint64_t fm1_midi_rx_messages(void) {
    return atomic_load_explicit(&g_midi.rx_messages, memory_order_relaxed);
}

uint64_t fm1_midi_overflow(void) {
    return atomic_load_explicit(&g_midi.overflow, memory_order_relaxed);
}

uint64_t fm1_midi_last_activity_ms(void) {
#if FM1_MIDI_APPLE
    if (atomic_load_explicit(&g_midi.active, memory_order_acquire) == 0u) {
        return FM1_MIDI_ACTIVITY_NONE;
    }
    uint64_t last = atomic_load_explicit(&g_midi.last_activity_ms, memory_order_relaxed);
    if (last == FM1_MIDI_ACTIVITY_NONE) {
        return FM1_MIDI_ACTIVITY_NONE;
    }
    uint64_t now = fm1_midi_now_ms();
    if (now < last) {
        return 0u;
    }
    return now - last;
#else
    return FM1_MIDI_ACTIVITY_NONE;
#endif
}

int32_t fm1_midi_last_error(void) {
    return atomic_load_explicit(&g_midi.last_error, memory_order_relaxed);
}

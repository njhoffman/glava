#include <stdio.h>
#include <stdbool.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include <errno.h>
#include <time.h>
#include <pthread.h>
#include <pulse/error.h>
#include <pulse/pulseaudio.h>

#include "fifo.h"
#include "glava.h"
#include "status.h"

static bool source_named = false; /* setsource named the source: pin it; auto follows the default sink */

/* Nothing to ask the server here: the capture thread finds the default sink's monitor once a server is there,
   which it waits for (a query here exited glava when it started before the server, as from a session's
   autostart before pipewire-pulse) */
static void init(struct audio_data* audio) {
    source_named = audio->source != NULL;
}

/* Sample format for native 'float' type */
#ifndef __STDC_IEC_559__
#error "IEC 60559 standard unsupported on target system"
#endif

#ifdef __ORDER_LITTLE_ENDIAN__
#define FSAMPLE_FORMAT PA_SAMPLE_FLOAT32LE
#elif __ORDER_BIG_ENDIAN__
#define FSAMPLE_FORMAT PA_SAMPLE_FLOAT32BE
#else
#error "Unsupported float format (requires 32 bit IEEE (little or big endian) floating point support)"
#endif

/* Capture with the asynchronous API (a threaded mainloop), not pa_simple: it can pin a named source
   (PA_STREAM_DONT_MOVE) and outlive the source or the server going away. Without a stream, silence
   is pushed at the usual update rate, so the visuals settle and glava idles; the stream is made again
   once the source (or the server) is back, the way the FIFO backend waits for its FIFO. */


struct capture {
    struct audio_data* audio;
    pa_threaded_mainloop* loop;
    pa_context* ctx;
    pa_stream* stream;
    float* chunk;     /* one update of interleaved stereo floats, filled across reads */
    size_t chunk_len; /* floats in chunk */
    size_t chunk_at;
    bool streaming;   /* the stream is recording */
    struct timespec heard; /* when it last delivered audio: a suspended sink's delivers none */
    char target[256]; /* the source the stream records: the named one, or the default sink's monitor ("" for the
                         server's default source, when it has no sinks) */
    bool server_changed; /* the server's defaults changed (auto: see that the stream is on the default sink) */
};

/* Shift the buffers left by one update and append `src` (interleaved stereo), or silence */
static void push_update(struct capture* c, const float* src) {
    struct audio_data* audio = c->audio;
    float* bl = (float*) audio->audio_out_l;
    float* br = (float*) audio->audio_out_r;
    size_t fsz = audio->audio_buf_sz, frames = c->chunk_len / 2;

    pthread_mutex_lock(&audio->mutex);
    memmove(bl, &bl[frames], (fsz - frames) * sizeof(float));
    memmove(br, &br[frames], (fsz - frames) * sizeof(float));
    for (size_t n = 0; n < frames; ++n) {
        size_t idx = fsz - frames + n;
        float l = src ? src[n * 2] : 0, r = src ? src[n * 2 + 1] : 0;
        if (audio->channels == 1)
            l = r = (l + r) / 2;
        bl[idx] = l;
        br[idx] = r;
    }
    audio->modified = true;
    pthread_mutex_unlock(&audio->mutex);
}

static void stream_read_cb(pa_stream* s, size_t nbytes, void* userdata) {
    struct capture* c = userdata;
    (void) nbytes;
    const void* data;
    size_t len;
    while (pa_stream_readable_size(s) > 0) {
        if (pa_stream_peek(s, &data, &len) < 0 || len == 0)
            return;
        size_t floats = len / sizeof(float);
        const float* f = data;
        for (size_t t = 0; t < floats; ++t) {
            c->chunk[c->chunk_at++] = data ? f[t] : 0; /* data is NULL for a hole: silence */
            if (c->chunk_at == c->chunk_len) {
                push_update(c, c->chunk);
                c->chunk_at = 0;
            }
        }
        pa_stream_drop(s);
        clock_gettime(CLOCK_MONOTONIC, &c->heard);
    }
}

/* The server's name, its default sink's monitor and the source's rate */
struct source_query {
    pa_threaded_mainloop* loop;
    bool     pipewire;     /* PipeWire's pulse server, which resamples streams without moving the device */
    char     monitor[256]; /* the default sink's monitor source, "" when the server has no sinks */
    uint32_t rate;         /* the source's rate, 0 when unknown */
};

static void query_server_cb(pa_context* ctx, const pa_server_info* i, void* userdata) {
    (void) ctx;
    struct source_query* q = userdata;
    q->pipewire = i && i->server_name && strstr(i->server_name, "PipeWire");
    q->monitor[0] = '\0';
    if (i && i->default_sink_name && *i->default_sink_name)
        snprintf(q->monitor, sizeof(q->monitor), "%s.monitor", i->default_sink_name);
    pa_threaded_mainloop_signal(q->loop, 0);
}

static void query_source_cb(pa_context* ctx, const pa_source_info* i, int eol, void* userdata) {
    (void) ctx;
    struct source_query* q = userdata;
    if (i && eol == 0)
        q->rate = i->sample_spec.rate;
    if (eol)
        pa_threaded_mainloop_signal(q->loop, 0);
}

/* Run op to its end, the mainloop lock held (its callbacks signal) */
static void query_wait(pa_threaded_mainloop* loop, pa_operation* op) {
    if (!op) return;
    while (pa_operation_get_state(op) == PA_OPERATION_RUNNING)
        pa_threaded_mainloop_wait(loop);
    pa_operation_unref(op);
}

/* The rate to capture `source` at, for `want`: PulseAudio moves an idle device to a rate a stream asks for when
   it is in the other family (22050 moves a 48000 Hz sink to 44100, and it stays there; upstream #158), so on
   PulseAudio a `want` of either family (a multiple of 4000 or of 11025; others, such as 22000, move nothing) that
   the device's rate is not a multiple of becomes the closest rate that divides it. PipeWire resamples instead:
   there, `want` stays. */
static unsigned int capture_rate(pa_context* ctx, pa_threaded_mainloop* loop, const char* source, unsigned int want) {
    struct source_query q = { .loop = loop };
    query_wait(loop, pa_context_get_server_info(ctx, query_server_cb, &q));
    if (q.pipewire || (want % 4000 != 0 && want % 11025 != 0))
        return want;
    query_wait(loop, pa_context_get_source_info_by_name(ctx, source ? source : "@DEFAULT_SOURCE@",
                                                         query_source_cb, &q));
    if (!q.rate || q.rate % want == 0)
        return want;
    unsigned int best = q.rate;
    for (unsigned int n = 2; q.rate / n >= 1000; ++n) {
        unsigned int r = q.rate / n;
        if (q.rate % n == 0 && abs((int) r - (int) want) < abs((int) best - (int) want))
            best = r;
    }
    return best;
}

static void state_cb_signal(void* userdata) {
    pa_threaded_mainloop_signal(((struct capture*) userdata)->loop, 0);
}
static void ctx_state_cb(pa_context* ctx, void* userdata)  { (void) ctx; state_cb_signal(userdata); }
static void ctx_event_cb(pa_context* ctx, pa_subscription_event_type_t t, uint32_t idx, void* userdata) {
    (void) ctx; (void) t; (void) idx;
    ((struct capture*) userdata)->server_changed = true; /* the mainloop thread, its lock held */
}

/* The default sink's monitor ("" without sinks), asked of the server; the mainloop lock held */
static void default_monitor(struct capture* c, char* out, size_t sz) {
    struct source_query q = { .loop = c->loop };
    query_wait(c->loop, pa_context_get_server_info(c->ctx, query_server_cb, &q));
    snprintf(out, sz, "%s", q.monitor);
}
static void stream_state_cb(pa_stream* s, void* userdata)  { (void) s;   state_cb_signal(userdata); }

static void drop_stream(struct capture* c) {
    if (c->stream) {
        pa_stream_set_read_callback(c->stream, NULL, NULL);
        pa_stream_set_state_callback(c->stream, NULL, NULL);
        pa_stream_disconnect(c->stream);
        pa_stream_unref(c->stream);
        c->stream = NULL;
    }
    c->streaming = false;
    c->chunk_at  = 0;
}

static void drop_context(struct capture* c) {
    drop_stream(c);
    if (c->ctx) {
        pa_context_set_state_callback(c->ctx, NULL, NULL);
        pa_context_disconnect(c->ctx);
        pa_context_unref(c->ctx);
        c->ctx = NULL;
    }
}

static void* entry(void* data) {
    struct audio_data* audio = (struct audio_data*) data;
    size_t ssz = audio->sample_sz;

    const pa_sample_spec ss = {
        .format   = FSAMPLE_FORMAT,
        .rate     = audio->rate,
        .channels = 2
    };
    /* The server sizes its period (PipeWire: the graph's quantum, for every stream) by the smallest
       fragment a client asks for. By default that is one read size, a few milliseconds; setlatency
       asks for a longer fragment: ms of interleaved stereo float frames. */
    uint32_t frag = (uint32_t) ssz; /* bytes, as with pa_simple: half an update; PipeWire derives its quantum from it */
    if (audio->latency_ms > 0)
        frag = (uint32_t) ((uint64_t) audio->latency_ms * audio->rate / 1000) * 2 * sizeof(float);
    const pa_buffer_attr pb = {
        .maxlength = (uint32_t) -1,
        .tlength   = (uint32_t) -1,
        .prebuf    = (uint32_t) -1,
        .minreq    = (uint32_t) -1,
        .fragsize  = frag
    };

    struct capture c = {
        .audio     = audio,
        .chunk_len = ssz / 2, /* the update size pa_simple_read used: ssz / 2 floats */
    };
    c.chunk = calloc(c.chunk_len, sizeof(float));
    c.loop  = pa_threaded_mainloop_new();
    if (!c.chunk || !c.loop || pa_threaded_mainloop_start(c.loop) < 0) {
        fprintf(stderr, "Could not start the PulseAudio mainloop\n");
        /* the capture thread: the main thread ends glava when it sees this */
        free(c.chunk);
        if (c.loop) pa_threaded_mainloop_free(c.loop);
        audio->failed = 1; /* _Atomic: a sequentially consistent store */
        return NULL;
    }

    /* the time one update of silence stands for, while there is no stream */
    long silence_ns = (long) ((double) (c.chunk_len / 2) / audio->rate * 1e9);
    /* While the stream records, the mainloop's own thread takes the audio, and this one only looks whether the source
       is still there; so it does while glava is idle, which silence changes nothing of. */
    const struct timespec rest = { .tv_sec = 0, .tv_nsec = 50 * 1000000 };
    struct timespec tick = rest;
    if (silence_ns < tick.tv_nsec) tick.tv_nsec = silence_ns;
    double silent_for = 0;
    /* a stream that delivers nothing for this long (seconds) has a suspended sink, not a late fragment: silence, too */
    double grace = 0.5 + 2.0 * audio->latency_ms / 1000.0;

    bool reported = false; /* "waiting for" was printed */
    const char* why = NULL;

    while (!audio->terminate) {
        pa_threaded_mainloop_lock(c.loop);

        if (c.ctx) {
            pa_context_state_t cs = pa_context_get_state(c.ctx);
            if (cs == PA_CONTEXT_FAILED || cs == PA_CONTEXT_TERMINATED) {
                why = pa_strerror(pa_context_errno(c.ctx));
                drop_context(&c);
            }
        }
        if (!c.ctx) {
            c.ctx = pa_context_new(pa_threaded_mainloop_get_api(c.loop), "glava");
            pa_context_set_state_callback(c.ctx, ctx_state_cb, &c);
            /* NOFAIL: wait for a server that is not there (yet), instead of failing */
            if (pa_context_connect(c.ctx, NULL, PA_CONTEXT_NOFAIL, NULL) < 0) {
                why = pa_strerror(pa_context_errno(c.ctx));
                drop_context(&c);
            }
        }
        if (c.ctx && c.stream) {
            pa_stream_state_t st = pa_stream_get_state(c.stream);
            if (st == PA_STREAM_READY && !c.streaming) {
                c.streaming = true;
                clock_gettime(CLOCK_MONOTONIC, &c.heard);
                /* the device it got (with auto, a stream the server moved may be on another than asked for) */
                const char* dev = pa_stream_get_device_name(c.stream);
                if (dev) snprintf(c.target, sizeof(c.target), "%s", dev);
                if (reported)
                    fprintf(stderr, "PulseAudio source \"%s\" opened\n", c.target[0] ? c.target : "default");
                reported = false;
                status_event("audio", "sss", "state", "opened", "backend", "pulseaudio", "source",
                             c.target[0] ? c.target : NULL);
            } else if (st == PA_STREAM_FAILED || st == PA_STREAM_TERMINATED) {
                why = st == PA_STREAM_FAILED ? pa_strerror(pa_context_errno(c.ctx))
                                             : "the source went away";
                drop_stream(&c);
            }
        }
        /* auto: the default sink changed, and the server did not move the stream to its monitor (PulseAudio
           moves it; a server that does not leaves it on the old one): record the new one */
        if (c.ctx && c.stream && c.streaming && !source_named && c.server_changed) {
            c.server_changed = false;
            char now[sizeof(c.target)];
            default_monitor(&c, now, sizeof(now));
            const char* dev = pa_stream_get_device_name(c.stream);
            if (now[0] && dev && strcmp(now, dev) != 0) {
                fprintf(stderr, "PulseAudio: the default sink changed, recording \"%s\"\n", now);
                drop_stream(&c);
            }
        }
        if (c.ctx && !c.stream && pa_context_get_state(c.ctx) == PA_CONTEXT_READY) {
            if (!source_named) {
                default_monitor(&c, c.target, sizeof(c.target));
                c.server_changed = false;
                pa_context_set_subscribe_callback(c.ctx, ctx_event_cb, &c);
                pa_operation* op = pa_context_subscribe(c.ctx, PA_SUBSCRIPTION_MASK_SERVER, NULL, NULL);
                if (op) pa_operation_unref(op);
            } else snprintf(c.target, sizeof(c.target), "%s", audio->source);
            const char* source = c.target[0] ? c.target : NULL;
            pa_sample_spec rss = ss;
            rss.rate = capture_rate(c.ctx, c.loop, source, ss.rate);
            if (rss.rate != audio->rate_used && rss.rate != ss.rate)
                fprintf(stderr, "PulseAudio: capturing at %u Hz rather than %u Hz, which would move the device to "
                        "another rate (setsamplerate %u avoids this)\n", rss.rate, ss.rate, rss.rate);
            audio->rate_used = rss.rate == ss.rate ? 0 : rss.rate;
            c.stream = pa_stream_new(c.ctx, "audio for glava", &rss, NULL);
            if (c.stream) {
                pa_stream_set_state_callback(c.stream, stream_state_cb, &c);
                pa_stream_set_read_callback(c.stream, stream_read_cb, &c);
                /* the server lowers the source's latency to the fragment asked for (as pa_simple does); without it,
                   PulseAudio keeps the device's own, up to 2 s, and sends that much audio at once */
                pa_stream_flags_t flags = PA_STREAM_ADJUST_LATENCY;
                if (source_named)
                    flags |= PA_STREAM_DONT_MOVE; /* keep the named source when the default sink changes */
                if (pa_stream_connect_record(c.stream, source, &pb, flags) < 0) {
                    why = pa_strerror(pa_context_errno(c.ctx));
                    drop_stream(&c);
                }
            }
        }
        bool streaming = c.streaming, stalled = false;
        if (streaming) {
            struct timespec now;
            clock_gettime(CLOCK_MONOTONIC, &now);
            stalled = (double) (now.tv_sec - c.heard.tv_sec) + (double) (now.tv_nsec - c.heard.tv_nsec) / 1e9 > grace;
            if (stalled) c.chunk_at = 0; /* half an update from before: not to be joined with what comes after */
        }

        pa_threaded_mainloop_unlock(c.loop);

        bool silence = !streaming || stalled;
        bool resting = !silence || audio->idle;
        if (silence) {
            if (!streaming && !reported && why) {
                const char* name = source_named ? audio->source : c.target[0] ? c.target : NULL;
                fprintf(stderr, "waiting for PulseAudio source \"%s\": %s\n", name ? name : "default", why);
                status_event("audio", "ssss", "state", "waiting", "backend", "pulseaudio", "source", name,
                             "reason", why);
                reported = true;
            }
            if (!resting) silent_for += (double) tick.tv_nsec / 1e9;
            if (silent_for * 1e9 >= (double) silence_ns) {
                push_update(&c, NULL);
                silent_for = 0;
            }
        } else silent_for = 0;
        nanosleep(resting ? &rest : &tick, NULL);
    }

    pa_threaded_mainloop_lock(c.loop);
    drop_context(&c);
    pa_threaded_mainloop_unlock(c.loop);
    pa_threaded_mainloop_stop(c.loop);
    pa_threaded_mainloop_free(c.loop);
    free(c.chunk);
    return NULL;
}

AUDIO_ATTACH(pulseaudio);

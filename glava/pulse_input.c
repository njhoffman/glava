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

static pa_mainloop* m_pulseaudio_mainloop;
static bool source_named = false; /* setsource named the source: pin it; auto follows the default sink */

static void cb(__attribute__((unused)) pa_context* pulseaudio_context,
               const pa_server_info* i,
               void* userdata) {

	/* Obtain default sink name */
    struct audio_data* audio = (struct audio_data*) userdata;
    /* The default sink's monitor source: the sink name with a `.monitor` suffix. A server without
       sinks has no default: then the stream records the default source. */
    if (i && i->default_sink_name) {
        size_t sz = strlen(i->default_sink_name) + sizeof(".monitor");
        audio->source = malloc(sz);
        snprintf(audio->source, sz, "%s.monitor", i->default_sink_name);
    }

    /* init() frees the context and the mainloop once pa_mainloop_run has returned: freeing them
       here, inside the loop's own callback, was a use-after-free */
    pa_mainloop_quit(m_pulseaudio_mainloop, 0);
}


static void pulseaudio_context_state_callback(pa_context* pulseaudio_context, void* userdata) {

	/* Ensure loop is ready	*/
	switch (pa_context_get_state(pulseaudio_context)) {
        case PA_CONTEXT_UNCONNECTED:  break;
        case PA_CONTEXT_CONNECTING:   break;
        case PA_CONTEXT_AUTHORIZING:  break;
        case PA_CONTEXT_SETTING_NAME: break;
        case PA_CONTEXT_READY: /* extract default sink name */
            pa_operation_unref(pa_context_get_server_info(pulseaudio_context, cb, userdata));
            break;
        case PA_CONTEXT_FAILED:
            printf("failed to connect to pulseaudio server\n");
            glava_abort(); /* init's mainloop runs on glava_entry's thread: an embedder (OBS) catches it */
            break;
        case PA_CONTEXT_TERMINATED:
            pa_mainloop_quit(m_pulseaudio_mainloop, 0);
            break;	  
    }
}


static void init(struct audio_data* audio) {

    source_named = audio->source != NULL;
    if (audio->source) return;
    
	pa_mainloop_api* mainloop_api;
	pa_context* pulseaudio_context;
	int ret;

	/* Create a mainloop API and connection to the default server */
	m_pulseaudio_mainloop = pa_mainloop_new();

	mainloop_api = pa_mainloop_get_api(m_pulseaudio_mainloop);
	pulseaudio_context = pa_context_new(mainloop_api, "glava device list");


	/* Connect to the PA server */
	pa_context_connect(pulseaudio_context, NULL, PA_CONTEXT_NOFLAGS,
                       NULL);

	/* Define a callback so the server will tell us its state */
	pa_context_set_state_callback(pulseaudio_context,
                                  pulseaudio_context_state_callback,
                                  (void*)audio);

	/* Start mainloop to get default sink */

	/* Start with one non blocking iteration in case pulseaudio is not able to run */
	if (!(ret = pa_mainloop_iterate(m_pulseaudio_mainloop, 0, &ret))){
        printf("Could not open pulseaudio mainloop to "
               "find default device name: %d\n"
               "check if pulseaudio is running\n",
               ret);

        glava_abort();
    }
    
	pa_mainloop_run(m_pulseaudio_mainloop, &ret);
    pa_context_set_state_callback(pulseaudio_context, NULL, NULL);
    pa_context_disconnect(pulseaudio_context);
    pa_context_unref(pulseaudio_context);
    pa_mainloop_free(m_pulseaudio_mainloop);
    m_pulseaudio_mainloop = NULL;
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
    }
}

/* The server's name and the source's rate, for capture_rate */
struct source_query {
    pa_threaded_mainloop* loop;
    bool     pipewire; /* PipeWire's pulse server, which resamples streams without moving the device */
    uint32_t rate;     /* the source's rate, 0 when unknown */
};

static void query_server_cb(pa_context* ctx, const pa_server_info* i, void* userdata) {
    (void) ctx;
    struct source_query* q = userdata;
    q->pipewire = i && i->server_name && strstr(i->server_name, "PipeWire");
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
    struct timespec tick = { .tv_sec = 0, .tv_nsec = 50 * 1000000 };
    if (silence_ns < tick.tv_nsec) tick.tv_nsec = silence_ns;
    double silent_for = 0;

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
                if (reported)
                    fprintf(stderr, "PulseAudio source \"%s\" opened\n", audio->source);
                reported = false;
                status_event("audio", "sss", "state", "opened", "backend", "pulseaudio", "source", audio->source);
            } else if (st == PA_STREAM_FAILED || st == PA_STREAM_TERMINATED) {
                why = st == PA_STREAM_FAILED ? pa_strerror(pa_context_errno(c.ctx))
                                             : "the source went away";
                drop_stream(&c);
            }
        }
        if (c.ctx && !c.stream && pa_context_get_state(c.ctx) == PA_CONTEXT_READY) {
            pa_sample_spec rss = ss;
            rss.rate = capture_rate(c.ctx, c.loop, audio->source, ss.rate);
            if (rss.rate != audio->rate_used && rss.rate != ss.rate)
                fprintf(stderr, "PulseAudio: capturing at %u Hz rather than %u Hz, which would move the device to "
                        "another rate (setsamplerate %u avoids this)\n", rss.rate, ss.rate, rss.rate);
            audio->rate_used = rss.rate == ss.rate ? 0 : rss.rate;
            c.stream = pa_stream_new(c.ctx, "audio for glava", &rss, NULL);
            if (c.stream) {
                pa_stream_set_state_callback(c.stream, stream_state_cb, &c);
                pa_stream_set_read_callback(c.stream, stream_read_cb, &c);
                pa_stream_flags_t flags = PA_STREAM_NOFLAGS;
                if (source_named)
                    flags |= PA_STREAM_DONT_MOVE; /* keep the named source when the default sink changes */
                if (pa_stream_connect_record(c.stream, audio->source, &pb, flags) < 0) {
                    why = pa_strerror(pa_context_errno(c.ctx));
                    drop_stream(&c);
                }
            }
        }
        bool streaming = c.streaming;

        pa_threaded_mainloop_unlock(c.loop);

        if (!streaming) {
            if (!reported && why) {
                fprintf(stderr, "waiting for PulseAudio source \"%s\": %s\n",
                        audio->source ? audio->source : "default", why);
                status_event("audio", "ssss", "state", "waiting", "backend", "pulseaudio", "source", audio->source,
                             "reason", why);
                reported = true;
            }
            silent_for += (double) tick.tv_nsec / 1e9;
            if (silent_for * 1e9 >= (double) silence_ns) {
                push_update(&c, NULL);
                silent_for = 0;
            }
        } else silent_for = 0;
        nanosleep(&tick, NULL);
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

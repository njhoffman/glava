#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#include "status.h"

static int status_fd = -1;
static int exit_status = 0;
static const char* request_file = NULL;
static int request_line = 0;
static pthread_mutex_t status_lock = PTHREAD_MUTEX_INITIALIZER;

/* One event line. A value too long for it is cut at a whole character escape and closed, and the keys after it
   are left out, so the line stays valid JSON. */
struct line {
    char buf[8192];
    size_t at;
    bool full;
};
#define LINE_LIMIT (sizeof(((struct line*) 0)->buf) - 2) /* room for the closing "}\n" */

static void put(struct line* l, const char* s, size_t n) {
    if (l->full || l->at + n > LINE_LIMIT) {
        l->full = true;
        return;
    }
    memcpy(l->buf + l->at, s, n);
    l->at += n;
}

static void put_str(struct line* l, const char* s) {
    if (!s) {
        put(l, "null", 4);
        return;
    }
    put(l, "\"", 1);
    if (l->full) return;
    for (; *s; ++s) {
        unsigned char c = (unsigned char) *s;
        char esc[8];
        size_t n = 1;
        switch (c) {
            case '"':  memcpy(esc, "\\\"", n = 2); break;
            case '\\': memcpy(esc, "\\\\", n = 2); break;
            case '\n': memcpy(esc, "\\n", n = 2);  break;
            case '\t': memcpy(esc, "\\t", n = 2);  break;
            case '\r': memcpy(esc, "\\r", n = 2);  break;
            default:
                if (c < 0x20) n = (size_t) snprintf(esc, sizeof(esc), "\\u%04x", c);
                else esc[0] = (char) c; /* UTF-8 passes through */
        }
        if (l->at + n + 1 > LINE_LIMIT) { /* keep room for the closing quote */
            /* not in the middle of a UTF-8 character: strict JSON readers refuse the line. Back over its
               continuation bytes to its lead byte, and drop the character when it is not all there */
            size_t lead = l->at;
            while (lead > 0 && lead + 3 > l->at && ((unsigned char) l->buf[lead - 1] & 0xC0) == 0x80) --lead;
            if (lead > 0 && (unsigned char) l->buf[lead - 1] >= 0xC0) {
                unsigned char b = (unsigned char) l->buf[lead - 1];
                size_t need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : 2;
                if (l->at - (lead - 1) < need) l->at = lead - 1;
            }
            l->buf[l->at++] = '"';
            l->full = true;
            return;
        }
        memcpy(l->buf + l->at, esc, n);
        l->at += n;
    }
    put(l, "\"", 1);
}

/* `,"key":`, when there is room for it and a short value; false (and nothing more is added) when not */
static bool put_key(struct line* l, const char* key) {
    if (l->full || l->at + strlen(key) + 4 + 16 > LINE_LIMIT) {
        l->full = true;
        return false;
    }
    put(l, ",", 1);
    put_str(l, key);
    put(l, ":", 1);
    return true;
}

static void begin(struct line* l, const char* event) {
    l->at = 0;
    l->full = false;
    put(l, "{\"event\":", 9);
    put_str(l, event);
}

/* What a reader that stopped reading has left: the end of a line it has the start of, and how many events were
   dropped since. Under status_lock, as the descriptor */
static char pending[sizeof(((struct line*) 0)->buf)];
static size_t pending_at = 0, pending_sz = 0;
static int dropped = 0;
static bool stalled = false;

#define STALL_MS 100

/* Write what the reader takes of buf, waiting up to STALL_MS for it to read, once: a stalled reader is not waited for
   again until it has read. Rendering and the exit go on without it. The descriptor stays blocking (it may be shared
   with other programs), so nothing is written before poll says there is room: PIPE_BUF bytes, for a pipe */
static size_t write_ready(const char* buf, size_t sz) {
    size_t at = 0;
    while (at < sz && status_fd >= 0) {
        struct pollfd p = { .fd = status_fd, .events = POLLOUT };
        int r = poll(&p, 1, stalled ? 0 : STALL_MS);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) {
            stalled = true;
            break;
        }
        size_t part = sz - at < PIPE_BUF ? sz - at : PIPE_BUF;
        ssize_t n = send(status_fd, buf + at, part, MSG_DONTWAIT | MSG_NOSIGNAL);
        if (n < 0 && errno == ENOTSOCK)
            n = write(status_fd, buf + at, part);
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errno == EAGAIN) stalled = true;
            if (errno == EPIPE || errno == ECONNRESET) status_fd = -1; /* the reader is gone: no more events */
            break;
        }
        stalled = false;
        at += (size_t) n;
    }
    return at;
}

/* The line, whole or (its reader stalled) not at all: a line cut short is finished before the next one */
static bool write_line(const char* buf, size_t sz) {
    pending_at += write_ready(pending + pending_at, pending_sz - pending_at);
    if (pending_at < pending_sz) return false;
    pending_at = pending_sz = 0;
    size_t n = write_ready(buf, sz);
    if (n == 0) return false;
    if (n < sz) memcpy(pending, buf + n, pending_sz = sz - n);
    return true;
}

static void send_line(struct line* l) {
    l->buf[l->at++] = '}';
    l->buf[l->at++] = '\n';
    pthread_mutex_lock(&status_lock);
    if (status_fd >= 0) {
        if (dropped) {
            char note[64];
            int n = snprintf(note, sizeof(note), "{\"event\":\"dropped\",\"count\":%d}\n", dropped);
            if (write_line(note, (size_t) n)) dropped = 0;
        }
        if (dropped || !write_line(l->buf, l->at)) ++dropped;
    }
    pthread_mutex_unlock(&status_lock);
}

static void on_exit_event(void) {
    if (status_fd < 0) return;
    struct line l;
    begin(&l, "exit");
    put_key(&l, "status"); /* always room, on a line that only begins */
    char n[16];
    put(&l, n, snprintf(n, sizeof(n), "%d", exit_status));
    send_line(&l);
}

bool status_open(int fd) {
    int mode = fd < 0 ? -1 : fcntl(fd, F_GETFL);
    if (mode < 0 || (mode & O_ACCMODE) == O_RDONLY)
        return false;
    /* a write to a closed pipe must not kill GLava (SIGPIPE): it gets EPIPE and stops the events */
    signal(SIGPIPE, SIG_IGN);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (status_fd < 0)
        atexit(on_exit_event);
    status_fd = fd;
    return true;
}

void status_leave_fd(int fd) {
    pthread_mutex_lock(&status_lock);
    if (status_fd == fd && fd >= 0) {
        int own = fcntl(fd, F_DUPFD_CLOEXEC, 3);
        if (own >= 0) status_fd = own;
    }
    pthread_mutex_unlock(&status_lock);
}

bool status_enabled(void) { return status_fd >= 0; }

static void vevent(const char* event, const char* fmt, va_list ap) {
    struct line l;
    begin(&l, event);
    for (const char* f = fmt; *f; ++f) {
        if (!put_key(&l, va_arg(ap, const char*)))
            break;
        if (*f == 'i') {
            char n[16];
            put(&l, n, snprintf(n, sizeof(n), "%d", va_arg(ap, int)));
        } else put_str(&l, va_arg(ap, const char*));
    }
    send_line(&l);
}

void status_event(const char* event, const char* fmt, ...) {
    if (status_fd < 0) return;
    va_list ap;
    va_start(ap, fmt);
    vevent(event, fmt, ap);
    va_end(ap);
}

static void verror(const char* kind, const char* file, int line, const char* fmt, va_list ap) {
    char msg[2048];
    vsnprintf(msg, sizeof(msg), fmt, ap);
    size_t n = strlen(msg);
    while (n && msg[n - 1] == '\n') msg[--n] = '\0'; /* a line, not its terminator */
    if (!file && !line && request_file) {
        file = request_file;
        line = request_line;
    }
    if (line > 0)
        status_event("error", "ssis", "kind", kind, "file", file, "line", line, "message", msg);
    else
        status_event("error", "sss", "kind", kind, "file", file, "message", msg);
}

void status_error(const char* kind, const char* file, int line, const char* fmt, ...) {
    if (status_fd < 0) return;
    va_list ap;
    va_start(ap, fmt);
    verror(kind, file, line, fmt, ap);
    va_end(ap);
}

void status_config_error(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    va_end(ap);
    fputc('\n', stderr);
    if (status_fd < 0) return;
    va_start(ap, fmt);
    verror("config", NULL, 0, fmt, ap);
    va_end(ap);
}

void status_set_request(const char* file, int line) {
    request_file = file;
    request_line = line;
}

void status_set_exit(int status) { exit_status = status; }

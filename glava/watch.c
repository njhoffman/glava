#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "watch.h"

#ifdef __linux__
#include <sys/inotify.h>

/* how long the files must be quiet before a change counts (seconds) */
#define WATCH_SETTLE 0.15

/* The directories are watched, not the files: most editors write a new file and rename it over the old one, which a
   watch on the file would lose. */
struct watched {
    int   wd;   /* its directory's watch */
    char* path;
    const char* name; /* the last part of path */
};

static int fd = -1;
static struct watched* files = NULL;
static size_t files_sz = 0;
static struct timespec changed_at;
static bool changed = false;
static const char* changed_path = "";

bool watch_enable(void) {
    if (fd == -1)
        fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    return fd != -1;
}

static void note(const char* path) {
    for (size_t t = 0; t < files_sz; ++t)
        if (!strcmp(files[t].path, path)) return;
    const char* slash = strrchr(path, '/');
    size_t len = slash ? (size_t) (slash - path) : 0;
    char dir[len + 2];
    if (!slash)    strcpy(dir, ".");
    else if (!len) strcpy(dir, "/");
    else {
        memcpy(dir, path, len);
        dir[len] = '\0';
    }
    int wd = inotify_add_watch(fd, dir, IN_CLOSE_WRITE | IN_CREATE | IN_MOVED_TO | IN_MOVED_FROM | IN_DELETE | IN_ONLYDIR);
    if (wd == -1) return; /* no such directory: nothing to change in it */
    char* copy = strdup(path);
    struct watched* more = copy ? realloc(files, sizeof(*files) * (files_sz + 1)) : NULL;
    if (!more) {
        free(copy);
        return;
    }
    files = more;
    files[files_sz++] = (struct watched) { .wd = wd, .path = copy, .name = slash ? copy + (slash - path) + 1 : copy };
}

void watch_note(const char* path) {
    if (fd == -1) return;
    int err = errno; /* the caller may be about to report an open that failed */
    note(path);
    /* a link into a dotfiles directory: what is edited is the file it leads to */
    char* real = realpath(path, NULL);
    if (real) {
        note(real);
        free(real);
    }
    errno = err;
}

bool watch_poll(void) {
    if (fd == -1) return false;
    char buf[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
    ssize_t n;
    while ((n = read(fd, buf, sizeof(buf))) > 0) {
        for (char* p = buf; p < buf + n; ) {
            const struct inotify_event* e = (const struct inotify_event*) p;
            p += sizeof(*e) + e->len;
            if (!e->len) continue;
            for (size_t t = 0; t < files_sz; ++t) {
                if (files[t].wd == e->wd && !strcmp(files[t].name, e->name)) {
                    clock_gettime(CLOCK_MONOTONIC, &changed_at);
                    changed      = true;
                    changed_path = files[t].path;
                    break;
                }
            }
        }
    }
    if (!changed) return false;
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if ((double) (now.tv_sec - changed_at.tv_sec) + (double) (now.tv_nsec - changed_at.tv_nsec) / 1e9 < WATCH_SETTLE)
        return false;
    changed = false;
    return true;
}

const char* watch_changed(void) { return changed_path; }

void watch_close(void) {
    if (fd == -1) return;
    close(fd);
    fd = -1;
    for (size_t t = 0; t < files_sz; ++t) free(files[t].path);
    free(files);
    files        = NULL;
    files_sz     = 0;
    changed      = false;
    changed_path = "";
}

#else

bool watch_enable(void)            { errno = ENOSYS; return false; }
void watch_note(const char* path)  { (void) path; }
bool watch_poll(void)              { return false; }
const char* watch_changed(void)    { return ""; }
void watch_close(void)             { }

#endif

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
#include <sys/stat.h>

/* how long the files must be quiet before a change counts (seconds) */
#define WATCH_SETTLE 0.15
/* how often the directories are looked at, whether they are still those watched (seconds) */
#define WATCH_LOOK 1.0

/* The directories are watched, not the files: most editors write a new file and rename it over the old one, which a
   watch on the file would lose. */
struct watched {
    int   wd;   /* its directory's watch, -1 when that ended */
    dev_t dev;  /* the directory watched: another one in its place is not */
    ino_t ino;
    char* path;
    const char* name; /* the last part of path */
};

static int fd = -1;
static struct watched* files = NULL;
static size_t files_sz = 0;
static struct timespec changed_at;
static bool changed = false;
static const char* changed_path = "";
static struct timespec looked_at;

static double since(const struct timespec* then) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (double) (now.tv_sec - then->tv_sec) + (double) (now.tv_nsec - then->tv_nsec) / 1e9;
}

static void changes(const char* path) {
    clock_gettime(CLOCK_MONOTONIC, &changed_at);
    changed      = true;
    changed_path = path;
}

bool watch_enable(void) {
    if (fd == -1)
        fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    return fd != -1;
}

/* Watch the directory the file is in: false when there is none */
static bool watch_dir(struct watched* f, const char* path) {
    const char* slash = strrchr(path, '/');
    size_t len = slash ? (size_t) (slash - path) : 0;
    char dir[len + 2];
    if (!slash)    strcpy(dir, ".");
    else if (!len) strcpy(dir, "/");
    else {
        memcpy(dir, path, len);
        dir[len] = '\0';
    }
    struct stat st;
    if (stat(dir, &st)) return false;
    if (f->wd != -1 && f->dev == st.st_dev && f->ino == st.st_ino) return true; /* the one watched already */
    int wd = inotify_add_watch(fd, dir, IN_CLOSE_WRITE | IN_CREATE | IN_MOVED_TO | IN_MOVED_FROM | IN_DELETE | IN_ONLYDIR);
    if (wd == -1) return false;
    f->wd  = wd;
    f->dev = st.st_dev;
    f->ino = st.st_ino;
    return true;
}

static void note(const char* path) {
    for (size_t t = 0; t < files_sz; ++t)
        if (!strcmp(files[t].path, path)) return;
    struct watched f = { .wd = -1 };
    if (!watch_dir(&f, path)) return; /* no such directory: nothing to change in it */
    const char* slash = strrchr(path, '/');
    char* copy = strdup(path);
    struct watched* more = copy ? realloc(files, sizeof(*files) * (files_sz + 1)) : NULL;
    if (!more) {
        free(copy);
        return;
    }
    files = more;
    f.path = copy;
    f.name = slash ? copy + (slash - path) + 1 : copy;
    files[files_sz++] = f;
}

/* A directory can be replaced whole (a dotfiles manager, a package's update, a link that now leads elsewhere, here or
   further up): its watch stays with the old one, or ends with it. Watch what has its name now; that is a change. */
static void look_again(void) {
    if (since(&looked_at) < WATCH_LOOK) return;
    clock_gettime(CLOCK_MONOTONIC, &looked_at);
    for (size_t t = 0; t < files_sz; ++t) {
        int old = files[t].wd;
        if (!watch_dir(&files[t], files[t].path) || files[t].wd == old) continue; /* gone for now, or the same */
        changes(files[t].path);
        bool used = old == -1;
        for (size_t i = 0; i < files_sz && !used; ++i) used = files[i].wd == old;
        if (!used) inotify_rm_watch(fd, old);
    }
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
            if (e->mask & IN_IGNORED) { /* the directory was deleted */
                for (size_t t = 0; t < files_sz; ++t)
                    if (files[t].wd == e->wd) files[t].wd = -1;
                continue;
            }
            if (!e->len) continue;
            for (size_t t = 0; t < files_sz; ++t) {
                if (files[t].wd == e->wd && !strcmp(files[t].name, e->name)) {
                    changes(files[t].path);
                    break;
                }
            }
        }
    }
    look_again();
    if (!changed || since(&changed_at) < WATCH_SETTLE) return false;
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

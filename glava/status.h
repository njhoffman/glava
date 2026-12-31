#ifndef GLAVA_STATUS_H
#define GLAVA_STATUS_H

#include <stdbool.h>

/* --status-fd=N: events as JSON lines on a file descriptor the caller opened, for programs that run GLava
   (stdout and stderr stay as they are). Each event is one object on one line, written whole:

     {"event":"ready","window":"0x1a00002","x":0,"y":0,"width":200,"height":150}
     {"event":"error","kind":"shader","file":"/path/bars/1.frag","line":12,"message":"..."}
     {"event":"audio","state":"opened","backend":"fifo","source":"/tmp/mpd.fifo"}
     {"event":"reload"}
     {"event":"reload","id":"42"}
     {"event":"exit","status":0}

     {"event":"dropped","count":3}

   With no status descriptor every call returns at once. A reader that goes away stops the events, not GLava; one that
   stops reading loses the events it has no room for, whole ones, and a "dropped" event says how many once it reads. */

/* Start writing events to `fd`; false (and nothing changes) when it is not a descriptor open for writing */
bool status_open(int fd);
/* `fd` is about to be used for something else (--print-window takes standard output): the events go on where they went */
void status_leave_fd(int fd);
bool status_enabled(void);

/* An event with pairs of a key and a value: `s` a string (NULL for JSON null), `i` an int, in the order of `fmt`.
   status_event("audio", "ss", "state", "opened", "source", path) */
void status_event(const char* event, const char* fmt, ...);

/* An error event. `kind` is "shader" or "config"; `file` may be NULL and `line` 0 when unknown. When
   both are, the location of the #request being run (status_set_request) is used, if there is one. */
void status_error(const char* kind, const char* file, int line, const char* fmt, ...)
    __attribute__((format(printf, 4, 5)));

/* Prints the message to stderr as GLava always has (with a newline), and sends it as a config error event */
void status_config_error(const char* fmt, ...) __attribute__((format(printf, 1, 2)));

/* The #request being run (glsl_ext sets it around each handler): file NULL clears it */
void status_set_request(const char* file, int line);

/* The status GLava exits with, for the exit event (sent when the process exits) */
void status_set_exit(int status);

#endif

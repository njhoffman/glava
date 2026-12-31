#ifndef WATCH_H
#define WATCH_H

#include <stdbool.h>

/* --watch: the configuration and shader files glava loads, watched for changes. Everything runs on GLava's own
   thread; before watch_enable (and without inotify) the other calls do nothing. */

/* start watching; false (errno set) when the system cannot */
bool watch_enable(void);
/* a file that was looked for, whether it exists or not: one made later (a user's copy over the default) counts too */
void watch_note(const char* path);
/* whether a noted file changed, once the changes have stopped for a moment: an editor saves in several steps */
bool watch_poll(void);
/* a changed file's path, the last one seen (for the log) */
const char* watch_changed(void);
void watch_close(void);

#endif

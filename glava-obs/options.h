#ifndef GLAVA_OBS_OPTIONS_H
#define GLAVA_OBS_OPTIONS_H

#include <stdbool.h>
#include <stddef.h>

/* Whether `words` (the source's "GLava options", split like a shell would) holds only the options GLava takes
   inside OBS: -v -a -s -D -r -e -m --config-dir --strict, each with its value (attached, after '=', or the next
   word). The rest exit or print (--help, --list, --check), read OBS's own stdin (--pipe), or place a window
   (--desktop, --monitor, -b). When not, why_not (why_not_sz bytes) says which word and why. */
bool obs_options_allowed(char* const* words, size_t n, char* why_not, size_t why_not_sz);

#endif

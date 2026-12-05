#ifndef GLSL_VERSION_H
#define GLSL_VERSION_H

#include <stddef.h>

/* GLava prepends its own header to every shader, starting with `#version`, so a
   module that declares its own `#version` (upstream #261) has one too many.

   glsl_take_version looks for a `#version` directive before any code in `src`
   (only whitespace, comments and `#line` directives may precede it, as GLSL
   requires). When there is one, it is overwritten with spaces (line numbers
   in compiler errors stay right), its profile ("core", "compatibility", "es")
   is copied to `profile` (empty when there is none) and its number returned.
   Returns 0 and leaves `src` alone otherwise. */
int glsl_take_version(char* src, size_t len, char* profile, size_t profile_sz);

#endif

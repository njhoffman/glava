#ifndef GLSL_WORDS_H
#define GLSL_WORDS_H

#include <stddef.h>

/* GLSL reads a name nobody defined as 0 in an #if, so a setting with a misspelt word (`#define COLOR_MODE RAINBOW`)
   silently acts as the first of its values.

   glsl_unknown_words looks in `src`, a shader with its includes resolved, for macros that an #if or #elif tests and
   whose value is such a name, and calls `found` for each once: the macro, the word, and the same word in upper case
   when that one is defined (NULL otherwise). Names that begin with an underscore or GL_ are left alone: they are
   GLava's bindings and the compiler's own. */
void glsl_unknown_words(const char* src, size_t len,
                        void (*found)(void* data, const char* name, const char* word, const char* meant), void* data);

#endif

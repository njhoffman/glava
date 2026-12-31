#include <ctype.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#include "glsl_words.h"

struct macro {
    char* name;
    char* word;    /* the value when it is one name, else NULL */
    bool told;
};

struct macros { struct macro* at; size_t sz; };

static bool name_start(char c) { return isalpha((unsigned char) c) || c == '_'; }
static bool name_char (char c) { return isalnum((unsigned char) c) || c == '_'; }

static const char* blanks(const char* s) {
    while (*s == ' ' || *s == '\t' || *s == '\r') ++s;
    return s;
}

/* The name at `s` as a new string (NULL without one); *end is after it */
static char* take_name(const char* s, const char** end) {
    const char* e = s;
    if (name_start(*s))
        while (name_char(*e)) ++e;
    *end = e;
    return e == s ? NULL : strndup(s, e - s);
}

/* The source without comments and with continued lines joined, NUL-terminated */
static char* plain(const char* src, size_t len) {
    char* out = malloc(len + 1);
    size_t o = 0;
    for (size_t t = 0; t < len; ++t) {
        char next = t + 1 < len ? src[t + 1] : '\0';
        if (src[t] == '/' && next == '/') {
            while (t + 1 < len && src[t + 1] != '\n') ++t;
        } else if (src[t] == '/' && next == '*') {
            for (t += 2; t < len && !(src[t] == '*' && t + 1 < len && src[t + 1] == '/'); ++t);
            ++t;
            out[o++] = ' ';
        } else if (src[t] == '\\' && next == '\n') {
            ++t;
        } else
            out[o++] = src[t] ? src[t] : ' ';
    }
    out[o] = '\0';
    return out;
}

static struct macro* lookup(struct macros* m, const char* name) {
    for (size_t t = 0; t < m->sz; ++t)
        if (!strcmp(m->at[t].name, name))
            return &m->at[t];
    return NULL;
}

/* `s` is after "define": the last definition counts, except a fallback (after an #ifndef of the same name) */
static void define(struct macros* m, const char* s, const char* unless) {
    char* name = take_name(blanks(s), &s), * word = NULL;
    if (!name) return;
    if (*s != '(') { /* not function-like */
        int open = 0;
        for (s = blanks(s); *s == '('; s = blanks(s + 1)) ++open;
        word = take_name(s, &s);
        for (s = blanks(s); *s == ')'; s = blanks(s + 1)) --open;
        if (word && (*s || open)) { /* more than the one name */
            free(word);
            word = NULL;
        }
    }
    struct macro* had = lookup(m, name);
    if (!had) {
        m->at = realloc(m->at, ++m->sz * sizeof(*m->at));
        m->at[m->sz - 1] = (struct macro) { .name = name, .word = word };
        return;
    }
    if (unless && !strcmp(unless, name))
        free(word);
    else {
        free(had->word);
        had->word = word;
    }
    free(name);
}

static void test(struct macros* m, const char* s,
                 void (*found)(void*, const char*, const char*, const char*), void* data) {
    bool defined = false; /* the next name is an operand of defined */
    while (*s) {
        if (!name_start(*s)) {
            if (isdigit((unsigned char) *s)) /* with its suffix or hex digits */
                while (name_char(*s)) ++s;
            else ++s;
            continue;
        }
        char* name = take_name(s, &s);
        if (!strcmp(name, "defined"))
            defined = true;
        else if (defined)
            defined = false;
        else {
            struct macro* at = lookup(m, name);
            /* a macro may name another one, which holds the word; the limit ends a circle */
            for (int hops = 0; at && at->word && hops < 16; ++hops) {
                struct macro* next = lookup(m, at->word);
                if (!next) {
                    if (!at->told && at->word[0] != '_' && strncmp(at->word, "GL_", 3)) {
                        char* upper = strdup(at->word);
                        for (char* c = upper; *c; ++c) *c = (char) toupper((unsigned char) *c);
                        at->told = true;
                        found(data, at->name, at->word, lookup(m, upper) ? upper : NULL);
                        free(upper);
                    }
                    break;
                }
                at = next;
            }
        }
        free(name);
    }
}

void glsl_unknown_words(const char* src, size_t len,
                        void (*found)(void* data, const char* name, const char* word, const char* meant), void* data) {
    char* text = plain(src, len);
    struct macros m = { .at = NULL, .sz = 0 };
    char* unless = NULL; /* the last line was an #ifndef of this name */
    /* the definitions first: a word may be defined after the setting, or even after its test in another branch */
    for (int pass = 0; pass < 2; ++pass) {
        for (char* line = text, * next; line; line = next) {
            char* nl = strchr(line, '\n');
            next = nl ? nl + 1 : NULL;
            if (nl) *nl = '\0';
            const char* s = blanks(line);
            if (*s == '#') {
                s = blanks(s + 1);
                if (pass == 0) {
                    if (!strncmp(s, "define", 6) && !name_char(s[6]))
                        define(&m, s + 6, unless);
                    free(unless);
                    unless = NULL;
                    if (!strncmp(s, "ifndef", 6) && !name_char(s[6]))
                        unless = take_name(blanks(s + 6), &s);
                } else if (!strncmp(s, "if", 2) && !name_char(s[2]))
                    test(&m, s + 2, found, data);
                else if (!strncmp(s, "elif", 4) && !name_char(s[4]))
                    test(&m, s + 4, found, data);
            }
            if (nl) *nl = '\n';
        }
    }
    free(unless);
    for (size_t t = 0; t < m.sz; ++t) {
        free(m.at[t].name);
        free(m.at[t].word);
    }
    free(m.at);
    free(text);
}

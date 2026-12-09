#include <ctype.h>
#include <stdbool.h>
#include <string.h>

#include "glsl_version.h"

static bool starts(const char* p, const char* end, const char* word) {
    size_t n = strlen(word);
    return (size_t) (end - p) >= n && !memcmp(p, word, n);
}

static const char* line_end(const char* p, const char* end) {
    while (p < end && *p != '\n') ++p;
    return p;
}

/* `#` followed by optional blanks, then `word` ending at a non-identifier character */
static const char* directive(const char* p, const char* end, const char* word) {
    if (p >= end || *p != '#') return NULL;
    ++p;
    while (p < end && (*p == ' ' || *p == '\t')) ++p;
    if (!starts(p, end, word)) return NULL;
    p += strlen(word);
    if (p < end && (isalnum((unsigned char) *p) || *p == '_')) return NULL;
    return p;
}

int glsl_take_version(char* src, size_t len, char* profile, size_t profile_sz) {
    const char* end = src + len;
    char* p = src;
    if (profile_sz) profile[0] = '\0';

    while (p < end) {
        if (isspace((unsigned char) *p)) { ++p; continue; }
        if (starts(p, end, "//")) { p = (char*) line_end(p, end); continue; }
        if (starts(p, end, "/*")) {
            const char* c = p + 2;
            while (c < end && !starts(c, end, "*/")) ++c;
            if (c >= end) return 0; /* unterminated comment: leave it to the compiler */
            p = (char*) c + 2;
            continue;
        }
        if (directive(p, end, "line")) { p = (char*) line_end(p, end); continue; }
        break;
    }

    const char* q = directive(p, end, "version");
    if (!q) return 0;
    const char* eol = line_end(q, end);

    while (q < eol && (*q == ' ' || *q == '\t')) ++q;
    int version = 0;
    if (q >= eol || !isdigit((unsigned char) *q)) return 0;
    while (q < eol && isdigit((unsigned char) *q)) {
        if (version > 100000) return 0; /* no such version, and the int would overflow */
        version = version * 10 + (*q++ - '0');
    }
    while (q < eol && (*q == ' ' || *q == '\t')) ++q;

    size_t n = 0;
    while (q + n < eol && (isalnum((unsigned char) q[n]) || q[n] == '_')) ++n;
    if (profile_sz) {
        if (n >= profile_sz) n = profile_sz - 1;
        memcpy(profile, q, n);
        profile[n] = '\0';
    }

    for (char* c = p; c < eol; ++c)
        if (*c != '\r') *c = ' ';
    return version;
}

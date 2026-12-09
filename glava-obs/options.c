#include <stdio.h>
#include <string.h>

#include "options.h"

/* `arg`: the option takes a value */
static const struct { char short_name; const char* long_name; bool arg; } allowed[] = {
    { 'v', "verbose",    false }, { 'a', "audio",     true  }, { 's', "source",    true }, { 'D', "define", true },
    { 'r', "request",    true  }, { 'e', "entry",     true  }, { 'm', "force-mod", true },
    { 0,   "config-dir", true  }, { 0,   "strict",    false },
};
#define ALLOWED_N (sizeof(allowed) / sizeof(*allowed))

bool obs_options_allowed(char* const* words, size_t n, char* why_not, size_t why_not_sz) {
    for (size_t t = 0; t < n; ++t) {
        const char* w     = words[t];
        bool        found = false, arg = false, attached = false, is_long = !strncmp(w, "--", 2);
        if (is_long) {
            size_t len = strcspn(w + 2, "=");
            for (size_t o = 0; o < ALLOWED_N; ++o) {
                if (strlen(allowed[o].long_name) == len && !strncmp(w + 2, allowed[o].long_name, len)) {
                    found    = true;
                    arg      = allowed[o].arg;
                    attached = w[2 + len] == '=';
                    break;
                }
            }
        } else if (w[0] == '-' && w[1]) {
            for (size_t o = 0; o < ALLOWED_N; ++o) {
                if (allowed[o].short_name && allowed[o].short_name == w[1]) {
                    found    = true;
                    arg      = allowed[o].arg;
                    attached = w[2] != '\0';
                    /* -vv: letters after one that takes no value are more options: only v */
                    if (!arg)
                        for (const char* c = w + 2; *c && found; ++c) found = *c == 'v';
                    break;
                }
            }
        }
        if (!found) {
            snprintf(why_not, why_not_sz, "\"%s\" is not available in OBS (allowed: -v -a -s -D -r -e -m "
                     "--config-dir --strict)", w);
            return false;
        }
        if (arg && !attached) {
            if (t + 1 >= n) {
                snprintf(why_not, why_not_sz, "\"%s\" needs a value", w);
                return false;
            }
            ++t; /* its value, whatever it looks like ("-r 'setopacity none'") */
        } else if (!arg && attached && is_long) {
            snprintf(why_not, why_not_sz, "\"%s\" takes no value", w);
            return false;
        }
    }
    return true;
}

/* obs_options_allowed: the options the OBS source passes to GLava (TAP; needs no libobs) */
#include <stdio.h>
#include <string.h>

#include "options.h"

static int failures = 0, test_no = 0;

static void check(bool want, const char* why_sub, char* const* words, size_t n, const char* name) {
    char why[256] = "";
    bool got  = obs_options_allowed(words, n, why, sizeof(why));
    bool pass = got == want && (!why_sub || strstr(why, why_sub));
    printf("%sok %d - %s\n", pass ? "" : "not ", ++test_no, name);
    if (!pass) {
        printf("# got %d, why: %s\n", got, why);
        ++failures;
    }
}

#define WORDS(...) (char* const[]) { __VA_ARGS__ }, sizeof((char* const[]) { __VA_ARGS__ }) / sizeof(char*)

int main(void) {
    check(true, NULL, (char* const[]) { NULL }, 0, "no options");
    check(true, NULL, WORDS("-m", "radial", "-r", "setopacity none", "-v"), "short options, values in the next word");
    check(true, NULL, WORDS("-mbars", "-Dfoo=1", "-vv"), "values attached; -vv");
    check(true, NULL, WORDS("--force-mod=wave", "--request", "--help", "--strict", "--config-dir", "/tmp/c"),
          "long options, a value that looks like an option (\"--help\" given to --request)");
    check(false, "\"--help\" is not available in OBS", WORDS("--help"), "--help refused");
    check(false, "\"-h\" is not available", WORDS("-m", "bars", "-h"), "-h refused after an allowed one");
    check(false, "\"--list=modules\" is not available", WORDS("--list=modules"), "--list refused");
    check(false, "\"--pipe\" is not available", WORDS("--pipe"), "--pipe refused (OBS's stdin)");
    check(false, "\"-b\" is not available", WORDS("-b", "glx"), "-b refused");
    check(false, "\"-vh\" is not available", WORDS("-vh"), "-vh: h is refused even after v");
    check(false, "\"--forced-mod=bars\" is not", WORDS("--forced-mod=bars"), "an unknown long option");
    check(false, "\"bars\" is not available", WORDS("bars"), "a stray word");
    check(false, "\"-r\" needs a value", WORDS("-r"), "a value missing at the end");
    check(false, "\"--strict=1\" takes no value", WORDS("--strict=1"), "a value on a flag");
    check(false, "\"--req\" is not", WORDS("--req", "x"), "abbreviations are refused (getopt would take them)");
    printf("1..%d\n", test_no);
    return failures ? 1 : 0;
}

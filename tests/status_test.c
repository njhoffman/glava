/* Tests for the --status-fd event lines (glava/status.c): each is one valid JSON object on one line, written whole.
   Prints TAP. */

#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "status.h"

static int failures = 0, test_no = 0;
static int rd = -1;

/* The next event line from the pipe, without its newline */
static const char* next_line(void) {
    static char buf[16384];
    size_t at = 0;
    while (at < sizeof(buf) - 1 && read(rd, buf + at, 1) == 1 && buf[at] != '\n')
        ++at;
    buf[at] = '\0';
    return buf;
}

static void check(const char* name, const char* got, const char* want) {
    bool pass = !strcmp(got, want);
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) {
        ++failures;
        printf("# got:  %s\n# want: %s\n", got, want);
    }
}

static void check_true(const char* name, bool pass, const char* got) {
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) {
        ++failures;
        printf("# got: %.200s\n", got);
    }
}

int main(void) {
    printf("1..25\n");
    int p[2];
    if (pipe(p)) return 1;
    rd = p[0];
    check_true("a closed descriptor is refused", !status_open(1000) && !status_enabled(), "");
    check_true("one open only for reading is refused", !status_open(p[0]) && !status_enabled(), "");
    check_true("an open descriptor is taken", status_open(p[1]) && status_enabled(), "");

    status_event("audio", "ssi", "state", "opened", "source", NULL, "n", -3);
    check("strings, null and ints, in order", next_line(),
          "{\"event\":\"audio\",\"state\":\"opened\",\"source\":null,\"n\":-3}");

    status_error("shader", "/a \"b\"\\c", 12, "x\ty\001z\n");
    check("quotes, backslashes and control characters are escaped; a trailing newline dropped", next_line(),
          "{\"event\":\"error\",\"kind\":\"shader\",\"file\":\"/a \\\"b\\\"\\\\c\",\"line\":12,"
          "\"message\":\"x\\ty\\u0001z\"}");

    status_error("config", NULL, 0, "no location");
    check("no file or line: file null, no line key", next_line(),
          "{\"event\":\"error\",\"kind\":\"config\",\"file\":null,\"message\":\"no location\"}");

    status_set_request("rc.glsl", 7);
    status_error("config", NULL, 0, "bad request");
    status_set_request(NULL, 0);
    check("an error while a #request runs takes its location", next_line(),
          "{\"event\":\"error\",\"kind\":\"config\",\"file\":\"rc.glsl\",\"line\":7,\"message\":\"bad request\"}");

    status_event("ready", "s", "window", "0x1\xc3\xa9");
    check("UTF-8 passes through", next_line(), "{\"event\":\"ready\",\"window\":\"0x1\xc3\xa9\"}");

    /* too long a value is cut, and the line still ends with the object's close */
    char big[12000];
    memset(big, '"', sizeof(big) - 1);
    big[sizeof(big) - 1] = '\0';
    status_event("long", "s", "v", big);
    const char* l = next_line();
    size_t n = strlen(l);
    /* `{"event":"long","v":"`, whole `\"` escapes, then the value's closing quote and the object's brace */
    const char* head = "{\"event\":\"long\",\"v\":\"";
    bool whole = n > 1000 && n < 8192 && !strncmp(l, head, strlen(head)) && !strcmp(l + n - 2, "\"}")
        && (n - strlen(head) - 2) % 2 == 0;
    for (size_t k = strlen(head); whole && k < n - 2; k += 2)
        whole = l[k] == '\\' && l[k + 1] == '"';
    check_true("a value too long for a line is cut at a whole escape, and the line is closed", whole, l);

    /* cut through multibyte characters at each offset: the line holds whole ones (3-byte, then 2- and 4-byte) */
    static const char* chars[] = { "\xe2\x82\xac", "\xc3\xa9", "\xf0\x9f\x8e\xb5" };
    for (size_t c = 0; c < sizeof(chars) / sizeof(*chars); ++c) {
        size_t cl = strlen(chars[c]);
        for (size_t lead = 0; lead < 4; ++lead) {
            char text[12000];
            size_t at = 0;
            for (; at < lead; ++at) text[at] = 'a';
            while (at + cl < sizeof(text)) { memcpy(text + at, chars[c], cl); at += cl; }
            text[at] = '\0';
            status_event("long", "s", "v", text);
            l = next_line();
            n = strlen(l);
            bool ok = n > 1000 && !strcmp(l + n - 2, "\"}");
            size_t k = strlen(head) + lead;
            for (; ok && k < n - 2; k += cl) ok = !memcmp(l + k, chars[c], cl) || k == n - 2;
            ok = ok && k == n - 2;
            char name[96];
            snprintf(name, sizeof(name), "a cut value ends on a whole %zu-byte character (%zu bytes before)", cl, lead);
            check_true(name, ok, l);
        }
    }

    /* a reader that stops: 400 events of 1 KB into a pipe of 64 KB. They end quickly, and what it reads later is whole
       lines in order, then how many are missing */
    char kb[1000];
    memset(kb, 'k', sizeof(kb) - 1);
    kb[sizeof(kb) - 1] = '\0';
    struct timespec from, to;
    clock_gettime(CLOCK_MONOTONIC, &from);
    for (int i = 0; i < 400; ++i)
        status_event("n", "is", "i", i, "v", kb);
    clock_gettime(CLOCK_MONOTONIC, &to);
    double took = (double) (to.tv_sec - from.tv_sec) + (double) (to.tv_nsec - from.tv_nsec) / 1e9;
    char note[64];
    snprintf(note, sizeof(note), "%.3f s", took);
    check_true("a stalled reader holds the events up once, briefly", took < 2.0, note);
    int got = 0;
    fcntl(rd, F_SETFL, O_NONBLOCK);
    for (;; ++got) {
        char want[32];
        snprintf(want, sizeof(want), "{\"event\":\"n\",\"i\":%d,", got);
        l = next_line();
        if (strncmp(l, want, strlen(want)) || strcmp(l + strlen(l) - 2, "\"}")) break;
    }
    /* the last line may be cut where the pipe was full: its end comes first now */
    char rest[2048];
    snprintf(rest, sizeof(rest), "%s", l);
    status_event("after", "");
    l = next_line();
    if (*rest) {
        snprintf(rest + strlen(rest), sizeof(rest) - strlen(rest), "%s", l);
        check_true("the line the pipe had no room for is finished", !strcmp(rest + strlen(rest) - 2, "\"}"), rest);
        ++got;
        l = next_line();
    } else check_true("the pipe held whole lines", true, "");
    snprintf(note, sizeof(note), "{\"event\":\"dropped\",\"count\":%d}", 400 - got);
    check("it is told how many events it missed", l, note);
    check("and the events go on", next_line(), "{\"event\":\"after\"}");
    return failures ? 1 : 0;
}

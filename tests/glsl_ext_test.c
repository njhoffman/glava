/* Tests for the shader preprocessor (glava/glsl_ext.c): what comes out, the arguments requests get, the errors and
   their lines, and that the `#line`s in the output give every line its own number. Prints TAP.
   `glsl_ext_test --fuzz COUNT SEED` runs it on random input instead, for the sanitizer build (tests/asan.bats). */

#include <setjmp.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "glava.h"
#include "render.h"
#include "glsl_ext.h"

/* What glsl_ext.c takes from glava.c: an error always jumps back to the test */
static jmp_buf* recover_to = NULL;
__attribute__((noreturn)) static void aborted(void) { fprintf(stdout, "Bail out! glava_abort\n"); exit(1); }
__attribute__((noreturn, visibility("default"))) void (*glava_abort)(void) = aborted;
void     glava_config_recover    (jmp_buf* to) { recover_to = to; }
jmp_buf* glava_config_recover_get(void)        { return recover_to; }
void glava_config_abort(void) {
    jmp_buf* to = recover_to;
    if (!to) aborted();
    recover_to = NULL;
    longjmp(*to, 1);
}
void glava_config_rethrow(jmp_buf* outer) {
    recover_to = outer;
    glava_config_abort();
}

static char seen[4096]; /* the requests handled: name(arg|arg) each */

static void saw(const char* name, const char* a, const char* b) {
    size_t at = strlen(seen);
    snprintf(seen + at, sizeof(seen) - at, b ? "%s(%s|%s)" : "%s(%s)", name, a, b);
}

#ifdef __clang__
#define HANDLER(...) ^(const char* name, void** args) { __VA_ARGS__ }
#else
static void on_one(const char* name, void** args) { saw(name, args[0], NULL); }
static void on_two(const char* name, void** args) { saw(name, args[0], args[1]); }
static void on_flag(const char* name, void** args) { saw(name, *(bool*) args[0] ? "true" : "false", NULL); }
#endif

static struct request_handler handlers[] = {
    #ifdef __clang__
    { "one",  "s",  HANDLER(saw(name, args[0], NULL);)                             },
    { "two",  "ss", HANDLER(saw(name, args[0], args[1]);)                          },
    { "flag", "b",  HANDLER(saw(name, *(bool*) args[0] ? "true" : "false", NULL);) },
    #else
    { "one",  "s",  on_one  },
    { "two",  "ss", on_two  },
    { "flag", "b",  on_flag },
    #endif
    { .name = NULL }
};

static struct rd_bind binds[] = { { .name = "fg", .stype = "vec4", .type = STDIN_TYPE_VEC4 }, { .name = NULL } };

static char out[1 << 16];   /* the processed source, or the error printed */

/* Process `src`; false, with the message in `out`, on a configuration error */
static bool process(const char* src, size_t len, struct glsl_define* defines) {
    fflush(stderr);
    FILE* err = tmpfile();
    int saved = dup(STDERR_FILENO);
    dup2(fileno(err), STDERR_FILENO);
    seen[0] = '\0';
    volatile bool ok = false;
    jmp_buf here;
    struct glsl_ext ext = { .source = src, .source_len = len, .cd = "/nonexistent", .handlers = handlers,
                            .binds = binds, .defines = defines };
    if (!setjmp(here)) {
        glava_config_recover(&here);
        ext_process(&ext, "t");
        snprintf(out, sizeof(out), "%s", ext.processed);
        ext_free(&ext);
        ok = true;
    }
    glava_config_recover(NULL);
    fflush(stderr);
    dup2(saved, STDERR_FILENO);
    close(saved);
    if (!ok) {
        rewind(err);
        size_t n = fread(out, 1, sizeof(out) - 1, err);
        out[n] = '\0';
    }
    fclose(err);
    return ok;
}

static int failures = 0, test_no = 0;

static void result(const char* name, bool pass) {
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) {
        ++failures;
        printf("# requests: %s\n# out: ", seen);
        for (const char* c = out; *c; ++c) {
            putchar(*c);
            if (*c == '\n') printf("#      ");
        }
        putchar('\n');
    }
}

/* The output, after its leading `#line 1 0` */
static void gives(const char* name, const char* src, const char* want) {
    result(name, process(src, strlen(src), NULL) && !strncmp(out, "#line 1 0\n", 10) && !strcmp(out + 10, want));
}
static void requests(const char* name, const char* src, const char* want) {
    result(name, process(src, strlen(src), NULL) && !strcmp(seen, want));
}
static void refused(const char* name, const char* src, const char* want) {
    result(name, !process(src, strlen(src), NULL) && strstr(out, want));
}

/* The line a compiler gives the text at `at` in the output, by the `#line`s before it */
static int line_of(const char* text, const char* at) {
    int line = 1, n;
    for (const char* p = text; p < at; ) {
        const char* nl = strchr(p, '\n');
        if (!nl || nl >= at) break;
        line = sscanf(p, "#line %d", &n) == 1 ? n : line + 1;
        p = nl + 1;
    }
    return line;
}

/* Every `L<number>` in the output is on that line; each is written as `L3` on line 3 of `src` */
static void lines(const char* name, const char* src, struct glsl_define* defines) {
    bool pass = process(src, strlen(src), defines);
    int found = 0;
    for (const char* p = out; pass && (p = strstr(p, "L")); ++p) {
        int want;
        if (sscanf(p, "L%d", &want) != 1) continue;
        ++found;
        pass = line_of(out, p) == want;
        if (!pass) printf("# L%d is on line %d\n", want, line_of(out, p));
    }
    result(name, pass && found);
}

static int fuzz(long count, unsigned seed) {
    static const char* const parts[] = {
        "#request", "#define", "#include", "#expand", "#if", "#endif", "#", "##", " ", " ", " ", "\t", "\n", "\n", "\r\n",
        "\"", "\\", "\\\n", "//", "/*", "*/", "/", "*", "@fg", "@fg:", "@nosuch:", "@nosuch", "(", ")", ":", ".", ",",
        "#ff0000", "#fff", "#12", "#a0a0b2ff", "one", "two", "flag", "true", "WIDTH", "x", "5", "\"a b\"", "\xEF\xBB\xBF",
        "vec4(1.0)", "'", "+", "-", "\x80"
    };
    long good = 0;
    srand(seed);
    for (long t = 0; t < count; ++t) {
        char src[1024];
        size_t len = 0;
        for (int n = rand() % 40; n > 0; --n) {
            const char* p = parts[(size_t) rand() % (sizeof(parts) / sizeof(*parts))];
            memcpy(src + len, p, strlen(p));
            len += strlen(p);
        }
        char* exact = malloc(len ? len : 1); /* not terminated: a read past the end is the sanitizer's to find */
        memcpy(exact, src, len);
        struct glsl_define defines[] = { { .name = "WIDTH", .value = "7" }, { .name = NULL } };
        good += process(exact, len, defines);
        free(exact);
    }
    printf("fuzz: %ld inputs, %ld processed, %ld refused (seed %u)\n", count, good, count - good, seed);
    return 0;
}

int main(int argc, char** argv) {
    if (argc == 4 && !strcmp(argv[1], "--fuzz"))
        return fuzz(atol(argv[2]), (unsigned) atol(argv[3]));

    /* colors */
    gives("a color", "a = #ff0000;\n", "a =  vec4(1.000000, 0.000000, 0.000000, 1.000000) ;\n");
    gives("a comment touching a color, with a # in it", "a = #ff0000// see issue #12\n",
          "a =  vec4(1.000000, 0.000000, 0.000000, 1.000000) // see issue #12\n");
    gives("a block comment touching a color", "#define C #ff0000/* #12 */\n",
          "#ifdef C\n#undef C\n#endif\n\n#line 1 0\n#define C  vec4(1.000000, 0.000000, 0.000000, 1.000000) /* #12 */\n");
    gives("a color at the start of a line", "mix(\n  #00ff00,\n#0000ff80)\n",
          "mix(\n   vec4(0.000000, 1.000000, 0.000000, 1.000000) ,\n vec4(0.000000, 0.000000, 1.000000, 0.501961) )\n");
    gives("division around a color opens no comment", "a = b /#ffffff/ c; // #x\n",
          "a = b / vec4(1.000000, 1.000000, 1.000000, 1.000000) / c; // #x\n");
    refused("a bad color names its line", "\n\na = #zz;\n", "[t:3] Invalid color format '#zz'");

    /* GLSL's own directives */
    gives("#if(1) and #endif//x are GLSL's", "#if(1)\nx\n#endif//x #y\n", "#if(1)\nx\n#endif//x #y\n");
    gives("a comment touching #else ends with its line", "#else/* #1 */\n#endif\n", "#else/* #1 */\n#endif\n");
    refused("a stray character after #", "#!x\n", "[t:1] Unexpected character '!'");

    /* #define */
    gives("blanks before a #define's name", "#define  \t W 1\n",
          "#ifdef W\n#undef W\n#endif\n\n#line 1 0\n#define  \t W 1\n");
    refused("a #define with no name", "\n#define\nx y\n", "[t:2] No arguments provided to #define");
    refused("a #define with blanks only", "#define   \n", "[t:1] No arguments provided to #define");

    /* files from Windows */
    gives("CRLF line ends", "a\r\n#if 1\r\nb\r\n#endif\r\n", "a\n#if 1\nb\n#endif\n");
    requests("CRLF after a request", "#request one bars\r\n#request flag true\r\n", "one(bars)flag(true)");
    gives("a byte order mark", "\xEF\xBB\xBF" "a\n", "a\n");

    /* requests and their arguments */
    requests("quoted, bare and empty arguments", "#request two \"a b\" c\n#request one \"\"\n", "two(a b|c)one()");
    requests("a quote in the comment after a request", "#request flag true // a 24 \"inch panel\n#request one x\n",
             "flag(true)one(x)");
    requests("a block comment after a request, and between arguments", "#request two a /* \" */ b /* x\n y */\n#request one z\n",
             "two(a|b)one(z)");
    requests("a comment touching a quoted argument", "#request one \"a\"// \"b\n#request one c\n", "one(a)one(c)");
    requests("slashes in a path are no comment", "#request one /tmp//x\n", "one(/tmp//x)");
    requests("slashes in quotes are no comment", "#request one \"//x /*\"\n", "one(//x /*)");
    requests("an unterminated comment ends the file", "#request one a /* x\n#request one b\n", "one(a)");
    requests("a bare #request does not take the next line", "#request\none x\n#request one y\n", "one(y)");
    refused("an unterminated quote names its line", "\n#request one \"a\n#request one b\n", "[t:2] a directive's argument has an opening");
    refused("an unterminated quote at the end of the file", "#request one \"a", "[t:1] a directive's argument has an opening");
    refused("an unknown request", "a\n#request nosuch 1\n", "[t:2] unknown request type 'nosuch'");

    /* line numbers */
    lines("lines after requests", "L1\n#request one a\nL3\n  #request flag true // x\n#request one b\nL6\n", NULL);
    lines("lines after a request with a comment over lines", "#request one a /* x\n y\n z */\nL4\n", NULL);
    lines("lines after #defines, with and without a value", "#define A\n#define B L2\nL3\n#define C\n#define D\nL6\n", NULL);
    lines("a #define's own continued lines", "#define A x \\\n L2 \\\n L3\nL4\n", NULL);
    lines("lines after colors, bindings and defaults", "#ff0000\nL2 @fg\nL3 @fg:#fff\nL4 @no:#fff\nL5 @fg:(@no:1)\nL6\n", NULL);

    /* --define */
    struct glsl_define w[] = { { .name = "W", .value = "7" }, { .name = NULL } };
    const char* src = "#define W 3 /* a comment\n on lines */\nL3\n#define W 4 \\\n + 1\nL6\n#define W 5 // /* x\nL8\n";
    lines("--define over a value with a comment over lines", src, w);
    result("--define drops all of the old value", !strstr(out, "on lines") && !strstr(out, "+ 1") && !strstr(out, "/*"));

    printf("1..%d\n", test_no);
    return failures ? 1 : 0;
}

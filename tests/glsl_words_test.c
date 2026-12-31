/* Tests for glsl_unknown_words (glava/glsl_words.c). Prints TAP. */

#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include "glsl_words.h"

static int failures = 0, test_no = 0;
static char got[512];

static void found(void* data, const char* name, const char* word, const char* meant) {
    (void) data;
    size_t n = strlen(got);
    snprintf(got + n, sizeof(got) - n, "%s=%s%s%s;", name, word, meant ? "?" : "", meant ? meant : "");
}

static void check(const char* name, const char* src, const char* want) {
    got[0] = '\0';
    glsl_unknown_words(src, strlen(src), found, NULL);
    bool pass = !strcmp(got, want);
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) { ++failures; printf("# got \"%s\", want \"%s\"\n", got, want); }
}

#define WORDS "#define NONE 0\n#define ORB 1\n"

int main(void) {
    printf("1..18\n");
    check("a known word", WORDS "#define CENTER ORB\n#if CENTER == ORB\n#endif\n", "");
    check("an unknown word", WORDS "#define CENTER BALL\n#if CENTER == ORB\n#endif\n", "CENTER=BALL;");
    check("the wrong case names the right one", WORDS "#define CENTER orb\n#if CENTER == ORB\n#endif\n", "CENTER=orb?ORB;");
    check("a number", WORDS "#define CENTER 1\n#if CENTER == ORB\n#endif\n", "");
    check("said once", "#define C X\n#if C == 1\n#elif C == 2\n#endif\n#if C\n#endif\n", "C=X;");
    check("#elif alone tests it", "#define C X\n#if 0\n#elif C == 2\n#endif\n", "C=X;");
    check("a word defined below", "#define C X\n#define X 3\n#if C == X\n#endif\n", "");
    check("a setting no #if tests (a color, a variable)", "#define C base\nvoid main() { f = C; }\n", "");
    check("the last definition counts", "#define C X\n#define C 1\n#if C\n#endif\n", "");
    check("a fallback after #ifndef does not", "#define C X\n#ifndef C\n#define C 1\n#endif\n#if C\n#endif\n", "C=X;");
    check("a fallback alone does", "#ifndef C\n#define C X\n#endif\n#if C\n#endif\n", "C=X;");
    check("defined() is not a test of the value", "#define C X\n#if defined(C) && defined C\n#endif\n", "");
    check("through another macro", "#define A B\n#define B X\n#if A == 1\n#endif\n", "B=X;");
    check("a circle ends", "#define A B\n#define B A\n#if A == 1\n#endif\n", "");
    check("in parentheses, with comments", "#define C /* a */ (X) // b\n#if (C) == 1\n#endif\n", "C=X;");
    check("in a comment", "/*\n#define C X\n#if C\n#endif\n*/\n// #if C\n#define C X\n", "");
    check("bindings and the compiler's names", "#define C _IN_c\n#define D GL_core_profile\n#if C + D\n#endif\n", "");
    check("no newline at the end, an open comment", "#define C X\n#if C /* open", "C=X;");
    return failures ? 1 : 0;
}

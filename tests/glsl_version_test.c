/* Tests for glsl_take_version (glava/glsl_version.c). Prints TAP. */

#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include "glsl_version.h"

static int failures = 0, test_no = 0;

/* Run the scanner on `in`; check the version, profile and rewritten text */
static void check(const char* name, const char* in, int want_version, const char* want_profile,
                  const char* want_out) {
    char buf[512], profile[16];
    snprintf(buf, sizeof(buf), "%s", in);
    int v = glsl_take_version(buf, strlen(buf), profile, sizeof(profile));
    bool pass = v == want_version && !strcmp(profile, want_profile) && !strcmp(buf, want_out);
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) {
        ++failures;
        printf("# got %d \"%s\", text:\n# %s\n", v, profile, buf);
    }
}

int main(void) {
    printf("1..12\n");
    check("no #version", "out vec4 f;\nvoid main() {}\n", 0, "", "out vec4 f;\nvoid main() {}\n");
    check("#version with profile on the first line", "#version 330 core\nout vec4 f;\n", 330, "core",
          "                 \nout vec4 f;\n");
    check("#version without profile", "#version 430\nx\n", 430, "", "            \nx\n");
    check("after glsl_ext's #line", "#line 1 0\n#version 450 compatibility\nx\n", 450, "compatibility",
          "#line 1 0\n                          \nx\n");
    check("after comments and blank lines", "// hi\n/* a\n b */\n\n  #  version 330\nx\n", 330, "",
          "// hi\n/* a\n b */\n\n                \nx\n");
    check("after code it is left to the compiler", "out vec4 f;\n#version 330\n", 0, "",
          "out vec4 f;\n#version 330\n");
    check("a #define first is code", "#define X 1\n#version 330\n", 0, "", "#define X 1\n#version 330\n");
    check("#versionx is not #version", "#versionx 330\n", 0, "", "#versionx 330\n");
    check("#version with no number is left alone", "#version core\n", 0, "", "#version core\n");
    check("a #version number no int holds is left alone", "#version 99999999999999999999\n", 0, "",
          "#version 99999999999999999999\n");
    check("unterminated comment", "/* x\n#version 330\n", 0, "", "/* x\n#version 330\n");
    check("CRLF line ending kept", "#version 330 core\r\nx\r\n", 330, "core", "                 \r\nx\r\n");
    return failures ? 1 : 0;
}

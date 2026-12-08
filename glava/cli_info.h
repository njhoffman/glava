#ifndef CLI_INFO_H
#define CLI_INFO_H

#include <stdbool.h>
#include <stdio.h>

/* Command line help, `--list` and `--completion` for the glava executable.
   Nothing here creates a window or a GL context. */

enum cli_color {
    CLI_COLOR_AUTO,
    CLI_COLOR_ALWAYS,
    CLI_COLOR_NEVER
};

struct cli_paths {
    const char* user;    /* user shader directory, e.g. ~/.config/glava */
    const char* system;  /* installed shader directory, e.g. /etc/xdg/glava */
    const char* const* system_dirs; /* every system directory in search order, NULL-terminated;
                                       NULL: only `system` */
};

/* Parse a `--color` argument; false if it is not auto, always or never. */
bool cli_parse_color(const char* arg, enum cli_color* out);

/* Resolve CLI_COLOR_AUTO for `stream`: color when it is a terminal and
   NO_COLOR is unset; FORCE_COLOR (non-empty) forces color on. */
bool cli_use_color(enum cli_color mode, FILE* stream);

void cli_print_help(FILE* stream, bool color, const char* audio_default,
                    const struct cli_paths* paths);

enum cli_list_result { CLI_LIST_OK, CLI_LIST_UNKNOWN, CLI_LIST_FAILED /* reported on stderr */ };

/* Print one entry per line for `kind` (see cli_list_kinds). `module` is -m's module, for `defines` (NULL: bars). */
enum cli_list_result cli_list(FILE* stream, const char* kind, const char* audio_default, const char* module,
                              const struct cli_paths* paths);

extern const char* const cli_list_kinds[];

/* Print the completion script for `shell` (zsh, bash or fish). Returns
   false for an unknown shell. */
bool cli_completion(FILE* stream, const char* shell);

/* The words a request's argument is one of ("native xroot none"), or NULL when any value goes or the request is
   unknown */
const char* cli_request_choices(const char* name);

#endif

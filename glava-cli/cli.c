#include <glava.h>
#include <signal.h>
#include <stdlib.h>
#include <stdio.h>
#include <unistd.h>

static glava_handle handle;

/* write(), not stdio: signal handlers may only call async-signal-safe functions. The messages go to
   stderr, so stdout keeps only what --print-window promises. */
#define SAY(s) do { ssize_t _w = write(STDERR_FILENO, s, sizeof(s) - 1); (void) _w; } while (0)

static void handle_term  (int _) {
    SAY("Interrupt received, closing...\n");
    glava_terminate(&handle);
}
static void handle_reload(int _) {
    SAY("User signal received, reloading...\n");
    glava_reload(&handle);
}

int main(int argc, char** argv) {
    /* SA_RESETHAND: a second TERM or Ctrl-C while shutting down ends the process at once */
    const struct sigaction term_action   = { .sa_handler = handle_term, .sa_flags = SA_RESETHAND };
    const struct sigaction reload_action = { .sa_handler = handle_reload };
    sigaction(SIGTERM, &term_action,   NULL);
    sigaction(SIGINT,  &term_action,   NULL);
    sigaction(SIGUSR1, &reload_action, NULL);
        
    glava_entry(argc, argv, &handle);
    return EXIT_SUCCESS;
}

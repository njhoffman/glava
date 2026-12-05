#include <glava.h>
#include <signal.h>
#include <stdlib.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

static glava_handle handle;

/* write(), not stdio: signal handlers may only call async-signal-safe functions. The messages go to
   stderr, so stdout keeps only what --print-window promises. */
#define SAY(s) do { ssize_t _w = write(STDERR_FILENO, s, sizeof(s) - 1); (void) _w; } while (0)

/* When the first TERM or INT arrived, in seconds on the monotonic clock (0: none yet). A repeat more
   than a second later ends a shutdown that hangs; one sooner is the same request delivered twice
   (timeout(1) signals the child and then its process group, systemd the whole unit), and must not
   kill GLava before it has flushed its output. */
static volatile sig_atomic_t first_term = 0;

static void handle_term  (int _) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now); /* async-signal-safe */
    sig_atomic_t secs = (sig_atomic_t) now.tv_sec + 1; /* + 1: never 0 */
    if (first_term == 0) {
        first_term = secs;
        SAY("Interrupt received, closing...\n");
        glava_terminate(&handle);
    } else if (secs - first_term >= 2) {
        SAY("Interrupt received again, exiting now\n");
        _exit(EXIT_FAILURE);
    }
}
static void handle_reload(int _) {
    SAY("User signal received, reloading...\n");
    glava_reload(&handle);
}

int main(int argc, char** argv) {
    const struct sigaction term_action   = { .sa_handler = handle_term   };
    const struct sigaction reload_action = { .sa_handler = handle_reload };
    sigaction(SIGTERM, &term_action,   NULL);
    sigaction(SIGINT,  &term_action,   NULL);
    sigaction(SIGUSR1, &reload_action, NULL);
        
    glava_entry(argc, argv, &handle);
    return EXIT_SUCCESS;
}

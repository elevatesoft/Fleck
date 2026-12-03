#include <sys/types.h>
extern int sandbox_check(pid_t, const char *, int, ...);
int fixture_sandbox_path_check(pid_t pid, const char *operation, int filter, const char *path) {
    return sandbox_check(pid, operation, filter, path);
}

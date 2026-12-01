#include <sys/types.h>

extern int sandbox_check(pid_t, const char *, int, ...);

int fleck_diagnostic_path_denied(pid_t pid, const char *operation, const char *path) {
  return sandbox_check(pid, operation, 1, path) == 1;
}

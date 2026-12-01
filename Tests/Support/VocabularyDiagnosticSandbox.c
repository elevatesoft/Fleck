#include <fcntl.h>
#include <sys/types.h>
#include <unistd.h>

extern int sandbox_check(pid_t, const char *, int, ...);

int fleck_diagnostic_path_denied(pid_t pid, const char *operation, const char *path) {
  return sandbox_check(pid, operation, 1, path) == 1;
}

int fleck_diagnostic_canary_descriptor_path(const char *path, char *buffer) {
  int fd = open(path, O_RDONLY);
  if (fd < 0) return -1;
  int result = fcntl(fd, F_GETPATH, buffer);
  close(fd);
  return result;
}

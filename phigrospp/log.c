// log_line, ios's log, in c as zig can't define a variadic function and os_log_with_type is a macro. root.zig calls it
#include <os/log.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

// root.zig's log.txt
extern FILE *log_file;

void log_line(bool error, const char *format, ...) {
  char *line;
  va_list args;
  va_start(args, format);
  if (vasprintf(&line, format, args) >= 0) {
    os_log_with_type(OS_LOG_DEFAULT, error ? OS_LOG_TYPE_ERROR : OS_LOG_TYPE_DEFAULT, "%{public}s", line);
    if (log_file) fprintf(log_file, "%s%s\n", error ? "E " : "", line);
    free(line);
  }
  va_end(args);
}

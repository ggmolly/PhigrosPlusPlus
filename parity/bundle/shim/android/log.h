// phigrospp.h includes it on the host too, where bundle.c logs to stderr
#include <stdio.h>
#define __android_log_print(priority, tag, ...) (fprintf(stderr, "c: " __VA_ARGS__), fputc('\n', stderr))

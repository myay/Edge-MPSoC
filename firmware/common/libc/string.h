// Minimal <string.h> for the firmware: the functions of common/libc_min.c
// (no C library is linked, -nostdlib)
#ifndef FW_STRING_H
#define FW_STRING_H
#include <stddef.h>

void  *memset(void *dst, int c, size_t n);
void  *memcpy(void *dst, const void *src, size_t n);
void  *memmove(void *dst, const void *src, size_t n);
int    memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);

#endif

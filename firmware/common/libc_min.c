// The few C library functions that GCC and FreeRTOS call (no newlib)
#include <stddef.h>
#include <stdint.h>
#include <string.h>   // common/libc/string.h: the prototypes

void *memset(void *dst, int c, size_t n)
{
   uint8_t *d = dst;
   while (n--)
      *d++ = (uint8_t)c;
   return dst;
}

void *memcpy(void *dst, const void *src, size_t n)
{
   uint8_t       *d = dst;
   const uint8_t *s = src;
   while (n--)
      *d++ = *s++;
   return dst;
}

void *memmove(void *dst, const void *src, size_t n)
{
   uint8_t       *d = dst;
   const uint8_t *s = src;
   if (d < s) {
      while (n--)
         *d++ = *s++;
   } else {
      d += n;
      s += n;
      while (n--)
         *--d = *--s;
   }
   return dst;
}

int memcmp(const void *a, const void *b, size_t n)
{
   const uint8_t *p = a, *q = b;
   for (; n; n--, p++, q++)
      if (*p != *q)
         return *p - *q;
   return 0;
}

size_t strlen(const char *s)
{
   size_t n = 0;
   while (s[n])
      n++;
   return n;
}

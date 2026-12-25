#include <stdarg.h>
#include "soc.h"
#include "console.h"

void con_putc(char c)
{
   SIM_CONSOLE = (uint32_t)(uint8_t)c;
}

void con_puts(const char *s)
{
   while (*s)
      con_putc(*s++);
}

// unsigned number in base 10 or 16, at least 'width' digits (zero padded)
static void put_num(uint32_t v, uint32_t base, int width)
{
   char buf[11];
   int  n = 0;
   do {
      uint32_t d = v % base;
      buf[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
      v /= base;
   } while (v != 0);
   while (n < width)
      buf[n++] = '0';
   while (n > 0)
      con_putc(buf[--n]);
}

void con_printf(const char *fmt, ...)
{
   va_list ap;
   va_start(ap, fmt);
   for (; *fmt; fmt++) {
      if (*fmt != '%') {
         con_putc(*fmt);
         continue;
      }
      fmt++;
      int width = 0;
      while (*fmt >= '0' && *fmt <= '9')
         width = width * 10 + (*fmt++ - '0');
      switch (*fmt) {
      case 'd': {
         int32_t v = va_arg(ap, int32_t);
         if (v < 0) {
            con_putc('-');
            v = -v;
         }
         put_num((uint32_t)v, 10, width);
         break;
      }
      case 'u': put_num(va_arg(ap, uint32_t), 10, width); break;
      case 'x': put_num(va_arg(ap, uint32_t), 16, width); break;
      case 's': con_puts(va_arg(ap, const char *));       break;
      case 'c': con_putc((char)va_arg(ap, int));          break;
      case '%': con_putc('%');                            break;
      default:  con_putc('?');                            break;
      }
   }
   va_end(ap);
}

void sim_exit(uint32_t code)
{
   SIM_EXIT = code;
   for (;;)
      ;
}

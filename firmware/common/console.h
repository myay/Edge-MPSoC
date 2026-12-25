// Small console output for the firmware tests (no C library):
// characters go to the simulation console (SIM_CONSOLE).
#ifndef CONSOLE_H
#define CONSOLE_H

#include <stdint.h>

void con_putc(char c);
void con_puts(const char *s);
// printf subset: %d %u %x %08x %s %c %%
void con_printf(const char *fmt, ...);
// end the simulation: 0 = pass, anything else = fail
void sim_exit(uint32_t code) __attribute__((noreturn));

#endif

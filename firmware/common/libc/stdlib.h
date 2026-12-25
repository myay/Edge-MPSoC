// Minimal <stdlib.h> for the firmware (no C library is linked, -nostdlib).
// FreeRTOS includes it only for NULL and size_t. With it, the build also works
// with a RISC-V GCC that has no C library headers (e.g. the Debian/Ubuntu
// package gcc-riscv64-unknown-elf without newlib).
#ifndef FW_STDLIB_H
#define FW_STDLIB_H
#include <stddef.h>
#endif

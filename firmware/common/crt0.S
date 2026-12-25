// ============================================================================
// Startup code for PicoRV32 in Edge-MPSoC
//   0x00  reset: jump over the interrupt entry
//   0x10  interrupt entry (PROGADDR_IRQ): jump to picorv32_irq_entry
// reset_handler: IRQ mask, gp, sp, copy .data, clear .bss, call main().
// The return value of main() is the exit code of the simulation.
// picorv32_irq_entry here is a weak default for bare-metal programs: it
// saves the caller-saved registers on the current stack and calls the C
// function irq_handler(irqs, pc). The FreeRTOS port replaces it.
// ============================================================================
#include "picorv32_asm.h"

   .section .text.start, "ax"
   .global _start
_start:
   j     reset_handler
   .balign 16                  // 0x10: PROGADDR_IRQ
irq_vector:
   j     picorv32_irq_entry

reset_handler:
   // mask all IRQs except ECALL and bus error (unmasked, else a trap)
   li    t0, 0xFFFFFFF9
   maskirq x0, t0

   .option push
   .option norelax
   la    gp, __global_pointer$
   .option pop
   la    sp, __stack_top

   // copy .data from the Exec SRAM (load address) to the Data SRAM
   la    a0, __data_load
   la    a1, __data_start
   la    a2, __data_end
1: bgeu  a1, a2, 2f
   lw    t0, 0(a0)
   sw    t0, 0(a1)
   addi  a0, a0, 4
   addi  a1, a1, 4
   j     1b
2:
   // clear .bss
   la    a1, __bss_start
   la    a2, __bss_end
3: bgeu  a1, a2, 4f
   sw    zero, 0(a1)
   addi  a1, a1, 4
   j     3b
4:
   call  main
   // exit code of the simulation (simulation console)
   li    t0, 0x20000004
   sw    a0, 0(t0)
5: j     5b

// ---------------------------------------------------------------------------
// default interrupt entry for bare-metal programs
// ---------------------------------------------------------------------------
   .section .text
   .weak picorv32_irq_entry
picorv32_irq_entry:
   addi  sp, sp, -64
   sw    ra,   0(sp)
   sw    t0,   4(sp)
   sw    t1,   8(sp)
   sw    t2,  12(sp)
   sw    a0,  16(sp)
   sw    a1,  20(sp)
   sw    a2,  24(sp)
   sw    a3,  28(sp)
   sw    a4,  32(sp)
   sw    a5,  36(sp)
   sw    a6,  40(sp)
   sw    a7,  44(sp)
   sw    t3,  48(sp)
   sw    t4,  52(sp)
   sw    t5,  56(sp)
   sw    t6,  60(sp)

   getq  a0, 1                 // IRQs to handle
   getq  a1, 0                 // return address
   call  irq_handler

   lw    ra,   0(sp)
   lw    t0,   4(sp)
   lw    t1,   8(sp)
   lw    t2,  12(sp)
   lw    a0,  16(sp)
   lw    a1,  20(sp)
   lw    a2,  24(sp)
   lw    a3,  28(sp)
   lw    a4,  32(sp)
   lw    a5,  36(sp)
   lw    a6,  40(sp)
   lw    a7,  44(sp)
   lw    t3,  48(sp)
   lw    t4,  52(sp)
   lw    t5,  56(sp)
   lw    t6,  60(sp)
   addi  sp, sp, 64
   retirq

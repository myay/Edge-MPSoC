// ============================================================================
// Startup code for the CV32E40P in Edge-MPSoC (runs from its ITCM)
//   0x3000_0000  vector table (mtvec after the reset, vectored mode):
//                +0x00 exceptions, +4*i interrupt i (32 entries, 0x80 bytes)
//                  16  doorbell REG_DB_CV32 -> cv32_db_isr
//                  all others               -> cv32_trap
//   0x3000_0080  boot address (_start): gp, sp, copy .data from the ITCM to
//                the DTCM, clear .bss, call main()
// cv32_db_isr and cv32_trap are weak: a program defines them in C with
// __attribute__((interrupt("machine"))) (saves the registers, ends with
// mret). The defaults here only stop in a loop.
// ============================================================================
   .option norvc               // one 4-byte jump per vector entry

   .section .vectors, "ax"
   .global __vector_table
__vector_table:
   j     cv32_trap             // 0: exceptions (and interrupt 0)
   .rept 15
   j     cv32_trap             // 1..15 (11: machine external, Cpu = "CV32E40P")
   .endr
   j     cv32_db_isr           // 16: doorbell
   .rept 15
   j     cv32_trap             // 17..31
   .endr

   .section .text.start, "ax"
   .global _start
_start:
   .option push
   .option norelax
   la    gp, __global_pointer$
   .option pop
   la    sp, __stack_top

   // copy .data from the ITCM (load address) to the DTCM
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
5: wfi                         // main returned: sleep
   j     5b

// ---------------------------------------------------------------------------
// default handlers (weak)
// ---------------------------------------------------------------------------
   .section .text
   .weak cv32_trap
   .weak cv32_db_isr
cv32_trap:
cv32_db_isr:
6: j     6b

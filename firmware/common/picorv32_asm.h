// PicoRV32 custom instructions as assembler macros (q registers q0..q3)
//   q0: return address, q1: IRQs to handle (written on interrupt entry)
//   q2, q3: free (scratch for the interrupt entry)
#ifndef PICORV32_ASM_H
#define PICORV32_ASM_H

// getq rd, qN
.macro getq rd, qn
   .insn r 0x0B, 4, 0, \rd, x\qn, x0
.endm
// setq qN, rs
.macro setq qn, rs
   .insn r 0x0B, 2, 1, x\qn, \rs, x0
.endm
// retirq: return from interrupt (pc = q0)
.macro retirq
   .insn r 0x0B, 0, 2, x0, x0, x0
.endm
// maskirq rd, rs
.macro maskirq rd, rs
   .insn r 0x0B, 6, 3, \rd, \rs, x0
.endm

#endif

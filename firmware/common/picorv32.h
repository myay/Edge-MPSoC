// ============================================================================
// PicoRV32 custom instructions (interrupts and timer), see the PicoRV32
// README. Encoding: opcode custom-0 (0x0B), funct7 selects the instruction.
//   maskirq rd, rs : rd = old IRQ mask, mask = rs (bit = 1: IRQ disabled)
//   timer   rd, rs : rd = old timer, timer = rs (counts down every cycle,
//                    IRQ 0 when it reaches 0)
//   waitirq rd     : wait for an IRQ, rd = pending IRQs
// getq/setq/retirq are only used in assembly (interrupt entry).
// ============================================================================
#ifndef PICORV32_H
#define PICORV32_H

#include <stdint.h>

// IRQ numbers (cpu_picorv32_axi.sv)
#define IRQ_TIMER    0
#define IRQ_ECALL    1   // ECALL / EBREAK / illegal instruction
#define IRQ_BUSERROR 2   // misaligned access
#define IRQ_NPU      3   // NPU job done
#define IRQ_SAMPLER  4   // data sampler transfer done
#define IRQ_CV32     5   // CV32E40P doorbell (REG_DB_PICO, Cpu = "BOTH" only)

// IRQ 1 and 2 are never masked: PicoRV32 stops (trap) on an ECALL or a bus
// error while they are masked.
#define IRQ_MASK_ALL (~((1u << IRQ_ECALL) | (1u << IRQ_BUSERROR)))
#define IRQ_MASK_NONE 0u

static inline uint32_t pico_maskirq(uint32_t mask)
{
   uint32_t old;
   __asm__ volatile (".insn r 0x0B, 6, 3, %0, %1, x0" : "=r"(old) : "r"(mask) : "memory");
   return old;
}

static inline uint32_t pico_timer(uint32_t cycles)
{
   uint32_t old;
   __asm__ volatile (".insn r 0x0B, 6, 5, %0, %1, x0" : "=r"(old) : "r"(cycles) : "memory");
   return old;
}

static inline uint32_t pico_waitirq(void)
{
   uint32_t irqs;
   __asm__ volatile (".insn r 0x0B, 4, 4, %0, x0, x0" : "=r"(irqs) : : "memory");
   return irqs;
}

#endif

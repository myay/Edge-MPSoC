// CV32E40P helpers: CSR access, interrupts, sleep
#ifndef CV32E40P_H
#define CV32E40P_H

#include <stdint.h>

#define CV32_IRQ_DB      16u            // doorbell: fast interrupt 16
#define MSTATUS_MIE      (1u << 3)

#define csr_read(csr) ({ uint32_t v_; __asm__ volatile ("csrr %0, " #csr : "=r"(v_)); v_; })
#define csr_write(csr, val) __asm__ volatile ("csrw " #csr ", %0" : : "r"((uint32_t)(val)) : "memory")
#define csr_set(csr, val)   __asm__ volatile ("csrs " #csr ", %0" : : "r"((uint32_t)(val)) : "memory")
#define csr_clear(csr, val) __asm__ volatile ("csrc " #csr ", %0" : : "r"((uint32_t)(val)) : "memory")

static inline void cv32_wfi(void) { __asm__ volatile ("wfi" : : : "memory"); }

#endif

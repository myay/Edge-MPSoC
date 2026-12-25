/* ============================================================================
 * FreeRTOS port for PicoRV32 (Edge-MPSoC): interrupt entry and context switch
 *
 * PicoRV32 jumps to PROGADDR_IRQ (0x10, crt0.S jumps on to here) with
 *   q0 = return address, q1 = IRQs to handle; no other IRQ is taken until
 *   retirq.
 * picorv32_irq_entry:
 *   1. save the context of the running task on its stack (frame below) and
 *      the stack pointer in its TCB (pxCurrentTCB->pxTopOfStack)
 *   2. switch to the interrupt stack (the main stack, unused after the
 *      scheduler has started)
 *   3. vPortIrqHandler(irqs, frame); if it returns 1: vTaskSwitchContext()
 *   4. restore the context of pxCurrentTCB (maybe another task), retirq
 * vPortStartFirstTask: step 4 for the first task.
 *
 * Frame (32 words = 128 bytes, 16-byte aligned):
 *   0: pc  4: ra  8..112: x5..x31  116: IRQ mask  120: critical nesting
 * ========================================================================== */
#include "picorv32_asm.h"

#define FRAME_SIZE   128
#define F_PC         0
#define F_RA         4
#define F_X(n)       (8 + 4 * ((n) - 5))
#define F_MASK       116
#define F_CRIT       120

    .section .text
    .global picorv32_irq_entry
    .global vPortStartFirstTask
    .extern pxCurrentTCB
    .extern uxCriticalNesting
    .extern vPortIrqHandler
    .extern vTaskSwitchContext

picorv32_irq_entry:
    setq    2, x1                 /* q2 = ra */
    setq    3, x5                 /* q3 = t0 */
    addi    sp, sp, -FRAME_SIZE

    sw      x6,  F_X(6)(sp)
    sw      x7,  F_X(7)(sp)
    sw      x8,  F_X(8)(sp)
    sw      x9,  F_X(9)(sp)
    sw      x10, F_X(10)(sp)
    sw      x11, F_X(11)(sp)
    sw      x12, F_X(12)(sp)
    sw      x13, F_X(13)(sp)
    sw      x14, F_X(14)(sp)
    sw      x15, F_X(15)(sp)
    sw      x16, F_X(16)(sp)
    sw      x17, F_X(17)(sp)
    sw      x18, F_X(18)(sp)
    sw      x19, F_X(19)(sp)
    sw      x20, F_X(20)(sp)
    sw      x21, F_X(21)(sp)
    sw      x22, F_X(22)(sp)
    sw      x23, F_X(23)(sp)
    sw      x24, F_X(24)(sp)
    sw      x25, F_X(25)(sp)
    sw      x26, F_X(26)(sp)
    sw      x27, F_X(27)(sp)
    sw      x28, F_X(28)(sp)
    sw      x29, F_X(29)(sp)
    sw      x30, F_X(30)(sp)
    sw      x31, F_X(31)(sp)

    getq    x5, 2                 /* ra */
    sw      x5, F_RA(sp)
    getq    x5, 3                 /* t0 */
    sw      x5, F_X(5)(sp)
    getq    x5, 0                 /* return address */
    sw      x5, F_PC(sp)

    /* IRQ mask of the task (maskirq returns the old mask; the new value
     * does not matter here, the task's mask is set again on the way out) */
    maskirq x5, x0
    sw      x5, F_MASK(sp)
    lw      x5, uxCriticalNesting
    sw      x5, F_CRIT(sp)

    /* pxCurrentTCB->pxTopOfStack = sp */
    lw      x6, pxCurrentTCB
    sw      sp, 0(x6)

    /* handler on the interrupt stack */
    mv      a1, sp                /* frame */
    la      sp, __stack_top
    getq    a0, 1                 /* IRQs */
    call    vPortIrqHandler
    beqz    a0, 1f
    call    vTaskSwitchContext
1:
    lw      x6, pxCurrentTCB
    lw      sp, 0(x6)
    j       prvRestoreContext

vPortStartFirstTask:
    lw      x6, pxCurrentTCB
    lw      sp, 0(x6)

prvRestoreContext:
    lw      x5, F_MASK(sp)
    maskirq x0, x5
    lw      x5, F_CRIT(sp)
    la      x6, uxCriticalNesting
    sw      x5, 0(x6)
    lw      x5, F_PC(sp)
    setq    0, x5                 /* retirq returns to q0 */

    lw      x1,  F_RA(sp)
    lw      x5,  F_X(5)(sp)
    lw      x6,  F_X(6)(sp)
    lw      x7,  F_X(7)(sp)
    lw      x8,  F_X(8)(sp)
    lw      x9,  F_X(9)(sp)
    lw      x10, F_X(10)(sp)
    lw      x11, F_X(11)(sp)
    lw      x12, F_X(12)(sp)
    lw      x13, F_X(13)(sp)
    lw      x14, F_X(14)(sp)
    lw      x15, F_X(15)(sp)
    lw      x16, F_X(16)(sp)
    lw      x17, F_X(17)(sp)
    lw      x18, F_X(18)(sp)
    lw      x19, F_X(19)(sp)
    lw      x20, F_X(20)(sp)
    lw      x21, F_X(21)(sp)
    lw      x22, F_X(22)(sp)
    lw      x23, F_X(23)(sp)
    lw      x24, F_X(24)(sp)
    lw      x25, F_X(25)(sp)
    lw      x26, F_X(26)(sp)
    lw      x27, F_X(27)(sp)
    lw      x28, F_X(28)(sp)
    lw      x29, F_X(29)(sp)
    lw      x30, F_X(30)(sp)
    lw      x31, F_X(31)(sp)
    addi    sp, sp, FRAME_SIZE
    retirq

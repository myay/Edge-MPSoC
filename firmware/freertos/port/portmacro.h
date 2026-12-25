/* ============================================================================
 * FreeRTOS port for PicoRV32 (Edge-MPSoC): types and macros
 *
 * PicoRV32 does not have the standard RISC-V machine-mode interrupts
 * (mstatus, mtvec, CLINT). It has its own scheme: one interrupt entry
 * (PROGADDR_IRQ), q registers, and custom instructions (maskirq, timer,
 * retirq). This port uses:
 *   tick        : built-in timer (IRQ 0), reloaded in the interrupt handler
 *   yield       : ECALL (IRQ 1)
 *   critical    : maskirq with all IRQs masked except ECALL and bus error
 *                 (PicoRV32 stops on an ECALL while IRQ 1 is masked)
 * The IRQ mask and the critical nesting count are part of the task context,
 * so a task that yields inside a critical section gets them back.
 * ========================================================================== */
#ifndef PORTMACRO_H
#define PORTMACRO_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- types ---- */
#define portCHAR          char
#define portFLOAT         float
#define portDOUBLE        double
#define portLONG          long
#define portSHORT         short
#define portSTACK_TYPE    uint32_t
#define portBASE_TYPE     int32_t

typedef portSTACK_TYPE StackType_t;
typedef int32_t        BaseType_t;
typedef uint32_t       UBaseType_t;
typedef uint32_t       TickType_t;

#define portMAX_DELAY              ( TickType_t ) 0xffffffffUL
#define portTICK_TYPE_IS_ATOMIC    1

/* ---- architecture ---- */
#define portSTACK_GROWTH           ( -1 )
#define portTICK_PERIOD_MS         ( ( TickType_t ) 1000 / configTICK_RATE_HZ )
#define portBYTE_ALIGNMENT         16
#define portNOP()                  __asm volatile ( "nop" )
#define portMEMORY_BARRIER()       __asm volatile ( "" ::: "memory" )

/* ---- interrupt mask (PicoRV32 maskirq; bit = 1: IRQ disabled) ---- */
#define portIRQ_MASK_ALL           ( ~( ( 1UL << 1 ) | ( 1UL << 2 ) ) )
#define portIRQ_MASK_NONE          ( 0UL )

static inline void vPortSetIrqMask( uint32_t ulMask )
{
    __asm volatile ( ".insn r 0x0B, 6, 3, x0, %0, x0" : : "r" ( ulMask ) : "memory" );
}

#define portDISABLE_INTERRUPTS()   vPortSetIrqMask( portIRQ_MASK_ALL )
#define portENABLE_INTERRUPTS()    vPortSetIrqMask( portIRQ_MASK_NONE )

/* ---- critical sections ---- */
extern void vPortEnterCritical( void );
extern void vPortExitCritical( void );
#define portENTER_CRITICAL()       vPortEnterCritical()
#define portEXIT_CRITICAL()        vPortExitCritical()

/* In the interrupt handler, PicoRV32 does not take another interrupt
 * (no nesting), so nothing needs to be masked there. */
#define portSET_INTERRUPT_MASK_FROM_ISR()         0
#define portCLEAR_INTERRUPT_MASK_FROM_ISR( x )    ( void ) ( x )

/* ---- yield ---- */
/* from a task: ECALL raises IRQ 1, the interrupt entry switches tasks */
#define portYIELD()                __asm volatile ( "ecall" ::: "memory" )

/* from an interrupt handler: switch when the handler returns */
extern volatile uint32_t ulPortYieldRequired;
#define portEND_SWITCHING_ISR( xSwitchRequired ) \
    do { if( xSwitchRequired ) { ulPortYieldRequired = 1; } } while( 0 )
#define portYIELD_FROM_ISR( x )    portEND_SWITCHING_ISR( x )

/* ---- task functions ---- */
#define portTASK_FUNCTION_PROTO( vFunction, pvParameters )    void vFunction( void * pvParameters )
#define portTASK_FUNCTION( vFunction, pvParameters )          void vFunction( void * pvParameters )

/* ---- application hook for the peripheral interrupts (irq[31:3]) ---- */
extern void vApplicationIrqHandler( uint32_t ulIrqs );

#ifdef __cplusplus
}
#endif

#endif /* PORTMACRO_H */

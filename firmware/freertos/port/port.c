/* ============================================================================
 * FreeRTOS port for PicoRV32 (Edge-MPSoC): C part
 *   pxPortInitialiseStack  first context frame of a new task
 *   xPortStartScheduler    start the tick timer and the first task
 *   vPortIrqHandler        called by the interrupt entry (portASM.S)
 *   vPortEnter/ExitCritical
 * Context frame (portASM.S, 32 words, on the task stack):
 *   [0] pc  [1] ra  [2..28] x5..x31  [29] IRQ mask  [30] critical nesting
 * gp and tp are not saved (gp is constant, tp is not used).
 * ========================================================================== */
#include "FreeRTOS.h"
#include "task.h"

#define portFRAME_WORDS    32
#define portFRAME_PC       0
#define portFRAME_RA       1
#define portFRAME_X( n )   ( 2 + ( n ) - 5 )     /* x5..x31 */
#define portFRAME_MASK     29
#define portFRAME_CRIT     30

#define portIRQ_TIMER      0
#define portIRQ_ECALL      1
#define portIRQ_BUSERROR   2
#define portECALL_INSN     0x00000073UL

/* cycles per tick of the PicoRV32 timer */
#define portTIMER_RELOAD   ( configCPU_CLOCK_HZ / configTICK_RATE_HZ )

/* Before the scheduler starts, the nesting count is not 0: interrupts
 * stay masked even when the kernel leaves a critical section. */
volatile UBaseType_t uxCriticalNesting = 0xaaaaaaaaUL;
volatile uint32_t    ulPortYieldRequired = 0;

extern void vPortStartFirstTask( void );

static void prvTaskExitError( void )
{
    /* a task function must not return */
    configASSERT( 0 );
    portDISABLE_INTERRUPTS();
    for( ; ; )
    {
    }
}

StackType_t * pxPortInitialiseStack( StackType_t * pxTopOfStack,
                                     TaskFunction_t pxCode,
                                     void * pvParameters )
{
    pxTopOfStack -= portFRAME_WORDS;

    for( int i = 0; i < portFRAME_WORDS; i++ )
    {
        pxTopOfStack[ i ] = 0;
    }

    pxTopOfStack[ portFRAME_PC ] = ( StackType_t ) pxCode;
    pxTopOfStack[ portFRAME_RA ] = ( StackType_t ) prvTaskExitError;
    pxTopOfStack[ portFRAME_X( 10 ) ] = ( StackType_t ) pvParameters;   /* a0 */
    pxTopOfStack[ portFRAME_MASK ] = portIRQ_MASK_NONE;
    pxTopOfStack[ portFRAME_CRIT ] = 0;

    return pxTopOfStack;
}

BaseType_t xPortStartScheduler( void )
{
    /* first tick; the handler reloads the timer */
    __asm volatile ( ".insn r 0x0B, 6, 5, x0, %0, x0" : : "r" ( portTIMER_RELOAD ) : "memory" );
    vPortStartFirstTask();     /* does not return */
    return pdFAIL;
}

void vPortEndScheduler( void )
{
    for( ; ; )
    {
    }
}

void vPortEnterCritical( void )
{
    portDISABLE_INTERRUPTS();
    uxCriticalNesting++;
}

void vPortExitCritical( void )
{
    uxCriticalNesting--;
    if( uxCriticalNesting == 0 )
    {
        portENABLE_INTERRUPTS();
    }
}

/* default: a peripheral interrupt without handler is an error */
__attribute__( ( weak ) ) void vApplicationIrqHandler( uint32_t ulIrqs )
{
    ( void ) ulIrqs;
    configASSERT( 0 );
}

/* fatal errors: hook of the application (prints and ends the test) */
extern void vPortFatalError( const char * pcWhat, uint32_t ulPc );

/* Called by the interrupt entry with the IRQs to handle and the context
 * frame of the interrupted task. Returns 1 if the task must switch. */
uint32_t vPortIrqHandler( uint32_t ulIrqs, StackType_t * pxFrame )
{
    uint32_t ulPc = pxFrame[ portFRAME_PC ];

    if( ulIrqs & ( 1UL << portIRQ_BUSERROR ) )
    {
        vPortFatalError( "bus error (misaligned access)", ulPc );
    }

    if( ulIrqs & ( 1UL << portIRQ_ECALL ) )
    {
        /* q0 points after the instruction: an ECALL is a yield, anything
         * else (EBREAK, illegal instruction) is an error */
        if( *( volatile uint32_t * ) ( ulPc - 4 ) != portECALL_INSN )
        {
            vPortFatalError( "EBREAK or illegal instruction", ulPc - 4 );
        }
        ulPortYieldRequired = 1;
    }

    if( ulIrqs & ( 1UL << portIRQ_TIMER ) )
    {
        __asm volatile ( ".insn r 0x0B, 6, 5, x0, %0, x0" : : "r" ( portTIMER_RELOAD ) : "memory" );
        if( xTaskIncrementTick() != pdFALSE )
        {
            ulPortYieldRequired = 1;
        }
    }

    if( ulIrqs & ~0x7UL )
    {
        vApplicationIrqHandler( ulIrqs & ~0x7UL );
    }

    uint32_t ulSwitch = ulPortYieldRequired;
    ulPortYieldRequired = 0;
    return ulSwitch;
}

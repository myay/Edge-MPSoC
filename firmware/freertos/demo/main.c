/* ============================================================================
 * FreeRTOS demo and test on Edge-MPSoC (PicoRV32, simulation)
 *   ticker A, B   : count with vTaskDelay (2 and 3 ticks): the tick and
 *                   the delay lists work
 *   producer/     : 20 values through a queue of length 4: blocking send
 *   consumer        and receive, context switches inside the kernel's
 *                   critical sections
 *   mutex 1, 2    : 50 increments each of a shared counter, with a yield
 *                   while the mutex is held: mutual exclusion
 *   npu           : 3 NPU jobs, the task sleeps until the NPU interrupt
 *                   (task notification from the interrupt handler)
 *   sampler       : 2 sampler transfers, same with the sampler interrupt
 *   checker       : waits until all tasks reported, checks the results,
 *                   prints the stack reserve, ends the simulation
 * Exit code: number of failed checks (0 = pass).
 * ========================================================================== */
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"
#include "semphr.h"
#include "soc.h"
#include "console.h"

#define STACK_WORDS   176
#define PRIO_LOW      1
#define PRIO_MID      2
#define PRIO_HIGH     3

/* bits that the tasks send to the checker when they are finished */
#define DONE_TICKER_A   ( 1u << 0 )
#define DONE_TICKER_B   ( 1u << 1 )
#define DONE_PRODUCER   ( 1u << 2 )
#define DONE_CONSUMER   ( 1u << 3 )
#define DONE_MUTEX_1    ( 1u << 4 )
#define DONE_MUTEX_2    ( 1u << 5 )
#define DONE_NPU        ( 1u << 6 )
#define DONE_SAMPLER    ( 1u << 7 )
#define DONE_ALL        0xFFu

extern uint32_t __dma_start[];

static TaskHandle_t       xChecker, xNpuTask, xDsTask;
static TaskHandle_t       xTasks[ 8 ];
static QueueHandle_t      xQueue;
static SemaphoreHandle_t  xMutex;

static volatile uint32_t  ulTicksA, ulTicksB, ulSum, ulShared;
static volatile uint32_t  ulNpuOk, ulDsOk, ulNpuIrqs, ulDsIrqs;
static volatile int       iFails;

static void prvCheck( const char * pcName, int iOk )
{
    con_printf( "%s %s\n", iOk ? "PASS" : "FAIL", pcName );
    if( !iOk )
    {
        iFails++;
    }
}

static void prvReport( uint32_t ulBit )
{
    xTaskNotify( xChecker, ulBit, eSetBits );
}

/* ---- tickers ---- */
static void vTicker( void * pv )
{
    uint32_t ulPeriod = ( uint32_t ) pv;
    volatile uint32_t * pulCount = ( ulPeriod == 2 ) ? &ulTicksA : &ulTicksB;
    TickType_t xStart = xTaskGetTickCount();

    for( int i = 0; i < 10; i++ )
    {
        vTaskDelay( ulPeriod );
        ( *pulCount )++;
    }

    /* 10 delays of ulPeriod ticks: at least 10 * ulPeriod ticks passed */
    TickType_t xTicks = xTaskGetTickCount() - xStart;
    con_printf( "ticker %u: 10 delays in %u ticks\n", ulPeriod, xTicks );
    if( xTicks < 10 * ulPeriod || xTicks > 10 * ulPeriod + 10 )
    {
        *pulCount = 0;   /* reported as a failure by the checker */
    }
    prvReport( ( ulPeriod == 2 ) ? DONE_TICKER_A : DONE_TICKER_B );
    vTaskDelete( NULL );
}

/* ---- queue ---- */
static void vProducer( void * pv )
{
    ( void ) pv;
    for( uint32_t i = 1; i <= 20; i++ )
    {
        xQueueSend( xQueue, &i, portMAX_DELAY );
    }
    prvReport( DONE_PRODUCER );
    vTaskDelete( NULL );
}

static void vConsumer( void * pv )
{
    ( void ) pv;
    uint32_t v;
    for( int i = 0; i < 20; i++ )
    {
        xQueueReceive( xQueue, &v, portMAX_DELAY );
        ulSum += v;
    }
    prvReport( DONE_CONSUMER );
    vTaskDelete( NULL );
}

/* ---- mutex ---- */
static void vMutexTask( void * pv )
{
    uint32_t ulBit = ( uint32_t ) pv;
    for( int i = 0; i < 50; i++ )
    {
        xSemaphoreTake( xMutex, portMAX_DELAY );
        uint32_t v = ulShared;
        taskYIELD();               /* the other task runs and must block */
        ulShared = v + 1;
        xSemaphoreGive( xMutex );
    }
    prvReport( ulBit );
    vTaskDelete( NULL );
}

/* ---- NPU: sleep until the job-done interrupt ---- */
#define NPU_WORDS 64
static void vNpuTask( void * pv )
{
    ( void ) pv;
    uint32_t * pulSrc = __dma_start;
    uint32_t * pulDst = __dma_start + NPU_WORDS;
    uint32_t ulOk = 0;

    NPU_IRQ_EN = 1;
    for( uint32_t job = 0; job < 3; job++ )
    {
        for( int i = 0; i < NPU_WORDS; i++ )
        {
            pulSrc[ i ] = 0x00010001u * job + ( uint32_t ) i;
            pulDst[ i ] = 0;
        }
        NPU_RDMA_ADDR = ( uint32_t ) pulSrc;
        NPU_RDMA_LEN = NPU_WORDS * 4;
        NPU_RDMA_CTRL = 1;
        NPU_WDMA_ADDR = ( uint32_t ) pulDst;
        NPU_WDMA_LEN = NPU_WORDS * 4;
        NPU_WDMA_CTRL = 1;

        if( ulTaskNotifyTake( pdTRUE, 100 ) == 0 )
        {
            con_printf( "npu: job %u: no interrupt\n", job );
            continue;
        }
        int iGood = 1;
        for( int i = 0; i < NPU_WORDS; i++ )
        {
            iGood &= ( pulDst[ i ] == pulSrc[ i ] + 1 );
        }
        ulOk += iGood;
    }
    NPU_IRQ_EN = 0;
    ulNpuOk = ulOk;
    prvReport( DONE_NPU );
    vTaskDelete( NULL );
}

/* ---- sampler: sleep until the transfer-done interrupt ---- */
#define DS_BEATS 16
static void vSamplerTask( void * pv )
{
    ( void ) pv;
    uint32_t * pulDst = __dma_start + 2 * NPU_WORDS;
    uint32_t ulOk = 0;

    DS_IRQ_EN = 1;
    for( int t = 0; t < 2; t++ )
    {
        for( int i = 0; i < 2 * DS_BEATS; i++ )
        {
            pulDst[ i ] = 0xFFFFFFFFu;
        }
        DS_WDMA_ADDR = ( uint32_t ) pulDst;
        DS_WDMA_LEN = DS_BEATS * 8;
        DS_WDMA_CTRL = 1;

        if( ulTaskNotifyTake( pdTRUE, 100 ) == 0 )
        {
            con_printf( "sampler: transfer %d: no interrupt\n", t );
            continue;
        }
        int iGood = ( DS_WDMA_ERR == 0 );
        for( int i = 0; i < DS_BEATS; i++ )
        {
            iGood &= ( pulDst[ 2 * i ] == ( uint32_t ) ( i + 2 ) ) && ( pulDst[ 2 * i + 1 ] == 0 );
        }
        ulOk += iGood;
    }
    DS_IRQ_EN = 0;
    ulDsOk = ulOk;
    prvReport( DONE_SAMPLER );
    vTaskDelete( NULL );
}

/* peripheral interrupts (called by the port in the interrupt handler) */
void vApplicationIrqHandler( uint32_t ulIrqs )
{
    BaseType_t xWoken = pdFALSE;

    if( ulIrqs & ( 1u << 3 ) )                   /* NPU job done */
    {
        NPU_RDMA_STATUS = NPU_ST_DONE | NPU_ST_ERROR;
        NPU_WDMA_STATUS = NPU_ST_DONE | NPU_ST_ERROR;   /* clears the IRQ */
        ulNpuIrqs++;
        vTaskNotifyGiveFromISR( xNpuTask, &xWoken );
    }
    if( ulIrqs & ( 1u << 4 ) )                   /* sampler done */
    {
        DS_WDMA_STATUS = DS_ST_DONE;                    /* clears the IRQ */
        ulDsIrqs++;
        vTaskNotifyGiveFromISR( xDsTask, &xWoken );
    }
    portYIELD_FROM_ISR( xWoken );
}

/* ---- checker ---- */
static void vChecker( void * pv )
{
    ( void ) pv;
    uint32_t ulDone = 0, ulBits;

    while( ulDone != DONE_ALL )
    {
        if( xTaskNotifyWait( 0, 0xFFFFFFFFu, &ulBits, 2000 ) == pdFALSE )
        {
            con_printf( "checker: timeout, done bits %x\n", ulDone );
            break;
        }
        ulDone |= ulBits;
    }

    prvCheck( "all tasks finished", ulDone == DONE_ALL );
    prvCheck( "ticker A (10 delays of 2 ticks)", ulTicksA == 10 );
    prvCheck( "ticker B (10 delays of 3 ticks)", ulTicksB == 10 );
    prvCheck( "queue: sum 1..20 = 210", ulSum == 210 );
    prvCheck( "mutex: 2 x 50 increments = 100", ulShared == 100 );
    prvCheck( "NPU: 3 jobs by interrupt", ulNpuOk == 3 && ulNpuIrqs == 3 );
    prvCheck( "sampler: 2 transfers by interrupt", ulDsOk == 2 && ulDsIrqs == 2 );

    con_printf( "ticks: %u, free heap: %u bytes, checker stack reserve: %u words\n",
                xTaskGetTickCount(), ( uint32_t ) xPortGetFreeHeapSize(),
                ( uint32_t ) uxTaskGetStackHighWaterMark( NULL ) );
    con_printf( "freertos_demo: %d check(s) failed\n", iFails );
    sim_exit( ( uint32_t ) iFails );
}

/* ---- hooks ---- */
void vAssertCalled( int line )
{
    portDISABLE_INTERRUPTS();
    con_printf( "FreeRTOS assert at line %d\n", line );
    sim_exit( 0xA0 );
}

void vPortFatalError( const char * pcWhat, uint32_t ulPc )
{
    con_printf( "fatal: %s at pc %x\n", pcWhat, ulPc );
    sim_exit( 0xA1 );
}

void vApplicationStackOverflowHook( TaskHandle_t xTask, char * pcName )
{
    ( void ) xTask;
    con_printf( "stack overflow in task %s\n", pcName );
    sim_exit( 0xA2 );
}

void vApplicationMallocFailedHook( void )
{
    con_puts( "malloc failed (configTOTAL_HEAP_SIZE)\n" );
    sim_exit( 0xA3 );
}

static void prvCreate( TaskFunction_t pxFn, const char * pcName, uint32_t ulArg,
                       UBaseType_t uxPrio, TaskHandle_t * pxHandle )
{
    if( xTaskCreate( pxFn, pcName, STACK_WORDS, ( void * ) ulArg, uxPrio, pxHandle ) != pdPASS )
    {
        con_printf( "xTaskCreate(%s) failed\n", pcName );
        sim_exit( 0xA4 );
    }
}

int main( void )
{
    con_puts( "freertos_demo: FreeRTOS " tskKERNEL_VERSION_NUMBER " on PicoRV32\n" );

    xQueue = xQueueCreate( 4, sizeof( uint32_t ) );
    xMutex = xSemaphoreCreateMutex();
    configASSERT( xQueue != NULL && xMutex != NULL );

    prvCreate( vChecker, "checker", 0, PRIO_HIGH, &xChecker );
    prvCreate( vTicker, "tickA", 2, PRIO_MID, &xTasks[ 0 ] );
    prvCreate( vTicker, "tickB", 3, PRIO_MID, &xTasks[ 1 ] );
    prvCreate( vProducer, "prod", 0, PRIO_LOW, &xTasks[ 2 ] );
    prvCreate( vConsumer, "cons", 0, PRIO_MID, &xTasks[ 3 ] );
    prvCreate( vMutexTask, "mutex1", DONE_MUTEX_1, PRIO_LOW, &xTasks[ 4 ] );
    prvCreate( vMutexTask, "mutex2", DONE_MUTEX_2, PRIO_LOW, &xTasks[ 5 ] );
    prvCreate( vNpuTask, "npu", 0, PRIO_MID, &xNpuTask );
    prvCreate( vSamplerTask, "sampler", 0, PRIO_MID, &xDsTask );

    vTaskStartScheduler();

    con_puts( "vTaskStartScheduler returned\n" );
    return 0xA5;
}

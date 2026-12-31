// ============================================================================
// Mailbox between the PicoRV32 (host) and the CV32E40P (worker)
//
// The first CV32_SHARED_SIZE bytes of the DTCM are shared memory: the
// worker's linker script keeps them free (cv32e40p/link.ld.in), the host
// reaches them through the crossbar (TCM slave port).
//   +0x000  cv32_mailbox_t
//   +0x100  CV32_SHARED_X   input vector x (up to CV32_SHARED_N floats)
//   +0x200  CV32_SHARED_Y   input/output vector y
// A job (host):   write the operands, cmd, then ring the worker
//                 (CV32_DB_CV32_SET = 1)
// Its end (worker): state = CV32_DONE, jobs + 1, then ring the host
//                 (CV32_DB_PICO_SET = 1)
// The vectors may also lie in the Data SRAM (the worker reads them through
// its AXI master port).
// ============================================================================
#ifndef CV32_MAILBOX_H
#define CV32_MAILBOX_H

#include <stdint.h>
#include "soc.h"

// worker state
#define CV32_BOOTING  0u   // the host clears it before the start
#define CV32_READY    1u   // after the start: waits for jobs
#define CV32_BUSY     2u
#define CV32_DONE     3u   // the job is done
#define CV32_ERROR    4u   // unexpected trap: cause, epc

// commands
#define CV32_CMD_DOT  1u   // result = sum x[i] * y[i]
#define CV32_CMD_AXPY 2u   // y[i] = a * x[i] + y[i]

typedef struct {
   volatile uint32_t state;   // worker
   volatile uint32_t cmd;     // host
   volatile uint32_t n;       // host: number of elements
   volatile uint32_t x_addr;  // host: address of x
   volatile uint32_t y_addr;  // host: address of y
   volatile float    a;       // host: scalar (AXPY)
   volatile float    result;  // worker: dot product (DOT)
   volatile uint32_t jobs;    // worker: jobs done since the start
   volatile uint32_t cause;   // worker: mcause of an unexpected trap
   volatile uint32_t epc;     // worker: mepc of an unexpected trap
} cv32_mailbox_t;

#define CV32_SHARED_SIZE 0x400u
#define CV32_MAILBOX     ((cv32_mailbox_t *)CV32_DTCM_BASE)
#define CV32_SHARED_X    (CV32_DTCM_BASE + 0x100u)
#define CV32_SHARED_Y    (CV32_DTCM_BASE + 0x200u)
#define CV32_SHARED_N    64u

#endif

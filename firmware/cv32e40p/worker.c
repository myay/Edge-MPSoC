// ============================================================================
// CV32E40P worker: floating-point jobs for the host (PicoRV32)
//   start   state = READY, ring the host
//   loop    sleep until the doorbell (interrupt 16), do the job from the
//           mailbox (common/cv32_mailbox.h), state = DONE, ring the host
// Unexpected traps: state = ERROR with mcause / mepc, ring the host.
// ============================================================================
#include <stdint.h>
#include "soc.h"
#include "console.h"
#include "cv32_mailbox.h"
#include "cv32e40p.h"

static volatile uint32_t job_pending;

// doorbell: clear it and read it back (the clear has reached the register,
// so the interrupt line is low before mret), then note the job
__attribute__((interrupt("machine"))) void cv32_db_isr(void)
{
   CV32_DB_CV32 = 1u;
   (void)CV32_DB_CV32;
   job_pending = 1u;
}

__attribute__((interrupt("machine"))) void cv32_trap(void)
{
   cv32_mailbox_t *mb = CV32_MAILBOX;
   mb->cause = csr_read(mcause);
   mb->epc   = csr_read(mepc);
   mb->state = CV32_ERROR;
   CV32_DB_PICO_SET = 1u;
   for (;;)
      cv32_wfi();
}

static void ring_host(void)
{
   CV32_DB_PICO_SET = 1u;
}

// wait for a job without missing a doorbell between the check and the wfi:
// with mstatus.MIE = 0 the check and the wfi cannot be interrupted, and a
// pending (enabled) interrupt still wakes the wfi; the handler then runs
// when MIE is set again
static void wait_job(void)
{
   for (;;) {
      csr_clear(mstatus, MSTATUS_MIE);
      if (job_pending) {
         csr_set(mstatus, MSTATUS_MIE);
         break;
      }
      cv32_wfi();
      csr_set(mstatus, MSTATUS_MIE);
   }
   job_pending = 0u;
}

static float dot(const volatile float *x, const volatile float *y, uint32_t n)
{
   float s = 0.0f;
   for (uint32_t i = 0; i < n; i++)
      s += x[i] * y[i];
   return s;
}

static void axpy(float a, const volatile float *x, volatile float *y, uint32_t n)
{
   for (uint32_t i = 0; i < n; i++)
      y[i] = a * x[i] + y[i];
}

int main(void)
{
   cv32_mailbox_t *mb = CV32_MAILBOX;

   mb->jobs  = 0u;
   mb->state = CV32_READY;
   csr_write(mie, 1u << CV32_IRQ_DB);
   csr_set(mstatus, MSTATUS_MIE);
   con_printf("cv32 worker: ready\n");
   ring_host();

   for (;;) {
      wait_job();
      mb->state = CV32_BUSY;
      const volatile float *x = (const volatile float *)mb->x_addr;
      volatile float       *y = (volatile float *)mb->y_addr;
      switch (mb->cmd) {
      case CV32_CMD_DOT:  mb->result = dot(x, y, mb->n);  break;
      case CV32_CMD_AXPY: axpy(mb->a, x, y, mb->n);       break;
      default:            con_printf("cv32 worker: unknown command %u\n", mb->cmd); break;
      }
      mb->jobs  = mb->jobs + 1u;
      mb->state = CV32_DONE;
      ring_host();
   }
}

// ============================================================================
// Two-core test (soc.sv Cpu = "BOTH"): the PicoRV32 is the host of the
// CV32E40P worker (cv32e40p/worker.c)
//   1  hold the CV32E40P in reset, copy the worker image into its ITCM
//      through the crossbar, check it
//   2  start it (REG_CTRL.fetch_en), wait for its doorbell (PicoRV32
//      irq 5): state READY
//   3  jobs: DOT with the vectors in the DTCM, AXPY with x in the Data SRAM
//      (the worker reads it through its AXI port), DOT with both vectors in
//      the Data SRAM; the host computes the same in software float and
//      compares bit by bit
//   4  stop it (core_reset = 1: REG_STATUS.in_reset), restart: READY again
// Exit code 0 = pass (number of failed checks otherwise).
// ============================================================================
#include <stdint.h>
#include "soc.h"
#include "console.h"
#include "picorv32.h"
#include "cv32_mailbox.h"

extern const uint32_t cv32_image[], cv32_image_end[];

static int fails;
static volatile uint32_t db_count;   // doorbells from the CV32E40P

static void check(const char *what, int ok)
{
   con_printf("%s: %s\n", ok ? "PASS" : "FAIL", what);
   if (!ok)
      fails++;
}

void irq_handler(uint32_t irqs, uint32_t pc)
{
   if (irqs & (1u << IRQ_CV32)) {
      CV32_DB_PICO = 1u;        // clear (W1C) and read back: irq 5 is low
      (void)CV32_DB_PICO;       // before the interrupt entry returns
      db_count++;
   }
   if (irqs & ~(1u << IRQ_CV32)) {
      con_printf("unexpected IRQ %x at pc %x\n", irqs, pc);
      sim_exit(0xE0);
   }
}

// wait for the next doorbell (with a limit)
static int wait_db(uint32_t seen)
{
   for (uint32_t i = 0; i < 200000u; i++)
      if (db_count != seen)
         return 1;
   return 0;
}

// one job: start it and wait for DONE
static int run_job(uint32_t cmd, uint32_t n, uint32_t x_addr, uint32_t y_addr, float a)
{
   cv32_mailbox_t *mb = CV32_MAILBOX;
   uint32_t seen = db_count;
   mb->cmd    = cmd;
   mb->n      = n;
   mb->x_addr = x_addr;
   mb->y_addr = y_addr;
   mb->a      = a;
   CV32_DB_CV32_SET = 1u;                       // ring the worker
   return wait_db(seen) && mb->state == CV32_DONE;
}

// test vectors: not exactly representable sums, so the rounding counts
static float xv(uint32_t i) { return (float)(i + 1u) * 0.37f; }
static float yv(uint32_t i) { return 1.5f - (float)i * 0.11f; }

static uint32_t bits(float f)
{
   union { float f; uint32_t u; } c = { .f = f };
   return c.u;
}

int main(void)
{
   cv32_mailbox_t *mb = CV32_MAILBOX;
   const uint32_t  n  = 16u;
   volatile float *dx = (volatile float *)CV32_SHARED_X;      // DTCM
   volatile float *dy = (volatile float *)CV32_SHARED_Y;
   volatile float *sx = (volatile float *)(DATA_BASE + 0x6000u);   // Data SRAM
   volatile float *sy = (volatile float *)(DATA_BASE + 0x6100u);
   uint32_t image_words = (uint32_t)(cv32_image_end - cv32_image);

   con_printf("cv32_host_test: worker image %u bytes\n", 4u * image_words);

   // ---- 1: load ----
   CV32_CTRL = CV32_CTRL_CORE_RESET;
   check("CV32E40P held in reset", (CV32_STATUS & CV32_ST_IN_RESET) != 0u);
   volatile uint32_t *itcm = (volatile uint32_t *)CV32_ITCM_BASE;
   for (uint32_t i = 0; i < image_words; i++)
      itcm[i] = cv32_image[i];
   uint32_t bad = 0;
   for (uint32_t i = 0; i < image_words; i++)
      bad += (itcm[i] != cv32_image[i]);
   check("worker image in the ITCM", bad == 0u);
   mb->state = CV32_BOOTING;

   // ---- 2: start ----
   pico_maskirq(~((1u << IRQ_CV32) | (1u << IRQ_ECALL) | (1u << IRQ_BUSERROR)));
   uint32_t seen = db_count;
   CV32_CTRL = CV32_CTRL_FETCH_EN;              // out of reset, start
   check("worker started (doorbell)", wait_db(seen));
   check("worker state READY", mb->state == CV32_READY);

   // ---- 3: jobs ----
   float exp = 0.0f;
   for (uint32_t i = 0; i < n; i++) {
      dx[i] = xv(i);
      dy[i] = yv(i);
      exp  += xv(i) * yv(i);
   }
   check("job 1 DOT (DTCM) done", run_job(CV32_CMD_DOT, n, CV32_SHARED_X, CV32_SHARED_Y, 0.0f));
   con_printf("  dot = %08x, expected %08x\n", bits(mb->result), bits(exp));
   check("job 1 DOT result", bits(mb->result) == bits(exp));

   const float a = -2.75f;
   for (uint32_t i = 0; i < n; i++) {
      sx[i] = xv(i);
      dy[i] = yv(i);
   }
   check("job 2 AXPY (x in the Data SRAM) done", run_job(CV32_CMD_AXPY, n, (uint32_t)sx, CV32_SHARED_Y, a));
   bad = 0;
   for (uint32_t i = 0; i < n; i++)
      bad += (bits(dy[i]) != bits(a * xv(i) + yv(i)));
   check("job 2 AXPY results", bad == 0u);

   exp = 0.0f;
   for (uint32_t i = 0; i < n; i++) {
      sy[i] = yv(i);
      exp  += xv(i) * yv(i);
   }
   check("job 3 DOT (Data SRAM) done", run_job(CV32_CMD_DOT, n, (uint32_t)sx, (uint32_t)sy, 0.0f));
   check("job 3 DOT result", bits(mb->result) == bits(exp));
   check("worker jobs = 3", mb->jobs == 3u);

   // ---- 4: stop, restart ----
   CV32_CTRL = CV32_CTRL_CORE_RESET;
   check("CV32E40P stopped (in reset)", (CV32_STATUS & CV32_ST_IN_RESET) != 0u);
   mb->state = CV32_BOOTING;
   seen = db_count;
   CV32_CTRL = CV32_CTRL_FETCH_EN;
   check("worker restarted (doorbell)", wait_db(seen));
   check("worker READY again, jobs = 0", mb->state == CV32_READY && mb->jobs == 0u);
   check("doorbells: 1 + 3 jobs + 1", db_count == 5u);

   pico_maskirq(IRQ_MASK_ALL);
   con_printf("cv32_host_test: %d check(s) failed\n", fails);
   return fails;
}

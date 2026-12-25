// ============================================================================
// boot_test: bare-metal checks of PicoRV32 in the SoC (before an RTOS)
//   1. startup: .data copied, .bss cleared
//   2. multiply/divide (RV32I: software routines of libgcc)
//   3. byte/halfword/word accesses to the Data SRAM
//   4. CPU writes to all NPU and sampler registers, read back (registers at
//      addresses with bit 2 set use the upper half of the 64-bit bus)
//   5. NPU job by polling: dst = src + 1 per 32-bit word
//   6. data sampler transfer by polling: 64-bit counter 2, 3, ...
//   7. timer interrupt (PicoRV32 timer), 3 times
//   8. ECALL interrupt, returns after the ecall
//   9. NPU interrupt at the end of a job
//  10. data sampler interrupt at the end of a transfer
// Exit code: number of failed checks (0 = pass).
// ============================================================================
#include <stdint.h>
#include "soc.h"
#include "console.h"
#include "picorv32.h"

extern uint32_t __dma_start[];   // DMA buffer area (link.ld)

static volatile uint32_t init_value = 0x12345678u;   // .data
static volatile uint32_t zero_value;                 // .bss
static volatile int   fails;

static void check(const char *name, int ok)
{
   con_printf("%s %s\n", ok ? "PASS" : "FAIL", name);
   if (!ok)
      fails++;
}

// ---- interrupt handler (called by crt0.S) ----
static volatile uint32_t n_timer, n_ecall, n_npu, n_ds;
static volatile uint32_t npu_wst, ds_st;

void irq_handler(uint32_t irqs, uint32_t pc)
{
   (void)pc;
   if (irqs & (1u << IRQ_TIMER)) {
      if (++n_timer < 3)
         pico_timer(2000);            // next timer interrupt
   }
   if (irqs & (1u << IRQ_ECALL))
      n_ecall++;
   if (irqs & (1u << IRQ_BUSERROR)) {
      con_printf("bus error at pc %x\n", pc);
      sim_exit(0xE2);
   }
   if (irqs & (1u << IRQ_NPU)) {
      npu_wst = NPU_WDMA_STATUS;
      NPU_RDMA_STATUS = NPU_ST_DONE | NPU_ST_ERROR;   // write 1 to clear
      NPU_WDMA_STATUS = NPU_ST_DONE | NPU_ST_ERROR;   // clears the interrupt
      n_npu++;
   }
   if (irqs & (1u << IRQ_SAMPLER)) {
      ds_st = DS_WDMA_STATUS;
      DS_WDMA_STATUS = DS_ST_DONE;                    // clears the interrupt
      n_ds++;
   }
}

// ---- NPU and sampler helpers ----
#define NPU_WORDS 64                     // 256 bytes
static uint32_t *const npu_src = __dma_start;
static uint32_t *const npu_dst = __dma_start + NPU_WORDS;
static uint32_t *const ds_dst  = __dma_start + 2 * NPU_WORDS;

static void npu_start(void)
{
   for (int i = 0; i < NPU_WORDS; i++) {
      npu_src[i] = 0x01010101u * (uint32_t)i + 0x100u;
      npu_dst[i] = 0;
   }
   NPU_RDMA_ADDR = (uint32_t)npu_src;
   NPU_RDMA_LEN  = NPU_WORDS * 4;
   NPU_RDMA_CTRL = 1;
   NPU_WDMA_ADDR = (uint32_t)npu_dst;
   NPU_WDMA_LEN  = NPU_WORDS * 4;
   NPU_WDMA_CTRL = 1;
}

static int npu_data_ok(void)
{
   for (int i = 0; i < NPU_WORDS; i++)
      if (npu_dst[i] != npu_src[i] + 1)
         return 0;
   return 1;
}

#define DS_BEATS 8                       // 64 bytes
static void ds_start(void)
{
   for (int i = 0; i < 2 * DS_BEATS; i++)
      ds_dst[i] = 0xFFFFFFFFu;
   DS_WDMA_ADDR = (uint32_t)ds_dst;
   DS_WDMA_LEN  = DS_BEATS * 8;
   DS_WDMA_CTRL = 1;
}

static int ds_data_ok(void)
{
   for (int i = 0; i < DS_BEATS; i++)
      if (ds_dst[2 * i] != (uint32_t)(i + 2) || ds_dst[2 * i + 1] != 0)
         return 0;
   return 1;
}

// wait until flag != 0 or about 'loops' iterations passed
static int wait_flag(volatile uint32_t *flag, uint32_t loops)
{
   while (*flag == 0 && loops--)
      ;
   return *flag != 0;
}

int main(void)
{
   con_puts("boot_test: PicoRV32 in Edge-MPSoC\n");

   // 1. startup
   check("data init", init_value == 0x12345678u);
   check("bss clear", zero_value == 0);

   // 2. multiply / divide
   volatile uint32_t a = 1234567, b = 89;
   check("mul", a * b == 109876463u);
   check("div", a / b == 13871u && a % b == 48u);

   // 3. byte / halfword / word accesses
   volatile uint8_t  *p8  = (volatile uint8_t *)ds_dst;
   volatile uint16_t *p16 = (volatile uint16_t *)ds_dst;
   ds_dst[0] = 0;
   ds_dst[1] = 0;
   p8[0] = 0x11; p8[1] = 0x22; p16[1] = 0x4433; p8[5] = 0x55; p16[3] = 0x7766;
   check("byte/half/word", ds_dst[0] == 0x44332211u && ds_dst[1] == 0x77665500u);

   // 4. register write / read back (0x04, 0x0C, 0x14 are in the upper half)
   NPU_RDMA_ADDR = 0x10000100u;  NPU_RDMA_LEN = 0x12345u;
   NPU_WDMA_ADDR = 0x10000208u;  NPU_WDMA_LEN = 0x0ABCDu;
   NPU_IRQ_EN = 1;
   check("NPU registers", NPU_RDMA_ADDR == 0x10000100u && NPU_RDMA_LEN == 0x12345u &&
                          NPU_WDMA_ADDR == 0x10000208u && NPU_WDMA_LEN == 0x0ABCDu &&
                          NPU_IRQ_EN == 1);
   NPU_IRQ_EN = 0;
   DS_WDMA_ADDR = 0x10000300u;  DS_WDMA_LEN = 0x40u;  DS_IRQ_EN = 1;
   check("sampler registers", DS_WDMA_ADDR == 0x10000300u && DS_WDMA_LEN == 0x40u &&
                              DS_IRQ_EN == 1);
   DS_IRQ_EN = 0;
   check("status idle", NPU_RDMA_STATUS == 0 && NPU_WDMA_STATUS == 0 && DS_WDMA_STATUS == 0);

   // 5. NPU job by polling
   npu_start();
   uint32_t n = 0;
   while (!(NPU_WDMA_STATUS & NPU_ST_DONE) && n < 100000)
      n++;
   uint32_t rst = NPU_RDMA_STATUS, wst = NPU_WDMA_STATUS;
   check("NPU job done (polling)", (wst & NPU_ST_DONE) != 0);
   check("NPU status", rst == NPU_ST_DONE && wst == NPU_ST_DONE);
   check("NPU data", npu_data_ok());
   NPU_RDMA_STATUS = NPU_ST_DONE;
   NPU_WDMA_STATUS = NPU_ST_DONE;   // the W1C register at 0x1C (upper half)
   check("NPU done cleared", NPU_RDMA_STATUS == 0 && NPU_WDMA_STATUS == 0);

   // 6. sampler transfer by polling
   ds_start();
   n = 0;
   while (!(DS_WDMA_STATUS & DS_ST_DONE) && n < 100000)
      n++;
   check("sampler done (polling)", DS_WDMA_STATUS == DS_ST_DONE && DS_WDMA_ERR == 0);
   check("sampler data", ds_data_ok());
   DS_WDMA_STATUS = DS_ST_DONE;     // the W1C register at 0x0C (upper half)
   check("sampler done cleared", DS_WDMA_STATUS == 0);

   // 7. timer interrupt
   pico_maskirq(~((1u << IRQ_TIMER) | (1u << IRQ_ECALL) | (1u << IRQ_BUSERROR)));
   pico_timer(2000);
   n = 0;
   while (n_timer < 3 && n < 100000)
      n++;
   check("timer interrupt x3", n_timer == 3);

   // 8. ECALL interrupt
   __asm__ volatile ("ecall" ::: "memory");
   check("ecall interrupt", n_ecall == 1);

   // 9. NPU interrupt
   pico_maskirq(~((1u << IRQ_NPU) | (1u << IRQ_SAMPLER) | (1u << IRQ_ECALL) | (1u << IRQ_BUSERROR)));
   NPU_IRQ_EN = 1;
   npu_start();
   check("NPU interrupt", wait_flag(&n_npu, 100000) && n_npu == 1);
   check("NPU status in handler", npu_wst == NPU_ST_DONE);
   check("NPU data (interrupt)", npu_data_ok());
   check("NPU done cleared by handler", NPU_WDMA_STATUS == 0);

   // 10. sampler interrupt
   DS_IRQ_EN = 1;
   ds_start();
   check("sampler interrupt", wait_flag(&n_ds, 100000) && n_ds == 1);
   check("sampler status in handler", ds_st == DS_ST_DONE);
   check("sampler data (interrupt)", ds_data_ok());

   pico_maskirq(IRQ_MASK_ALL);
   NPU_IRQ_EN = 0;
   DS_IRQ_EN  = 0;

   con_printf("boot_test: %d check(s) failed\n", fails);
   return fails;
}

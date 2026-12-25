// Default C interrupt handler of bare-metal programs (weak): any interrupt
// is unexpected and ends the simulation with a failure.
#include <stdint.h>
#include "console.h"

__attribute__((weak)) void irq_handler(uint32_t irqs, uint32_t pc)
{
   con_printf("unexpected IRQ %x at pc %x\n", irqs, pc);
   sim_exit(0xE0);
}

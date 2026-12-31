// ============================================================================
// Edge-MPSoC memory map and peripheral registers (for firmware)
//   Exec SRAM   0x0000_0000  code (loaded from the init file / via SPI)
//   Data SRAM   0x1000_0000  data, heap, stacks, DMA buffers
//   NPU         0x4000_0000  npu_wrapper_regs.rdl
//   Sampler     0x4001_0000  data_sampler_wrapper_regs.rdl
//   Sim console 0x2000_0000  simulation only (cpu_picorv32_axi.sv)
// Sizes: modules/soc_top/soc.sv (MemDepth x 8 bytes).
// ============================================================================
#ifndef SOC_H
#define SOC_H

#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))

// ---- memories ----
#define EXEC_BASE   0x00000000u
#define DATA_BASE   0x10000000u

// ---- NPU (npu_wrapper_regs.rdl) ----
#define NPU_BASE         0x40000000u
#define NPU_RDMA_ADDR    REG32(NPU_BASE + 0x00)
#define NPU_RDMA_LEN     REG32(NPU_BASE + 0x04)
#define NPU_RDMA_CTRL    REG32(NPU_BASE + 0x08)
#define NPU_WDMA_ADDR    REG32(NPU_BASE + 0x0C)
#define NPU_WDMA_LEN     REG32(NPU_BASE + 0x10)
#define NPU_WDMA_CTRL    REG32(NPU_BASE + 0x14)
#define NPU_RDMA_STATUS  REG32(NPU_BASE + 0x18)
#define NPU_WDMA_STATUS  REG32(NPU_BASE + 0x1C)
#define NPU_IRQ_EN       REG32(NPU_BASE + 0x20)

// REG_RDMA_STATUS / REG_WDMA_STATUS fields
#define NPU_ST_BUSY      (1u << 0)
#define NPU_ST_DONE      (1u << 1)
#define NPU_ST_ERROR     (1u << 2)
#define NPU_ST_CODE(st)  (((st) >> 4) & 0xFu)

// ---- data sampler (data_sampler_wrapper_regs.rdl) ----
#define DS_BASE          0x40010000u
#define DS_WDMA_ADDR     REG32(DS_BASE + 0x00)
#define DS_WDMA_LEN      REG32(DS_BASE + 0x04)
#define DS_WDMA_CTRL     REG32(DS_BASE + 0x08)
#define DS_WDMA_STATUS   REG32(DS_BASE + 0x0C)
#define DS_WDMA_ERR      REG32(DS_BASE + 0x10)
#define DS_IRQ_EN        REG32(DS_BASE + 0x14)

#define DS_ST_BUSY       (1u << 0)
#define DS_ST_DONE       (1u << 1)

// ---- simulation console (cpu_picorv32_axi.sv, simulation only) ----
// CV32E40P (soc.sv Cpu = "CV32E40P" or "BOTH"): its TCMs (also reachable
// through the crossbar) and its control registers (cv32e40p_ctrl_regs.rdl)
#define CV32_ITCM_BASE   0x30000000u
#define CV32_ITCM_SIZE   0x00010000u
#define CV32_DTCM_BASE   0x30100000u
#define CV32_DTCM_SIZE   0x00010000u
#define CV32_CTRL_BASE   0x40020000u
#define CV32_CTRL        REG32(CV32_CTRL_BASE + 0x00)
#define CV32_STATUS      REG32(CV32_CTRL_BASE + 0x04)
#define CV32_DB_CV32     REG32(CV32_CTRL_BASE + 0x08)   // doorbell to the CV32E40P (W1C)
#define CV32_DB_CV32_SET REG32(CV32_CTRL_BASE + 0x0C)   // write 1: ring it
#define CV32_DB_PICO     REG32(CV32_CTRL_BASE + 0x10)   // doorbell to the PicoRV32 (W1C)
#define CV32_DB_PICO_SET REG32(CV32_CTRL_BASE + 0x14)   // write 1: ring it
// REG_CTRL / REG_STATUS fields
#define CV32_CTRL_FETCH_EN   (1u << 0)
#define CV32_CTRL_CORE_RESET (1u << 1)
#define CV32_ST_IN_RESET     (1u << 0)
#define CV32_ST_SLEEP        (1u << 1)

#define SIM_CONSOLE      REG32(0x20000000u)
#define SIM_EXIT         REG32(0x20000004u)

// clock of the simulation testbenches (10 ns period)
#define SOC_CLOCK_HZ     100000000u

#endif

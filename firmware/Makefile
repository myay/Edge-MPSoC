# ============================================================================
# Firmware for PicoRV32 in Edge-MPSoC
#   make            build all programs into build/<name>.hex
#   make boot_test  bare-metal checks (startup, registers, DMAs, interrupts)
#   make freertos_demo
#   make cv32_worker     CV32E40P worker: build/cv32_worker.bin (its ITCM image)
#   make cv32_host_test  two cores (Cpu = "BOTH"): the PicoRV32 loads and
#                   starts the CV32E40P worker (cv32e40p/worker.c) and sends
#                   it floating-point jobs
# The .hex files hold one 64-bit word per line for $readmemh of the Exec
# SRAM model; the testbenches load them with +FIRMWARE=<file>.
# Toolchain: CROSS=riscv-none-elf- (xPack) or CROSS=riscv64-unknown-elf-
# ============================================================================
CROSS   ?= riscv-none-elf-
CC      := $(CROSS)gcc
OBJCOPY := $(CROSS)objcopy
SIZE    := $(CROSS)size
PYTHON  ?= python3

# memory sizes: must match MemDepth x 8 bytes in modules/soc_top/soc.sv
# 32 KiB Exec SRAM, 32 KiB Data SRAM
EXEC_SIZE  ?= 0x8000
DATA_SIZE  ?= 0x8000
# main stack (with FreeRTOS: the interrupt stack), DMA buffers at the end
STACK_SIZE ?= 0x400
DMA_SIZE   ?= 0x800

BUILD   := build
COMMON  := common
RTOS    := ../deps/FreeRTOS-Kernel

ARCH    := -march=rv32i -mabi=ilp32
CFLAGS  := $(ARCH) -Os -g -ffreestanding -fno-builtin -ffunction-sections -fdata-sections \
           -Wall -Wextra -Wno-unused-parameter -I$(COMMON) -I$(COMMON)/libc
LDFLAGS  = $(ARCH) -nostdlib -nostartfiles -Wl,--gc-sections -Wl,-T,$(BUILD)/link.ld \
           -Wl,-Map,$@.map
LIBS    := -lgcc

COMMON_SRC := $(COMMON)/crt0.S $(COMMON)/console.c $(COMMON)/libc_min.c $(COMMON)/irq_default.c

# ---- CV32E40P (runs from its ITCM/DTCM, 64 KiB each, cpu_cv32e40p_axi.sv) ----
# RV32IMC + single-precision floats in the integer registers (Zfinx); no
# fused multiply-add from separate * and + (the host checks bit by bit)
CV32_ARCH   := -march=rv32imc_zfinx_zicsr -mabi=ilp32
CV32_CFLAGS := $(CV32_ARCH) -Os -g -ffreestanding -fno-builtin -ffunction-sections -fdata-sections \
               -ffp-contract=off -Wall -Wextra -Wno-unused-parameter -I$(COMMON) -I$(COMMON)/libc -Icv32e40p
CV32_LDFLAGS = $(CV32_ARCH) -nostdlib -nostartfiles -Wl,--gc-sections -Wl,-T,$(BUILD)/cv32_link.ld \
               -Wl,-Map,$@.map
ITCM_SIZE   ?= 0x10000
DTCM_SIZE   ?= 0x10000
CV32_STACK  ?= 0x800
# shared memory with the host at the DTCM base (common/cv32_mailbox.h)
SHARED_SIZE := 0x400

CV32_WORKER_SRC := cv32e40p/crt0.S $(COMMON)/console.c $(COMMON)/libc_min.c cv32e40p/worker.c

# ---- programs ----
BOOT_SRC := $(COMMON_SRC) tests/boot_test.c

RTOS_INC := -Ifreertos/demo -Ifreertos/port -I$(RTOS)/include
RTOS_SRC := $(COMMON_SRC) freertos/port/port.c freertos/port/portASM.S \
            $(RTOS)/tasks.c $(RTOS)/list.c $(RTOS)/queue.c \
            $(RTOS)/portable/MemMang/heap_4.c freertos/demo/main.c

# PicoRV32 host of the CV32E40P worker: the worker image is in .rodata
HOST_SRC := $(COMMON_SRC) tests/cv32_host_test.c cv32e40p/image.S

PROGRAMS := boot_test freertos_demo cv32_host_test

all: $(PROGRAMS:%=$(BUILD)/%.hex) $(BUILD)/cv32_worker.bin

boot_test: $(BUILD)/boot_test.hex
freertos_demo: $(BUILD)/freertos_demo.hex
cv32_worker: $(BUILD)/cv32_worker.bin
cv32_host_test: $(BUILD)/cv32_host_test.hex

$(BUILD)/link.ld: $(COMMON)/link.ld.in Makefile | $(BUILD)
	$(CC) -E -P -x c -DEXEC_SIZE=$(EXEC_SIZE) -DDATA_SIZE=$(DATA_SIZE) \
	      -DSTACK_SIZE=$(STACK_SIZE) -DDMA_SIZE=$(DMA_SIZE) $< -o $@

$(BUILD)/boot_test.elf: $(BOOT_SRC) $(BUILD)/link.ld
	$(CC) $(CFLAGS) $(LDFLAGS) $(BOOT_SRC) $(LIBS) -o $@

$(BUILD)/freertos_demo.elf: $(RTOS_SRC) $(BUILD)/link.ld $(wildcard freertos/*/*.h)
	$(CC) $(CFLAGS) $(RTOS_INC) $(LDFLAGS) $(RTOS_SRC) $(LIBS) -o $@

$(BUILD)/cv32_link.ld: cv32e40p/link.ld.in Makefile | $(BUILD)
	$(CC) -E -P -x c -DITCM_SIZE=$(ITCM_SIZE) -DDTCM_SIZE=$(DTCM_SIZE) \
	      -DSHARED_SIZE=$(SHARED_SIZE) -DSTACK_SIZE=$(CV32_STACK) $< -o $@

$(BUILD)/cv32_worker.elf: $(CV32_WORKER_SRC) $(BUILD)/cv32_link.ld $(COMMON)/cv32_mailbox.h cv32e40p/cv32e40p.h
	$(CC) $(CV32_CFLAGS) $(CV32_LDFLAGS) $(CV32_WORKER_SRC) $(LIBS) -o $@
	@$(SIZE) $@

$(BUILD)/cv32_worker.bin: $(BUILD)/cv32_worker.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/cv32_host_test.elf: $(HOST_SRC) $(BUILD)/link.ld $(BUILD)/cv32_worker.bin $(COMMON)/cv32_mailbox.h
	$(CC) $(CFLAGS) $(LDFLAGS) -DCV32_IMAGE='"$(BUILD)/cv32_worker.bin"' $(HOST_SRC) $(LIBS) -o $@

$(BUILD)/%.hex: $(BUILD)/%.elf scripts/bin2hex64.py
	$(OBJCOPY) -O binary $< $(BUILD)/$*.bin
	$(PYTHON) scripts/bin2hex64.py $(BUILD)/$*.bin $@ $(EXEC_SIZE)
	@$(SIZE) $<

$(BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD)

.PHONY: all clean $(PROGRAMS) cv32_worker

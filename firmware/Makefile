# ============================================================================
# Firmware for PicoRV32 in Edge-MPSoC
#   make            build all programs into build/<name>.hex
#   make boot_test  bare-metal checks (startup, registers, DMAs, interrupts)
#   make freertos_demo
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

# ---- programs ----
BOOT_SRC := $(COMMON_SRC) tests/boot_test.c

RTOS_INC := -Ifreertos/demo -Ifreertos/port -I$(RTOS)/include
RTOS_SRC := $(COMMON_SRC) freertos/port/port.c freertos/port/portASM.S \
            $(RTOS)/tasks.c $(RTOS)/list.c $(RTOS)/queue.c \
            $(RTOS)/portable/MemMang/heap_4.c freertos/demo/main.c

PROGRAMS := boot_test freertos_demo

all: $(PROGRAMS:%=$(BUILD)/%.hex)

boot_test: $(BUILD)/boot_test.hex
freertos_demo: $(BUILD)/freertos_demo.hex

$(BUILD)/link.ld: $(COMMON)/link.ld.in Makefile | $(BUILD)
	$(CC) -E -P -x c -DEXEC_SIZE=$(EXEC_SIZE) -DDATA_SIZE=$(DATA_SIZE) \
	      -DSTACK_SIZE=$(STACK_SIZE) -DDMA_SIZE=$(DMA_SIZE) $< -o $@

$(BUILD)/boot_test.elf: $(BOOT_SRC) $(BUILD)/link.ld
	$(CC) $(CFLAGS) $(LDFLAGS) $(BOOT_SRC) $(LIBS) -o $@

$(BUILD)/freertos_demo.elf: $(RTOS_SRC) $(BUILD)/link.ld $(wildcard freertos/*/*.h)
	$(CC) $(CFLAGS) $(RTOS_INC) $(LDFLAGS) $(RTOS_SRC) $(LIBS) -o $@

$(BUILD)/%.hex: $(BUILD)/%.elf scripts/bin2hex64.py
	$(OBJCOPY) -O binary $< $(BUILD)/$*.bin
	$(PYTHON) scripts/bin2hex64.py $(BUILD)/$*.bin $@ $(EXEC_SIZE)
	@$(SIZE) $<

$(BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD)

.PHONY: all clean $(PROGRAMS)

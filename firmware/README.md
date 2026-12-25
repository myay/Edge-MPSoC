# Firmware for PicoRV32 (bare metal and FreeRTOS)

Programs that run on the PicoRV32 of the SoC, and the tests that run them in
simulation:

| Program | What it checks |
| --- | --- |
| `boot_test` | bare metal: startup code, multiply/divide (software routines, RV32I), byte/halfword/word accesses, CPU access to all NPU and sampler registers, an NPU job and a sampler transfer by polling, and the four interrupt sources (timer, ECALL, NPU, sampler) |
| `freertos_demo` | FreeRTOS V11.1.0: tasks with delays, a queue (producer/consumer), a mutex under contention, an NPU task and a sampler task that sleep until their interrupt, a checker task that ends the simulation |

Both print `PASS`/`FAIL` lines and end with an exit code (0 = pass).

## Quick start

```bash
# toolchain: any RISC-V GCC with rv32i/ilp32 libraries, e.g. the xPack build
#   https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases
make -C firmware                                    # CROSS=riscv-none-elf- (default)
make -C firmware CROSS=riscv64-unknown-elf-         # or another prefix

# directed firmware testbench (verification/firmware/soc_fw_tb.sv)
./run_soc_tb.sh fw +FIRMWARE=firmware/build/boot_test.hex
./run_soc_tb.sh fw +FIRMWARE=firmware/build/freertos_demo.hex

# the same in UVM (fw_test); the regression runs both automatically
./run_soc_tb.sh uvm +UVM_TESTNAME=fw_test +FIRMWARE=firmware/build/freertos_demo.hex
```

A passing run ends with

```text
[FW] freertos_demo: 0 check(s) failed
[FW] exit code 0 at 20694835000
>>>[FW_TB] PASS: firmware/build/freertos_demo.hex (2069476 cycles)
```

`boot_test` takes about 88 000 cycles (1 s of simulation), `freertos_demo`
about 2.1 million cycles (30 s).

## Directory

| Path | Content |
| --- | --- |
| `Makefile` | builds `build/<program>.elf/.bin/.hex` (and a `.map`) |
| `common/crt0.S` | reset and interrupt vectors, startup (stack, `.data`, `.bss`), default interrupt entry for bare metal |
| `common/link.ld.in` | linker script (sizes from the Makefile) |
| `common/soc.h` | memory map and register addresses |
| `common/picorv32.h`, `picorv32_asm.h` | the PicoRV32 custom instructions (`maskirq`, `timer`, `getq`, `setq`, `retirq`) |
| `common/console.c` | `con_printf`, `sim_exit` (simulation console) |
| `common/libc_min.c` | `memset`, `memcpy`, ... (no C library) |
| `tests/boot_test.c` | bare-metal test |
| `freertos/port/` | the FreeRTOS port for PicoRV32 (`portmacro.h`, `port.c`, `portASM.S`) |
| `freertos/demo/` | `FreeRTOSConfig.h` and the demo (`main.c`) |
| `scripts/bin2hex64.py` | binary image → `$readmemh` file with 64-bit words |
| `../deps/FreeRTOS-Kernel` | FreeRTOS kernel (git submodule, MIT license, tag V11.1.0) |

## Memory map

| Address | Size | Use |
| --- | --- | --- |
| `0x0000_0000` | 16 KiB | Exec SRAM: vectors (`0x00` reset, `0x10` interrupt), code, constants, initial values of `.data` |
| `0x1000_0000` | 16 KiB | Data SRAM: `.data`, `.bss` (with the FreeRTOS heap), main stack (1 KiB, with FreeRTOS the interrupt stack), DMA buffers (last 2 KiB, `__dma_start`) |
| `0x2000_0000` | 4 B | simulation console: one character per write |
| `0x2000_0004` | 4 B | simulation exit code |
| `0x4000_0000` | | NPU registers |
| `0x4001_0000` | | data sampler registers |

The sizes must match `ExecMemDepth`/`DataMemDepth` in `modules/soc_top/soc.sv`
(words of 8 bytes) and `EXEC_SIZE`/`DATA_SIZE` in the Makefile.

The console addresses are not mapped in the crossbar: in hardware a write
there gets a DECERR, which PicoRV32 ignores. In simulation,
`cpu_picorv32_axi.sv` watches these writes and prints lines as `[FW] ...`.

## Interrupts

| IRQ | Source | Note |
| --- | --- | --- |
| 0 | PicoRV32 timer | `timer` instruction: counts down every cycle, IRQ at 0 |
| 1 | ECALL, EBREAK, illegal instruction | **never mask**: PicoRV32 stops (trap) on an ECALL while IRQ 1 is masked |
| 2 | bus error (misaligned access) | never mask, same reason |
| 3 | NPU job done | `REG_WDMA_STATUS.done && REG_IRQ_EN.done` (level) |
| 4 | data sampler done | `REG_WDMA_STATUS.done && REG_IRQ_EN.done` (level) |

On an interrupt, PicoRV32 jumps to `0x10` with the return address in `q0` and
the interrupts to handle in `q1`. It takes no other interrupt until `retirq`.
The handler clears `done` (write 1), which also clears the interrupt line.

## The FreeRTOS port, step by step

PicoRV32 does not implement the standard RISC-V interrupt registers
(`mstatus`, `mtvec`, CLINT timer). So the official RISC-V port of FreeRTOS
does not work; `freertos/port/` is a small port for the PicoRV32 scheme:

1. **Tick:** the built-in timer. `xPortStartScheduler` loads it with
   `configCPU_CLOCK_HZ / configTICK_RATE_HZ` cycles (50 000 = 2 kHz); the
   interrupt handler reloads it and calls `xTaskIncrementTick()`.
2. **Yield:** `portYIELD()` is an `ecall`, which raises IRQ 1. The handler
   checks that the instruction really was an `ecall`.
3. **Critical sections:** `maskirq` masks all IRQs except 1 and 2. The
   kernel yields inside critical sections (e.g. a blocking queue send), so
   IRQ 1 must stay open.
4. **Context switch** (`portASM.S`), on every interrupt:
   - save `ra`, `x5`–`x31`, the return address, the IRQ mask and the
     critical nesting count in a frame of 32 words on the task's stack;
   - store the stack pointer in the task's TCB;
   - switch to the interrupt stack (the old main stack);
   - call `vPortIrqHandler`, and `vTaskSwitchContext()` if a switch is due;
   - restore the frame of the (maybe new) task, `retirq`.

   The IRQ mask and the nesting count are part of the frame, so a task that
   yields inside a critical section gets them back when it runs again.
   `gp` and `tp` are not saved: `gp` is constant, `tp` is not used.
5. **Interrupts of the peripherals** (IRQ 3, 4) go to the application:
   `vApplicationIrqHandler(irqs)`. It may call `...FromISR` functions and
   `portYIELD_FROM_ISR`; the switch happens when the handler returns.
6. **First task:** `vPortStartFirstTask` restores the first frame and jumps
   there with `retirq`.

## Adding a program

Add a rule in the Makefile like `boot_test` (sources = `$(COMMON_SRC)` plus
your files), build, and run it with `+FIRMWARE=firmware/build/<name>.hex`.
`main()` returns the exit code; a FreeRTOS program ends with `sim_exit()`.

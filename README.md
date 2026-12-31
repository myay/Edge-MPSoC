Edge-MPSoC: Open-source SoC framework for edge AI, covering RTL design, simulation, UVM verification, firmware toolchains, register-map generation, and ASIC and FPGA reference flows.
---

![SoC block diagram](docs/soc_block_diagram_updated.png)

---

## Directory Overview

* **`app/`**: Contains application source files (`start.s`) and the linker script (`sections.lds`). These are compiled into executable binaries for SRAM.
* **`firmware/`**: Firmware for PicoRV32 with tests: a bare-metal boot test and a FreeRTOS port with a demo ([firmware README](firmware/)).
* **`include/`**: Contains global SystemVerilog header files (e.g., `typedef.svh`).
* **`modules/`**: Contains RTL designs (CPU, interconnects, wrappers, generated registers) and memory models (SRAM).
* **`deps/`**: External dependencies as git submodules ([axi](https://github.com/pulp-platform/axi), [common_cells](https://github.com/pulp-platform/common_cells), [FreeRTOS-Kernel](https://github.com/FreeRTOS/FreeRTOS-Kernel)), pinned to tested commits.
* **`verification/`**: UVM testbench, environment and agents ([UVM README](verification/uvm/)).
* **`fpga/`**: Vivado synthesis/implementation flow, filelists and timing constraints ([FPGA README](fpga/boards/test/)).
* **`asic/`**: Open-source ASIC flow for the IHP SG13G2 130 nm PDK (Yosys, OpenSTA, OpenROAD), filelists and SRAM blackboxes ([ASIC README](asic/ihp130/)).

---

## Prerequisites & Setup

Ensure the following tools and toolchains are installed on your system:

* [Verilator](https://www.veripool.org/verilator/) – Verilog/SystemVerilog simulator (v5.020, v5.026, and v5.052 have been confirmed to work with this repo)
* [Surfer](https://surfer-project.org/) – Waveform viewer
* [PeakRDL](https://github.com/SystemRDL/PeakRDL) – SystemRDL toolchain for register generation
* [RISC-V GCC Toolchain](https://github.com/riscv-collab/riscv-gnu-toolchain) – Cross-compiler toolchain for RISC-V target architectures (needs the `rv32i`/`ilp32` libraries; the prebuilt [xPack GCC](https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases) 14.3 has been confirmed to work, see the [firmware README](firmware/))
* [liblz4](https://packages.debian.org/sid/liblz4-dev) – Compression library, install with `sudo apt-get install liblz4-dev`

### Getting the Sources

The external dependencies (`axi`, `common_cells`, `FreeRTOS-Kernel`) are included as git submodules in `deps/` and pinned to tested commits. Clone with:

```bash
git clone --recursive https://github.com/myay/Edge-MPSoC.git
```

If you already cloned without `--recursive`, initialize the submodules:

```bash
git submodule update --init
```

> **Note:** Empty `deps/` folders or "file not found" errors during simulation mean the submodules were not initialized.

### Memory Initialization

Update the location of data and exec SRAM init files (.Initfile) in `modules/soc_top/soc.sv` (firmware compilation steps are below) and for the data ram init file run `gen_mem.sh 1024` in `modules/sram_node`.

The firmware tests do not need the init file of the Exec SRAM: the testbenches load a program with `+FIRMWARE=<file.hex>` during reset.

### Memory map and interrupts

| Address | Size | Target |
| --- | --- | --- |
| `0x0000_0000` | 32 KiB | Exec SRAM (`ExecMemDepth` = 4096 words of 8 bytes in `soc.sv`) |
| `0x1000_0000` | 32 KiB | Data SRAM (`DataMemDepth` = 4096) |
| `0x4000_0000` | 64 KiB | NPU registers |
| `0x4001_0000` | 64 KiB | data sampler registers |
| `0x3000_0000` | 64 KiB | CV32E40P ITCM (only with `Cpu` = `"CV32E40P"` or `"BOTH"`) |
| `0x3010_0000` | 64 KiB | CV32E40P DTCM (same) |
| `0x4002_0000` | 64 KiB | CV32E40P control registers (same) |

CPU option (`soc.sv` parameter `Cpu`): `"PICORV32"` (default, the SoC as
above without the CV32E40P rows), `"CV32E40P"` (the CV32E40P with FPU
instead of the PicoRV32) or `"BOTH"` (PicoRV32 as host, CV32E40P as
floating-point worker). The CV32E40P (`modules/cv32e40p/cpu_cv32e40p_axi.sv`)
runs from its own ITCM/DTCM; the other masters (PicoRV32, SPI, BFM) reach
them through the crossbar, e.g. to load its program. It stays stopped after
the reset until `REG_CTRL.fetch_en` = 1.

The SRAM windows of the crossbar have exactly the size of the SRAM: an access
behind the end gets a DECERR (before, the 64 KiB window wrapped around in the
8 KiB SRAM). The NPU and sampler DMAs reach only the Data SRAM.

PicoRV32 interrupts (`modules/picorv32/cpu_picorv32_axi.sv`, PicoRV32 IRQ
scheme with entry at `0x10`): 0 timer, 1 ECALL/EBREAK/illegal instruction,
2 bus error, 3 NPU job done, 4 data sampler done, 5 CV32E40P doorbell
(`Cpu` = `"BOTH"` only). IRQ 3 and 4 are high while `done` is set and
enabled in `REG_IRQ_EN`; clearing `done` clears them. IRQ 5 is high while
`REG_DB_PICO.pending` = 1.

CV32E40P interrupts (vectored, `mtvec` = `0x3000_0000`): 11 machine external
(NPU or sampler, `Cpu` = `"CV32E40P"` only), 16 doorbell
(`REG_DB_CV32.pending`). Its boot address is `0x3000_0080`, after the
vector table.

---

## Register Map Generation (PeakRDL)

Use PeakRDL to generate register documentation and AXI4-Lite regblock RTL from SystemRDL specifications:

```bash
# Generate HTML documentation
peakrdl html data_sampler_wrapper_regs.rdl -o ./docs/register_map/

# Generate AXI4-Lite register block RTL
peakrdl regblock data_sampler_wrapper_regs.rdl -o generated/ --cpuif axi4-lite-flat
```

### NPU registers (base `0x4000_0000`, `npu_wrapper_regs.rdl`)

| Offset | Register | Access | Description |
| --- | --- | --- | --- |
| `0x00` | `REG_RDMA_ADDR` | RW | read DMA source address (8-byte aligned) |
| `0x04` | `REG_RDMA_LEN` | RW | read DMA length in bytes |
| `0x08` | `REG_RDMA_CTRL` | W | write 1: start the read DMA |
| `0x0C` | `REG_WDMA_ADDR` | RW | write DMA destination address (8-byte aligned) |
| `0x10` | `REG_WDMA_LEN` | RW | write DMA length in bytes |
| `0x14` | `REG_WDMA_CTRL` | W | write 1: start the write DMA |
| `0x18` | `REG_RDMA_STATUS` | R / W1C | read DMA status (fields below) |
| `0x1C` | `REG_WDMA_STATUS` | R / W1C | write DMA status (fields below) |
| `0x20` | `REG_IRQ_EN` | RW | bit 0 `done`: interrupt (IRQ 3) while `REG_WDMA_STATUS.done` = 1 |

Both status registers have the same fields:

| Bits | Field | Access | Description |
| --- | --- | --- | --- |
| 0 | `busy` | R | a started transfer of this DMA has not finished |
| 1 | `done` | R / W1C | the transfer has finished (read DMA: last data beat delivered to the NPU; write DMA: output in memory, all write responses received); also cleared by the next start of this DMA |
| 2 | `error` | R / W1C | a transfer finished with an error (sticky) |
| 7:4 | `err_code` | R | error code of the last transfer (0: none; read DMA 4/5: SLVERR/DECERR; write DMA 6/7: SLVERR/DECERR) |

A job: program and start both DMAs, poll `REG_WDMA_STATUS` until `done` = 1
(the output is in memory), check `error` in both status registers, then write
`0x6` to both to clear `done` and `error`. Start a DMA again only when its
`busy` = 0.

### Data sampler registers (base `0x4001_0000`, `data_sampler_wrapper_regs.rdl`)

| Offset | Register | Access | Description |
| --- | --- | --- | --- |
| `0x00` | `REG_WDMA_ADDR` | RW | destination address of the samples (8-byte aligned) |
| `0x04` | `REG_WDMA_LEN` | RW | transfer length in bytes (at least 8) |
| `0x08` | `REG_WDMA_CTRL` | W | write 1: launch the transfer |
| `0x0C` | `REG_WDMA_STATUS` | R / W1C | bit 0 `busy`: a launched transfer has not finished; bit 1 `done` (W1C): the samples are in memory (all write responses received), also cleared by the next launch |
| `0x10` | `REG_WDMA_ERR` | R | error code of the last transfer (0: none, 6/7: write SLVERR/DECERR), cleared by the next launch |
| `0x14` | `REG_IRQ_EN` | RW | bit 0 `done`: interrupt (IRQ 4) while `REG_WDMA_STATUS.done` = 1 |

A transfer: launch, poll `REG_WDMA_STATUS` until `done` = 1, read
`REG_WDMA_ERR`, then write `0x2` to clear `done`. Launch again only when
`busy` = 0.

### CV32E40P control registers (base `0x4002_0000`, `modules/cv32e40p/regs/cv32e40p_ctrl_regs.rdl`)

| Offset | Register | Access | Description |
| --- | --- | --- | --- |
| `0x00` | `REG_CTRL` | RW | bit 0 `fetch_en`: start the core at the boot address; bit 1 `core_reset`: hold the core in reset |
| `0x04` | `REG_STATUS` | R | bit 0 `in_reset`; bit 1 `sleep` (`wfi`) |
| `0x08` | `REG_DB_CV32` | R / W1C | bit 0 `pending`: doorbell to the CV32E40P (its interrupt 16) |
| `0x0C` | `REG_DB_CV32_SET` | W | write 1: ring the CV32E40P doorbell |
| `0x10` | `REG_DB_PICO` | R / W1C | bit 0 `pending`: doorbell to the PicoRV32 (its IRQ 5) |
| `0x14` | `REG_DB_PICO_SET` | W | write 1: ring the PicoRV32 doorbell |

Start: write the program into the ITCM, then `REG_CTRL` = `0x1`. The core
cannot be stopped with `fetch_en` = 0 (CV32E40P): stop with
`REG_CTRL` = `0x2`, restart with `0x1`. The release of `core_reset` waits
until no AXI access of the core is open. Doorbells: the sender writes the
data (e.g. into the DTCM), then rings; the receiver clears `pending` (write
1) and reads the data. A set and a clear in the same cycle: the set wins.
Only the core is reset by `core_reset`: the TCMs keep their contents.

---

## Firmware Compilation

The firmware tests (bare-metal boot test, FreeRTOS demo) have their own
Makefile, see the [firmware README](firmware/):

```bash
make -C firmware                                          # build/<name>.hex
./run_soc_tb.sh fw +FIRMWARE=firmware/build/freertos_demo.hex
```

The steps below compile the small example in `app/`.

### 1. Assemble & Link ELF

Compile `start.s` into a RISC-V ELF binary using `sections.lds`:

* **With Standard Libraries:**
  ```bash
  riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -ffreestanding -nostartfiles -T sections.lds start.s -o firmware.elf
  ```

* **Without Standard Libraries:**
  ```bash
  riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -ffreestanding -nostartfiles -nostdlib -T sections.lds start.s -o firmware.elf
  ```
  
* **Or compile C and assembly together:**
  ```bash
  riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -ffreestanding -nostdlib -Wl,-T,sections.lds start.s main.c -o firmware.elf
  ```

### 2. Convert to Verilog Hex

Convert the ELF binary into Verilog Hex format for `$readmemh` memory initialization:

```bash
riscv64-unknown-elf-objcopy -O verilog --verilog-data-width=8 firmware.elf firmware.hex
```

### 3. Disassemble & Inspect ELF

Inspect disassembly and machine code contents:

```bash
riscv64-unknown-elf-objdump -d firmware.elf
```

---

## Running Simulation

The runner script builds and runs the SoC testbench with Verilator. The
first argument selects the testbench (default: `tb`):

| Mode  | Top module   | File lists                           |
| ----- | ------------ | ------------------------------------ |
| `tb`  | `soc_tb`     | `sources.f`                          |
| `uvm` | `soc_uvm_tb` | `sources.f`, `verification/uvm/uvm.f` |
| `fw`  | `soc_fw_tb`  | `sources.f`, `verification/firmware/soc_fw_tb.sv` (PicoRV32 runs `+FIRMWARE=<file.hex>`) |

```bash
# Normal testbench (without waveform output)
./run_soc_tb.sh

# Normal testbench with waveforms (launches Surfer viewer)
./run_soc_tb.sh wf

# UVM testbench (needs UVM_HOME, see the UVM README)
./run_soc_tb.sh uvm

# UVM testbench, select a test, with waveforms
./run_soc_tb.sh uvm +UVM_TESTNAME=soc_sram_read_write_test wf

# Firmware testbench: PicoRV32 runs a program (make -C firmware first)
./run_soc_tb.sh fw +FIRMWARE=firmware/build/boot_test.hex

# CV32E40P: connection test (hand-written programs), two-core firmware test,
# UVM test of its control registers
./run_soc_tb.sh cv32 CV32E40P
./run_soc_tb.sh cv32 BOTH
./run_soc_tb.sh fw BOTH +FIRMWARE=firmware/build/cv32_host_test.hex
./run_soc_tb.sh uvm BOTH +UVM_TESTNAME=cv32_ctrl_test
```

Each mode builds into its own folder (`obj_dir_tb/`, `obj_dir_uvm/`, `obj_dir_fw/`,
with a CPU option `obj_dir_<mode>_<CPU>/`, e.g. `obj_dir_uvm_BOTH/`); the
waveform is written to `dump.fst` in that folder.

---

## UVM Verification

See the [UVM README](verification/uvm/) for setup (`UVM_HOME`) and running the UVM testbench.

---

## FPGA Synthesis (Vivado)

See the [FPGA README](fpga/boards/test/) for running synthesis/implementation and the generated reports.

---

## ASIC Flow (IHP SG13G2, open-source)

See the [ASIC README](asic/ihp130/) for installing the tools and the PDK, running the flow and the generated reports.

---

TODOs:
- axi_spi_slave integration test
- improve UVM flow
- improve c-to-hex flow
- set up nightly regression
- FPGA prototyping on a board
- UART integration and printing output of UART pin in Verilator simulation to a terminal in real time

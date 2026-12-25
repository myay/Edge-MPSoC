Edge-MPSoC: Open-source SoC framework for edge AI, covering RTL design, simulation, UVM verification, firmware toolchains, register-map generation, and ASIC and FPGA reference flows.
---

![SoC block diagram](docs/soc_block_diagram_updated.png)

---

## Directory Overview

* **`app/`**: Contains application source files (`start.s`) and the linker script (`sections.lds`). These are compiled into executable binaries for SRAM.
* **`include/`**: Contains global SystemVerilog header files (e.g., `typedef.svh`).
* **`modules/`**: Contains RTL designs (CPU, interconnects, wrappers, generated registers) and memory models (SRAM).
* **`deps/`**: External dependencies as git submodules ([axi](https://github.com/pulp-platform/axi), [common_cells](https://github.com/pulp-platform/common_cells)), pinned to tested commits.
* **`verification/`**: UVM testbench, environment and agents ([UVM README](verification/uvm/)).
* **`fpga/`**: Vivado synthesis/implementation flow, filelists and timing constraints ([FPGA README](fpga/boards/test/)).
* **`asic/`**: Open-source ASIC flow for the IHP SG13G2 130 nm PDK (Yosys, OpenSTA, OpenROAD), filelists and SRAM blackboxes ([ASIC README](asic/ihp130/)).

---

## Prerequisites & Setup

Ensure the following tools and toolchains are installed on your system:

* [Verilator](https://www.veripool.org/verilator/) – Verilog/SystemVerilog simulator (v5.020, v5.026, and v5.052 have been confirmed to work with this repo)
* [Surfer](https://surfer-project.org/) – Waveform viewer
* [PeakRDL](https://github.com/SystemRDL/PeakRDL) – SystemRDL toolchain for register generation
* [RISC-V GCC Toolchain](https://github.com/riscv-collab/riscv-gnu-toolchain) – Cross-compiler toolchain for RISC-V target architectures
* [liblz4](https://packages.debian.org/sid/liblz4-dev) – Compression library, install with `sudo apt-get install liblz4-dev`

### Getting the Sources

The external dependencies (`axi`, `common_cells`) are included as git submodules in `deps/` and pinned to tested commits. Clone with:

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

A transfer: launch, poll `REG_WDMA_STATUS` until `done` = 1, read
`REG_WDMA_ERR`, then write `0x2` to clear `done`. Launch again only when
`busy` = 0.

---

## Firmware Compilation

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

```bash
# Normal testbench (without waveform output)
./run_soc_tb.sh

# Normal testbench with waveforms (launches Surfer viewer)
./run_soc_tb.sh wf

# UVM testbench (needs UVM_HOME, see the UVM README)
./run_soc_tb.sh uvm

# UVM testbench, select a test, with waveforms
./run_soc_tb.sh uvm +UVM_TESTNAME=soc_sram_read_write_test wf
```

Each mode builds into its own folder (`obj_dir_tb/`, `obj_dir_uvm/`); the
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
- picorv32 integration test
- axi_spi_slave integration test
- improve UVM flow
- cpu (picorv32) bootup test with sanity checks
- improve c-to-hex flow
- set up nightly regression
- FPGA prototyping on a board
- UART integration and printing output of UART pin in Verilator simulation to a terminal in real time

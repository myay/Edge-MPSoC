# Edge-MPSoC ASIC Flow (IHP SG13G2, 130 nm)

This folder contains the open-source ASIC flow for the Edge-MPSoC, targeting the open IHP SG13G2 130 nm PDK. The flow is built up step by step, from RTL to GDS. Currently implemented: synthesis with Yosys down to IHP standard cells.

## Required tools

- **Yosys** with the **yosys-slang** plugin (SystemVerilog frontend). Both are included in the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build).

Install (into `/opt`, uses sudo if needed; optionally pass a release date such as `2026-12-06`):

```bash
asic/ihp130/scripts/install_oss_cad_suite.sh
source /opt/oss-cad-suite/environment
```

Check that the plugin is available:

```bash
yosys -m slang -p "help read_slang"
```

- **IHP SG13G2 PDK** ([IHP-Open-PDK](https://github.com/IHP-GmbH/IHP-Open-PDK)), pinned commit, only the digital parts (~300 MB):

```bash
asic/ihp130/scripts/install_ihp_pdk.sh        # into /opt/pdks (sudo if needed)
export PDK_ROOT=/opt/pdks
```

Tools for later steps: OpenSTA (timing), OpenROAD (place and route), KLayout (GDS).

## Run

```bash
cd asic/ihp130
./run.sh            # all stages
./run.sh synth      # only Yosys synthesis
```

Optional settings (environment variables): `PDK_ROOT` (default `/opt/pdks`), `CLK_PERIOD_PS` (target clock period, default `10000` = 100 MHz), `TOP`, `BUILD_DIR`.

Results are written to `asic/ihp130/build/`:

| File | Content |
|------|---------|
| `build/synth/yosys.log` | complete Yosys log |
| `build/synth/reports/01_read_stat.rpt` | cell statistics after reading the design |
| `build/synth/reports/02_generic_stat.rpt` | cell statistics after generic synthesis (whole SoC, flat) |
| `build/synth/soc_generic.v` | gate-level netlist with generic Yosys cells (no PDK) |
| `build/synth/reports/03_mapped_stat.rpt` | IHP cell statistics and area in µm² (standard cells + SRAM macros) |
| `build/synth/soc_netlist.v` | gate-level netlist with IHP standard cells (input for OpenSTA / OpenROAD) |

## Flow steps

| Step | Tool | Status |
|------|------|--------|
| 1. Read the design (SRAMs as IHP macros) | Yosys + slang | done |
| 2. Generic synthesis (no PDK) | Yosys | done |
| 3. Mapping to IHP standard cells | Yosys + liberty | done |
| 4. Static timing analysis | OpenSTA | planned |
| 5. Floorplan, placement, CTS, routing | OpenROAD | planned |
| 6. GDS export | KLayout | planned |

## Folder structure

```
asic/
├── ihp130/
│   ├── README.md
│   ├── run.sh                 main RTL-to-GDS runner (one function per stage)
│   ├── sources_asic.f         filelist (copy of fpga/common/sources_synth.f)
│   ├── scripts/
│   │   └── yosys_synth.tcl    Yosys steps
│   └── sram/
│       └── sram_behavioral_ihp.sv  SRAM wrapper around the IHP macro
```

## Memories (IHP SRAM macros)

The SoC has two memories (executable and data SRAM), each 1024 words × 64 bit = 8 KB. In simulation and on the FPGA they use the behavioral model `modules/sram_node/sram_behavioral.sv`. In an ASIC this model would turn into about 65,000 flip-flops per memory, so a pre-built SRAM macro is used instead.

`sources_asic.f` lists `sram/sram_behavioral_ihp.sv` instead of the behavioral model: same module name, parameters and ports, but inside it instantiates the IHP macro `RM_IHPSG13_1P_1024x64_c2_bm_bist` (about 0.26 mm² each). The RTL itself is unchanged; the filelist selects the implementation.

| Behavioral model | IHP macro (in the wrapper) |
|------------------|----------------------------|
| `req_i`, `we_i` | `A_MEN = req`, `A_WEN = req & we`, `A_REN = req & ~we` |
| `be_i` (1 bit per byte) | `A_BM` (1 bit per data bit, each byte enable copied 8×) |
| `rdata_o` one cycle after a read, held otherwise | `A_DOUT`: same behavior |
| `rvalid_o` flop | kept in the wrapper |
| – | `A_DLY` tied to 1 (IHP datasheet), BIST port tied to 0 |

The wrapper was checked against the behavioral model in simulation (Verilator, IHP macro model from `libs.ref/sg13g2_sram/verilog`, random reads/writes with byte enables): no mismatches.

In Yosys, the macro is loaded from its liberty file as a blackbox (`read_liberty -lib`) before reading the RTL. Check in `03_mapped_stat.rpt`: `RM_IHPSG13_1P_1024x64_c2_bm_bist` appears with 2 instances.

Since an ASIC SRAM cannot be preloaded (`InitFile` is ignored), the firmware is loaded via SPI.

# Edge-MPSoC ASIC Flow (IHP SG13G2, 130 nm)

This folder contains the open-source ASIC flow for the Edge-MPSoC, targeting the open IHP SG13G2 130 nm PDK. The flow is built up step by step, from RTL to GDS. Currently implemented: synthesis with Yosys down to IHP standard cells, and static timing analysis with OpenSTA.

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

- **OpenROAD** (place and route), which also brings **OpenSTA** (`sta`, static timing analysis). Prebuilt Ubuntu packages (22.04, 24.04) from [OpenROAD VaultLink](https://vaultlink.precisioninno.com), pinned version, installed with apt (needs sudo; pass `latest` for the newest release):

```bash
asic/ihp130/scripts/install_openroad.sh
openroad -version
```

Tools for later steps: KLayout (GDS).

## Run

```bash
cd asic/ihp130
./run.sh            # all stages
./run.sh synth      # only Yosys synthesis
./run.sh sta        # only static timing analysis (needs the netlist from synth)
```

Optional settings (environment variables): `PDK_ROOT` (default `/opt/pdks`), `CLK_PERIOD_PS` (synthesis target clock period, default `10000` = 100 MHz), `STA_CORNERS` (default `"typ slow"`), `TOP`, `BUILD_DIR`.

Results are written to `asic/ihp130/build/`:

| File | Content |
|------|---------|
| `build/synth/yosys.log` | complete Yosys log |
| `build/synth/reports/01_read_stat.rpt` | cell statistics after reading the design |
| `build/synth/reports/02_generic_stat.rpt` | cell statistics after generic synthesis (whole SoC, flat) |
| `build/synth/soc_generic.v` | gate-level netlist with generic Yosys cells (no PDK) |
| `build/synth/reports/03_mapped_stat.rpt` | IHP cell statistics and area in µm² (standard cells + SRAM macros) |
| `build/synth/soc_netlist.v` | gate-level netlist with IHP standard cells (input for OpenSTA / OpenROAD) |
| `build/sta/<corner>/sta.log` | complete OpenSTA log, per corner (`typ`, `slow`) |
| `build/sta/<corner>/00_summary.rpt` | worst setup/hold slack, total negative slack, max. frequency per clock |
| `build/sta/<corner>/01_check_setup.rpt` | missing constraints (unclocked flops, unconstrained paths, loops) |
| `build/sta/<corner>/02_clocks.rpt` | defined clocks |
| `build/sta/<corner>/03_setup_paths.rpt` | worst setup paths per clock, stage by stage |
| `build/sta/<corner>/04_hold_paths.rpt` | worst hold paths per clock |
| `build/sta/<corner>/05_min_period.rpt` | minimum clock period / maximum frequency per clock |
| `build/sta/<corner>/06_drv_violations.rpt` | max slew / capacitance / fanout violations |

## Flow steps

| Step | Tool | Status |
|------|------|--------|
| 1. Read the design (SRAMs as IHP macros) | Yosys + slang | done |
| 2. Generic synthesis (no PDK) | Yosys | done |
| 3. Mapping to IHP standard cells | Yosys + liberty | done |
| 4. Static timing analysis (pre-layout) | OpenSTA | implemented, first run pending |
| 5. Floorplan, placement, CTS, routing | OpenROAD | planned |
| 6. GDS export | KLayout | planned |

## Folder structure

```
asic/
├── ihp130/
│   ├── README.md
│   ├── run.sh                 main RTL-to-GDS runner (one function per stage)
│   ├── sources_asic.f         filelist (copy of fpga/common/sources_synth.f)
│   ├── constraints/
│   │   └── soc.sdc            timing constraints (clocks, I/O, exceptions)
│   ├── scripts/
│   │   ├── yosys_synth.tcl    Yosys steps
│   │   ├── sta.tcl            OpenSTA steps
│   │   └── install_*.sh       tool and PDK installation
│   ├── cells/
│   │   ├── pulp_clock_inverter.sv  SPI clock inverter as fixed IHP cell
│   │   └── pulp_clock_mux2.sv      SPI clock mux as fixed IHP cell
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

## Clock cells (SPI)

The SPI slave clocks its TX register with the inverted SPI clock: `spi_sclk_i` → `pulp_clock_inverter` → `pulp_clock_mux2` (selects the non-inverted clock in test mode). The generic versions in `modules/spi/deps/` are ordinary logic, so synthesis merged both into a single XNOR gate. In a clock path, a known cell with a known name is needed instead, so that timing constraints and clock tree synthesis can refer to it.

`sources_asic.f` lists `cells/pulp_clock_inverter.sv` and `cells/pulp_clock_mux2.sv` instead: same module names and ports, but each instantiates a fixed IHP cell (`sg13g2_inv_2`, `sg13g2_mux2_2`) marked `(* keep *)`. In the netlist they appear as `u_axi_spi_slave.u_txreg.clk_inv_i.i_clk_inv` and `…clk_mux_i.i_clk_mux`.

## Static timing analysis (pre-layout)

`scripts/sta.tcl` reads the netlist, the liberty files of one corner (standard cells + SRAM macro) and `constraints/soc.sdc`, and writes the reports listed above. `run.sh` calls it once per corner:

| Corner | Liberty | Use |
|--------|---------|-----|
| `typ`  | 1.20 V, 25 °C  | typical silicon (same as synthesis) |
| `slow` | 1.08 V, 125 °C | slow silicon, low voltage, hot: worst case for setup |

The SDC follows the FPGA constraints (`fpga/boards/test/constraints/constraints.xdc`): `sys_clk` 100 MHz, `spi_sclk` 50 MHz, asynchronous clock groups, `test_mode_i = 0` (case analysis), same I/O budgets. ASIC additions: clock uncertainty and transition (no clock tree yet), driving cell and output load at the ports (no pads yet).

Before place & route the numbers are estimates:

- **no wires**: only cell delays and pin capacitances count (real wires add delay)
- **ideal clocks**: no clock tree yet; the clock uncertainty in the SDC is the margin for it. Hold results are only meaningful after clock tree synthesis.
- **no buffering**: nets with very high fanout (reset, tie cells, enables) are still driven by a single cell and show huge slews in `06_drv_violations.rpt`. Place & route inserts buffers there.


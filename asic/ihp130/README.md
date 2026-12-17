# Edge-MPSoC ASIC Flow (IHP SG13G2, 130 nm)

This folder contains the open-source ASIC flow for the Edge-MPSoC, targeting the open IHP SG13G2 130 nm PDK. The flow is built up step by step, from RTL to GDS. Currently implemented: synthesis with Yosys down to IHP standard cells, static timing analysis with OpenSTA, place & route with OpenROAD up to detailed routing, extraction and final timing, and the GDS with the sign-off checks (LEC, DRC, LVS), for the whole chip including the I/O pad ring. System clock: 143 MHz target, about 150 MHz at the typical corner (see [Timing optimization](#timing-optimization-crossbar-registers-143-mhz)).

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

- **IHP SG13G2 PDK** ([IHP-Open-PDK](https://github.com/IHP-GmbH/IHP-Open-PDK)), pinned commit, only the digital parts (~300 MB), including the KLayout setup for the `gds` stage (seal ring, fill, DRC / LVS rule decks, and the PCell library they need):

```bash
asic/ihp130/scripts/install_ihp_pdk.sh        # into /opt/pdks (sudo if needed)
export PDK_ROOT=/opt/pdks
```

Installed with an older version of the script? Run it again: it notices the missing files and downloads the PDK again.

- **Wire resistance / capacitance data** from [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts) (ORFS), pinned commit, a few files only. The IHP PDK has no parasitic data for OpenROAD; ORFS maintains it for its IHP platform: `setRC.tcl` (R and C per µm for every layer and via, calibrated against the extraction; used for the wire estimates from placement to global routing) and `IHP_rcx_patterns.rules` (extraction rules for OpenRCX, stage `final`). Also the bond pad (`bondpad_70x70`, LEF and GDS): the IHP pad cells have none. Installed next to the PDK, found through `PDK_ROOT`:

```bash
asic/ihp130/scripts/install_orfs_ihp_data.sh  # into $PDK_ROOT/ORFS-ihp-sg13g2
```

As for the PDK: run it again after an update, missing files are downloaded.

- **OpenROAD** (place and route), which also brings **OpenSTA** (`sta`, static timing analysis). Prebuilt Ubuntu packages (22.04, 24.04) from [OpenROAD VaultLink](https://vaultlink.precisioninno.com), pinned version, installed with apt (needs sudo; pass `latest` for the newest release):

```bash
asic/ihp130/scripts/install_openroad.sh
openroad -version
```

- **KLayout** (GDS merge, seal ring, fill; later DRC and LVS), pinned to the version the PDK tests its rule decks with (0.30.5). Prebuilt Ubuntu package (22.04, 24.04) from [klayout.de](https://www.klayout.de/build.html), installed with apt (needs sudo), plus a Python environment in `/opt/klayout-venv` with the same KLayout version and the packages of the PDK DRC / LVS scripts:

```bash
asic/ihp130/scripts/install_klayout.sh
klayout -b -v
```

## Run

```bash
cd asic/ihp130
./run.sh            # all stages
./run.sh synth      # only Yosys synthesis
./run.sh sta        # only static timing analysis (needs the netlist from synth)
./run.sh floorplan  # OpenROAD floorplan (needs the netlist from synth)
./run.sh pdn        # OpenROAD power grid (needs the floorplan)
./run.sh pins       # OpenROAD I/O pins (needs the power grid)
./run.sh place      # OpenROAD placement (needs the pins)
./run.sh repair     # OpenROAD repair_design (needs the placement)
./run.sh cts        # OpenROAD clock tree synthesis + repair_timing (needs repair)
./run.sh grt        # OpenROAD global routing + repair + antennas (needs cts)
./run.sh drt        # OpenROAD detailed routing + antennas + fillers (needs grt, 30–50 min)
./run.sh final      # extraction + final timing / power at typ, fast, slow (needs drt, 5–8 min)
./run.sh lec        # logic equivalence: synthesis netlist vs. final netlist (needs final, 30–50 min)
./run.sh gds        # layout for the fab: build/gds/<top>.gds (needs drt, 30–60 min)
./run.sh drc        # design rule check of the GDS (needs gds, 1.5–2.5 h)
./run.sh lvs        # layout versus schematic: GDS vs. final netlist (needs gds, 1.5–2.5 h)
./run.sh report     # all results in build/report/ + one archive to copy (needs the stages before)
./run.sh corners    # check: timing and power of 6_cts at typ, fast, slow (not in the default run)
```

Optional settings (environment variables): `PDK_ROOT` (default `/opt/pdks`), `CLK_PERIOD_PS` (synthesis target clock period, default `7000` = 143 MHz, same as `constraints/soc.sdc`), `STA_CORNERS` (default `"typ slow"`), `PADS` (`1` = whole chip with I/O pad ring, default; `0` = core only, see [Pad ring](#whole-chip-with-io-pad-ring-pads1)), `DIE_SIZE` (die edge in µm, default `2480` with pads, `1800` without), `CORE_MARGIN` (die-to-core margin in µm, default `370` with pads, `30` without), `THREADS` (threads for detailed routing, default all CPU cores), `OPENROAD` / `KLAYOUT` (executables, default `openroad` / `klayout`), `KLAYOUT_PYTHON` (Python with the klayout package for the PDK DRC script, default `/opt/klayout-venv/bin/python`), `DRC_PARTS` (DRC processes in parallel, default `4`, each needs 2–3 GB RAM), `EQY` (Yosys EQY executable, default `eqy`, OSS CAD Suite), `LEC_JOBS` (LEC proofs in parallel, default all CPU cores), `SYNTH_PARAMS` (top-level parameters of `soc` for synthesis, e.g. `"BnnM=8 BnnN=64 BnnDataflow=1"` for the BNN core, default none), `TOP`, `BUILD_DIR`.

```bash
PADS=0 ./run.sh floorplan pdn pins place repair cts grt drt final   # core only, pins at the die edge
```

**Stage `gds`** (new, description of the results follows): five steps, each with its own file in `build/gds/`, so every step can be opened in KLayout:

1. `<top>.def`: the routed layout exported from OpenROAD (`scripts/or_gds.tcl`)
2. `<top>_merged.gds`: merged with the layouts of the library cells (standard cells, SRAMs, pads, bond pads) in KLayout (`scripts/kl_gds.py`)
3. `<top>_seal.gds`: plus the seal ring around the die edge (PDK script `sealring.py`; whole chip only)
4. `<top>.gds`: plus metal and active fill (the PDK fill scripts, run by `scripts/kl_fill.py`; most of the 25 min). This is the file for the fab. The metal fill is denser than the PDK default on Metal2/3 (0.42 µm between fill squares instead of 1.5–2 µm, the minimum of the rules) and Metal4 (1.0 µm), because the dense core otherwise has too little metal in some 800 × 800 µm windows (DRC `M2Fil.h`, `M3Fil.h`, `M4Fil.h`); Metal4/5 must not exceed 60 % for the whole chip (`M4.k`, `M5.k`). On Metal2 the small 1 × 1 µm squares are replaced by rectangles: the free space between the vertical Metal2 wires of the core consists of narrow channels (1–2 µm) where a square grid rarely fits, so the space that the large squares leave free is cut into rectangles (1 to 5 µm wide, same distances; see `kl_fill.py`). In the centre window of the chip: 33.5 % Metal2 instead of 22.6 % (squares only; rule: at least 25 %).
5. `<top>.png`: picture of the final layout.

Open the result in KLayout (with the IHP layer colours; press `*` to see inside the cells):

```bash
scripts/open_gds.sh          # final layout, build/gds/chip_top.gds
scripts/open_gds.sh merged   # or: seal, or any GDS file
```

The pads now sit 140 µm inside the die (70 µm free for the seal ring, 70 µm bond pads), so the die grew from 2200 to 2480 µm; the core keeps its size. The whole-chip results below are from the 2480 µm die.

**Memory:** the active fill (step 4) needs about 23 GB of RAM in the PDK script. On a machine with less, the fill is killed by the system (`Killed`, see `sudo dmesg`). Run the `gds` stage on a machine with enough memory (see [below](#run-on-a-server-look-at-the-results-on-your-own-computer)).

**Stage `lec`:** logic equivalence check with Yosys EQY. Place & route changes the netlist (buffers, resized cells, swapped pins, cloned gates, clock tree, hold delay cells, antenna diodes); LEC proves that the final netlist `build/pnr/9_final.v` still has the function of the synthesis netlist. Cell functions come from the liberty file, SRAMs and pads are black boxes, cells without logic (fillers, decaps, antenna diodes, bond pads, pad ring corners and fillers) are removed first. EQY cuts both netlists at the signals with the same name (OpenROAD keeps the flip-flop names) into about 34,000 pieces and proves each with a SAT solver. Result in `build/lec/summary.rpt` (`EQUIVALENT`, or the pieces that failed; their Verilog in `build/lec/failed/`). Checked once on purpose: one NAND gate replaced by a NOR in the final netlist, LEC reported exactly that piece.

**Stage `lvs`:** layout versus schematic with the PDK rule deck in KLayout. The reference netlist comes from OpenROAD (`write_cdl`, `scripts/or_lvs.tcl`) plus the SPICE netlists of the libraries (each subcircuit once: the two SRAM netlists share building blocks); decap cells are included, they contain transistors. The IHP pads and SRAM macros are black boxes (`scripts/lvs_deck.py` writes a copy of the PDK deck with `blank_circuit`): their own layouts do not match their own CDL netlists with the KLayout deck (ESD clamps, diodes, some SRAM blocks), and KLayout then skips every cell that contains them, i.e. the whole chip. As black boxes, their connections are compared, not their inside; all standard cells and all wiring are compared down to the transistors. The seal ring and the guard rings of the pad ring touch the substrate; the deck extracts them as substrate ties (`ptap1`) on the chip level. They are not part of the OpenROAD netlist and are removed there (the cells keep theirs). Result in `build/lvs/summary.rpt`, details in `build/lvs/<top>.lvsdb` (KLayout: netlist browser).

**Stage `drc`:** the PDK rule deck (`run_drc.py`, minimum rule set of the foundry precheck) checks every shape of `build/gds/<top>.gds`. Results in `build/drc/`: `summary.rpt` (violations per rule) and `<top>_<top>_full.lyrdb` (all markers). `scripts/open_gds.sh` loads the markers together with the layout (KLayout: Tools → Marker Browser).

### Run on a server, look at the results on your own computer

Some stages need more memory and time than a typical laptop, PC or virtual machine (VM) has. Measured for the whole chip (`PADS=1`) on a server with 48 cores:

| Stage | Runtime | Peak memory | On a laptop / PC / VM with 16 GB RAM |
|---|---|---|---|
| `synth` … `grt` | a few minutes each | a few GB | fine |
| `drt` | 30–50 min | about 6 GB | fine, slower with fewer cores |
| `final` | 5–8 min | a few GB | fine |
| `gds` | 30–60 min (almost all in the fill) | **about 23 GB** (active fill) | **killed** (out of memory), even with 24 GB |
| `lec` | 30–50 min (one proof per CPU core) | about 2 GB, plus about 4 GB of temporary files | possible with `LEC_JOBS=4`, but several hours |
| `drc` | 1.5–2.5 h (two rule tables take almost all of it) | 2–3 GB per part (`DRC_PARTS`, default 4) | possible with `DRC_PARTS=2`, but slow (several hours) |
| `lvs` | 1.5–2.5 h (one process, 2/3 of it extraction) | about 5 GB | possible, slower |
| `report` | seconds | small | fine |

Looking at the results needs neither. So the recommended way of working is: run the flow on a server, copy the results to your own computer and look at them there (KLayout, `openroad -gui`, the report). On your own computer the stages up to `final` still work, for example to try something quickly; `gds` and `drc` belong on the server.

1. On the server: `./run.sh` (all stages, ends with `report`), or `./run.sh report` after single stages.
2. The report stage collects everything in `build/report/` and packs it into one file: `build/report_<top>_<date>_<commit>.tar.gz` (about 50 MB). Copy this file (`scp`, or drag and drop from a mounted drive).
3. On your computer (with this repository, the PDK and KLayout installed), unpack the archive into `asic/ihp130/build/`. That is where the report stage itself writes, and git ignores `build/`, so the files do not show up as changes in your checkout. The archive contains only the folder `report/`; your own `build/synth`, `build/pnr`, `build/gds` stay untouched.

```bash
cd asic/ihp130
mkdir -p build
tar -xzf /path/to/report_chip_top_<date>_<commit>.tar.gz -C build   # -> build/report/
cat build/report/summary.md                                         # or a Markdown viewer
scripts/open_gds.sh build/report/files/chip_top.gds                 # layout + DRC markers
openroad -gui                                                       # then: read_db build/report/files/8_drt.odb
```

A later `./run.sh report` on your own computer overwrites `build/report/`. To keep the server results next to your own, unpack them into a separate folder:

```bash
mkdir -p build/server
tar -xzf /path/to/report_chip_top_<date>_<commit>.tar.gz -C build/server   # -> build/server/report/
scripts/open_gds.sh build/server/report/files/chip_top.gds
```

Content of the report:

| File | Content |
|------|---------|
| `summary.md` | one page: chip size and utilization, timing per corner (setup / hold slack, f_max, slew violations, power), IR drop, DRC violations per rule, runtime per stage, versions of flow (git commit), PDK, tools |
| `images/` | layout picture of every stage (`1_floorplan.png` … `8_drt.png`) and of the final GDS (`10_gds.png`) |
| `files/<top>.gds` | final layout (with seal ring and fill) |
| `files/<top>_drc.lyrdb` | DRC markers |
| `files/8_drt.odb` | routed design for `openroad -gui` |
| `files/9_final.v` | final netlist |
| `synth/`, `sta/`, `pnr/`, `gds/`, `drc/` | reports and logs of the stages |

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
| `build/pnr/floorplan.log` | complete OpenROAD log of the floorplan stage |
| `build/pnr/1_floorplan.odb` | checkpoint after the floorplan (input for the next stage) |
| `build/pnr/reports/1_floorplan/area.rpt` | die / core area, macro and standard cell area, utilization |
| `build/pnr/reports/1_floorplan/layout.png` | picture of the die |
| `build/pnr/pdn.log` | complete OpenROAD log of the power grid stage |
| `build/pnr/2_pdn.odb` | checkpoint after the power grid |
| `build/pnr/reports/2_pdn/layout.png` | picture of the die with the power grid |
| `build/pnr/pins.log` | complete OpenROAD log of the pins stage |
| `build/pnr/3_pins.odb` | checkpoint after the pins |
| `build/pnr/reports/3_pins/pins.rpt` | every signal pin: edge, layer, position |
| `build/pnr/reports/3_pins/layout.png` | picture of the die after the rough placement |
| `build/pnr/place.log` | complete OpenROAD log of the placement stage |
| `build/pnr/4_place.odb` | checkpoint after placement |
| `build/pnr/reports/4_place/timing.rpt` | worst setup/hold slack and TNS with estimated wires |
| `build/pnr/reports/4_place/setup_paths.rpt` | worst setup paths per clock, stage by stage |
| `build/pnr/reports/4_place/drv_violations.rpt` | max slew / capacitance / fanout violations |
| `build/pnr/reports/4_place/ir_VDD.csv`, `ir_VSS.csv` | voltage at every node of the power grid |
| `build/pnr/reports/4_place/layout.png` | picture of the die with the placed cells |
| `build/pnr/repair.log` | complete OpenROAD log of the repair stage |
| `build/pnr/5_repair.odb` | checkpoint after repair |
| `build/pnr/reports/5_repair_before/` | timing reports before repair (same as after placement) |
| `build/pnr/reports/5_repair/timing.rpt`, `setup_paths.rpt`, `drv_violations.rpt` | timing and violations after repair |
| `build/pnr/cts.log` | complete OpenROAD log of the CTS stage |
| `build/pnr/6_cts.odb` | checkpoint after CTS |
| `build/pnr/reports/6_cts/cts.rpt` | clock trees: roots, buffers, sinks |
| `build/pnr/reports/6_cts/clock_latency.rpt`, `clock_skew*.rpt` | clock latency and skew per clock |
| `build/pnr/reports/6_cts_before/` | timing after CTS, before `repair_timing` |
| `build/pnr/reports/6_cts/timing.rpt`, `setup_paths.rpt`, `drv_violations.rpt` | timing after CTS and `repair_timing` |
| `build/pnr/grt.log` | complete OpenROAD log of the global routing stage |
| `build/pnr/7_grt.odb`, `7_grt.guide` | checkpoint after global routing, route guides (input for detailed routing) |
| `build/pnr/reports/7_grt_before/` | timing with global routing parasitics, before repair |
| `build/pnr/reports/7_grt/timing.rpt`, `setup_paths.rpt`, `drv_violations.rpt` | timing after global routing and repair |
| `build/pnr/reports/7_grt/antenna.rpt` | remaining antenna violations (empty: none) |
| `build/pnr/reports/7_grt/congestion*.rpt` | remaining congestion overflow per gcell (only written if there is overflow) |
| `build/pnr/drt.log` | complete OpenROAD log of the detailed routing stage (violations per iteration) |
| `build/pnr/8_drt.odb` | checkpoint after detailed routing and fillers |
| `build/pnr/reports/8_drt/drc.rpt` | remaining design rule violations (empty: none) |
| `build/pnr/reports/8_drt/antenna.rpt` | remaining antenna violations (empty: none) |
| `build/pnr/reports/8_drt/area.rpt`, `layout.png` | area (with filler cells), picture of the routed die |
| `build/pnr/final_<corner>.log` | complete OpenROAD log of the final stage, per corner (`typ`, `fast`, `slow`) |
| `build/pnr/9_final.spef` | extracted parasitics (R and C of every wire, coupling capacitances) |
| `build/pnr/9_final.v` | netlist of the finished layout (input for LVS and gate-level simulation) |
| `build/pnr/reports/9_final/<corner>/summary.rpt` | worst setup/hold slack, TNS, violating endpoints, slew/cap violations, max. frequency per clock |
| `build/pnr/reports/9_final/<corner>/setup_paths.rpt`, `hold_paths.rpt` | worst setup / hold paths per clock, with the extracted parasitics |
| `build/pnr/reports/9_final/<corner>/drv_violations.rpt`, `power.rpt` | max slew / capacitance / fanout violations, power per group |
| `build/pnr/reports/9_final/typ/ir_VDD.csv`, `ir_VSS.csv` | IR drop with the final power |
| `build/pnr/corners_<corner>.log` | complete OpenROAD log of the corner check, per corner |
| `build/pnr/reports/corners/6_cts_<corner>.rpt` | worst slack, TNS, violating endpoints and power per group at this corner |
| `build/pnr/reports/corners/6_cts_<corner>_setup_path.rpt`, `_hold_path.rpt` | worst setup / hold path per clock at this corner |

## Flow steps

| Step | Tool | Status |
|------|------|--------|
| 1. Read the design (SRAMs as IHP macros) | Yosys + slang | done |
| 2. Generic synthesis (no PDK) | Yosys | done |
| 3. Mapping to IHP standard cells | Yosys + liberty | done |
| 4. Static timing analysis (pre-layout) | OpenSTA | done |
| 5a. Floorplan + I/O pad ring | OpenROAD | done |
| 5b. Power grid | OpenROAD | done |
| 5c. I/O pins (core only; with pads: on the pads) | OpenROAD | done |
| 5d. Placement | OpenROAD | done |
| 5e. Repair (max slew / cap / fanout) | OpenROAD | done |
| 5f. Clock tree synthesis + timing repair | OpenROAD | done |
| 5g. Global routing + repair + antennas | OpenROAD | done |
| 5h. Detailed routing + antennas + fillers | OpenROAD | done |
| 5i. Extraction + final timing / power (typ, fast, slow) | OpenROAD (OpenRCX, OpenSTA) | done |
| 6. Logic equivalence: final netlist vs. synthesis netlist | Yosys EQY | done |
| 7. GDS: merge, seal ring, fill (bond pads in the floorplan) | KLayout + PDK scripts | done |
| 8. Design rule check (DRC) | KLayout + PDK rule deck | done |
| 9. Layout versus schematic (LVS) | KLayout + PDK rule deck | done |
| 10. Report: all results in one folder and archive | Python | done |

## Folder structure

```
asic/
├── ihp130/
│   ├── README.md
│   ├── run.sh                 main RTL-to-GDS runner (one function per stage)
│   ├── sources_asic.f         filelist (copy of fpga/common/sources_synth.f)
│   ├── constraints/
│   │   └── soc.sdc            timing constraints (clocks, I/O, exceptions)
│   ├── chip/
│   │   └── chip_top.v         chip top level: I/O pad cells around the core soc
│   ├── scripts/
│   │   ├── yosys_synth.tcl    Yosys steps
│   │   ├── sta.tcl            OpenSTA steps
│   │   ├── or_setup.tcl       OpenROAD: common settings, load/save checkpoints, reports
│   │   ├── or_floorplan.tcl   OpenROAD: floorplan stage
│   │   ├── or_padring.tcl     OpenROAD: I/O pad ring (sourced by the floorplan stage)
│   │   ├── or_pad_straps.tcl  OpenROAD: straps pad ring -> core ring (sourced by the pdn stage)
│   │   ├── or_pdn.tcl         OpenROAD: power grid stage
│   │   ├── or_pins.tcl        OpenROAD: I/O pin stage
│   │   ├── or_place.tcl       OpenROAD: placement stage
│   │   ├── or_repair.tcl      OpenROAD: repair stage
│   │   ├── or_cts.tcl         OpenROAD: clock tree synthesis stage
│   │   ├── or_grt.tcl         OpenROAD: global routing stage
│   │   ├── or_corners.tcl     OpenROAD check: timing and power at one corner
│   │   ├── or_modules.tcl     OpenROAD GUI helper: colour cells by module
│   │   └── install_*.sh       tool and PDK installation
│   ├── cells/
│   │   ├── pulp_clock_inverter.sv  SPI clock inverter as fixed IHP cell
│   │   └── pulp_clock_mux2.sv      SPI clock mux as fixed IHP cell
│   ├── dma/
│   │   ├── axi_dma_rd.sv      ASIC copy of modules/dma/axi_dma_rd.sv (FIFO data in SRAM macros)
│   │   └── axi_dma_wr.sv      ASIC copy of modules/dma/axi_dma_wr.sv (FIFO data in SRAM macros)
│   ├── sim/
│   │   ├── tb_dma_equiv.sv    equivalence test: original DMAs vs. ASIC copies
│   │   └── run_dma_equiv.sh   builds and runs it (Verilator)
│   └── sram/
│       ├── sram_behavioral_ihp.sv  main SRAM wrapper around the IHP macro
│       ├── dma_fifo_mem_ihp.sv     DMA FIFO data memory: IHP two-port macros
│       └── bnn_buf_mem_ihp.sv      BNN operand buffers: IHP 256 x 64 macros
```

## Memories (IHP SRAM macros)

### All memories in the design

Every array in the RTL (`reg [W-1:0] mem [D-1:0]`) becomes a memory. Synthesis builds it from flip-flops plus multiplexers unless an SRAM macro is used instead. The list below is complete; it was made by stopping Yosys right after it recognizes the memories (`read_slang`, `hierarchy`, `proc`, `memory_collect`) and listing all memory cells with depth, width and ports. The last column says which memories use IHP SRAM macros.

| Memory | Depth × width | Bits | Ports (per cycle) | Implementation |
|---|---|---|---|---|
| Executable SRAM (sram node) | 1024 × 64 | 65,536 | 1 (read or write), byte enables | macro `RM_IHPSG13_1P_1024x64_c2_bm_bist` |
| Data SRAM (sram node) | 1024 × 64 | 65,536 | 1 (read or write), byte enables | macro `RM_IHPSG13_1P_1024x64_c2_bm_bist` |
| Input SRAM (sram node, only `BnnSplit=1`) | 1024 × 64 | 65,536 | 1 (read or write), byte enables | macro `RM_IHPSG13_1P_1024x64_c2_bm_bist` |
| BNN input buffer (only `BnnXbuf=1`) | 256 × `N` | 16,384 (`N` = 64) | 1 (read or write) | macro, `N`/64 × `RM_IHPSG13_1P_256x64_c2_bm_bist` |
| BNN weight buffer (only `BnnWbuf=1`) | `M` lanes, 256 × `N` each | `M` × 16,384 | 1 per lane | macro, `M` × `N`/64 × `RM_IHPSG13_1P_256x64_c2_bm_bist` |
| NPU write DMA FIFO, data (`out_fifo_wdata`) | 64 × 64 | 4,096 | 1 read + 1 write | macro, 2× `RM_IHPSG13_2P_64x32_c2` |
| NPU read DMA FIFO, data (`out_fifo_tdata`) | 64 × 64 | 4,096 | 1 read + 1 write | macro, 2× `RM_IHPSG13_2P_64x32_c2` |
| Data sampler write DMA FIFO, data (`out_fifo_wdata`) | 64 × 64 | 4,096 | 1 read + 1 write | macro, 2× `RM_IHPSG13_2P_64x32_c2` |
| PicoRV32 register file (`cpuregs`) | 32 × 32 | 1,024 | 2 reads + 1 write | flip-flops (see below) |
| DMA FIFO byte enables (`out_fifo_wstrb`, `out_fifo_tkeep`), 3× | 64 × 8 | 512 each | 1 read + 1 write | flip-flops |
| AXI-Lite response buffers, data (`axil_resp_buffer_rdata`), 2× | 2 × 32 | 64 each | 1 read + 3 writes | flip-flops |
| DMA FIFO last flags (`out_fifo_wlast`, `out_fifo_tlast`, `status_fifo_last`), 4× | 64 × 1 (`status_fifo_last`: 32 × 1) | 64 each (32) | 1–2 reads + 1 write | flip-flops |
| AXI-Lite response flags (`axil_resp_buffer_is_wr`, `_err`), 4× | 2 × 1 | 2 each | 1 read + 4 writes | flip-flops |

Notes:
- **FIFOs:** a FIFO reads and writes in the same cycle, so it needs a two-port macro (`2P`). The IHP 2P macros have at least 64 rows; the FIFOs have 64 entries, so all rows are used (until the [FIFO depth change](#fifo-depth-64) 32 entries, half of each macro unused). Only the 64-bit data part goes into macros; byte enables (512 bits) and last flags (64 bits) of the same FIFO stay flip-flops. In a version with the FIFOs as flip-flops, these flip-flops used about 31 % of the chip power (38 mW of 122 mW, typical corner, after CTS), because every flip-flop is clocked in every cycle, while a macro only uses power on an access.
- **Register file:** 1024 bits, but it needs two reads per cycle. With macros this means two two-port macros with the same content (more area than the flip-flops), and the macro clock-to-output delay (about 3 ns) would be in the CPU's critical path. It stays flip-flops.
- **How the FIFO macros get in:** see [DMA FIFO macros](#dma-fifo-macros) below.

Where the macros come from: the IHP PDK ships a fixed set of SRAM macros in `libs.ref/sg13g2_sram/` (single-port `1P_...` and two-port `2P_...`, from 64 × 16 up to 8192 × 32 bit). In industry a *memory compiler* from the foundry or an IP vendor generates a macro for exactly the needed size; with the open PDK we pick the closest size from the list. Every macro comes with the views the flow needs: `lef/` (size and pins, for place & route), `lib/` (timing and power per corner, for synthesis and STA), `verilog/` (simulation model) and `gds/` (layout, for the final GDS).

### DMA FIFO macros

The FIFO memories are written directly inside `modules/dma/axi_dma_wr.sv` and `axi_dma_rd.sv` (third-party DMA, `reg [63:0] out_fifo_wdata [31:0]`): there is no memory module that the filelist could swap. The ASIC flow therefore uses its own copies, `dma/axi_dma_wr.sv` and `dma/axi_dma_rd.sv` (same module names), selected in `sources_asic.f`. The only change: the 64-bit FIFO data array and its output register are replaced by the wrapper `sram/dma_fifo_mem_ihp.sv`; all changed lines are marked `ASIC:`. The FPGA and simulation sources stay unchanged; if the original DMA files change, the change has to be applied to the copies as well (`diff modules/dma/axi_dma_wr.sv asic/ihp130/dma/axi_dma_wr.sv` shows the ASIC part).

Explicit instantiation instead of letting synthesis infer the macro: the macro is visible in the RTL, it is simulated together with the RTL, and it cannot silently disappear when a tool or attribute changes.

`dma_fifo_mem_ihp`: 2 macros `RM_IHPSG13_2P_64x32_c2` side by side (bits 31:0 and 63:32), both ports on the system clock:

| FIFO in the RTL | Macro (per 32-bit slice) |
|---|---|
| write `mem[wr_ptr] <= data` when not full and valid | port A: `A_MEN = A_WEN = we`, `A_ADDR = {0, wr_ptr}` |
| read `out_reg <= mem[rd_ptr]` when not empty and the output is free | port B: `B_MEN = B_REN = re`, `B_DOUT` = the output register |
| `out_reg` holds its value between reads | `B_DOUT` holds its value between reads |
| 64 entries | 64 words: all used |
| – | `A_DLY`, `B_DLY` tied to 1 (IHP datasheet) |

The FIFO never reads the entry it writes in the same cycle (read needs "not empty", write "not full"), so there is no read/write collision on the macro. Only difference: after reset the macro output is undefined until the first read (the RTL register starts at 0); the DMA uses it only together with `valid`.

Verification (Verilator, IHP macro model `RM_IHPSG13_2P_64x32_c2.v` with `-DFUNCTIONAL`):

- **SoC testbench** (`modules/soc_top/soc_tb.sv`) with the ASIC DMA copies: every data beat at the outputs of all three DMAs (20 beats) identical to the original, same values and same cycles; NPU DMA check passes.
- **Equivalence test** (`sim/tb_dma_equiv.sv`, in the repo): both original DMAs and both ASIC copies in one testbench, each pair with the same random inputs (descriptors, data, random back-pressure); all outputs are compared in every cycle (data only while valid). 0 mismatches with 20,000 and 200,000 cycles. The test also reports how full the FIFOs get (62 of 64 entries) and checks that no data arrives while a FIFO is full (`OVERFLOW`, see [FIFO depth 64](#fifo-depth-64)). A deliberately broken read enable is detected (77 mismatching cycles in 5,000), so the test does see errors.

Run the equivalence test (about 5 s with the default 20,000 cycles; needs `verilator` and `PDK_ROOT`):

```bash
cd asic/ihp130
./sim/run_dma_equiv.sh            # 20,000 cycles
./sim/run_dma_equiv.sh 200000     # any number of cycles
```

It prints the number of data beats, the maximum FIFO fill and `PASS` or `FAIL` (exit code 1 on FAIL); logs in `build/sim/`. The ASIC copies have the same module names as the originals, so the script loads renamed copies (`axi_dma_wr_asic`, ...) from `build/sim/`. Run it after every change of the DMA files.

### Main SRAMs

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

### BNN buffer macros

The operand buffers of the BNN core (`modules/bnn_core/bnn_buf_mem.sv`, design space exploration of the memory system, see `modules/bnn_core/README.md`) are selected with `SYNTH_PARAMS`, e.g. `"BnnM=8 BnnN=128 BnnDataflow=1 BnnXbuf=1"`. `sources_asic.f` lists `sram/bnn_buf_mem_ihp.sv` instead: `N`/64 macros `RM_IHPSG13_1P_256x64_c2_bm_bist` side by side (784 × 119 µm, 2 KB each). These macros are low, like the FIFO macros: their `VDD!` pins are only 39 µm and their `VDDARRAY!` pins 73 µm high, so a TopMetal2 stripe (75.6 µm apart per net) could miss them. They get the same power grid as the FIFO macros (horizontal Metal5 stripes every 15 µm, `scripts/or_pdn.tcl`).

The floorplan places the main SRAMs and the buffer macros in **shelves**: from the top edge of the core, left to right, the large macros first; a macro that does not fit into the row starts a new row below, with a 100 µm channel for the pins (bottom edge) of the row above. The FIFO band at the bottom takes any number of FIFOs (odd rows mirrored, even rows not, a channel after every odd row). With two macros, as in the baseline, the result is the same as before. More macros need a larger die (`DIE_SIZE`, e.g. 2900–3200 µm).

## Clock cells (SPI)

The SPI slave clocks its TX register with the inverted SPI clock: `spi_sclk_i` → `pulp_clock_inverter` → `pulp_clock_mux2` (selects the non-inverted clock in test mode). The generic versions in `modules/spi/deps/` are ordinary logic, so synthesis merged both into a single XNOR gate. In a clock path, a known cell with a known name is needed instead, so that timing constraints and clock tree synthesis can refer to it.

`sources_asic.f` lists `cells/pulp_clock_inverter.sv` and `cells/pulp_clock_mux2.sv` instead: same module names and ports, but each instantiates a fixed IHP cell (`sg13g2_inv_2`, `sg13g2_mux2_2`) marked `(* keep *)`. In the netlist they appear as `u_axi_spi_slave.u_txreg.clk_inv_i.i_clk_inv` and `…clk_mux_i.i_clk_mux`.

## Static timing analysis (pre-layout)

`scripts/sta.tcl` reads the netlist, the liberty files of one corner (standard cells + SRAM macro) and `constraints/soc.sdc`, and writes the reports listed above. `run.sh` calls it once per corner:

| Corner | Liberty | Use |
|--------|---------|-----|
| `typ`  | 1.20 V, 25 °C  | typical silicon (same as synthesis) |
| `slow` | 1.08 V, 125 °C | slow silicon, low voltage, hot: worst case for setup |

The SDC follows the FPGA constraints (`fpga/boards/test/constraints/constraints.xdc`): `sys_clk` 143 MHz (7 ns; FPGA: 100 MHz; the ASIC target was 100 MHz before the [timing optimization](#timing-optimization-crossbar-registers-143-mhz)), `spi_sclk` 25 MHz (FPGA: 50 MHz, see below), asynchronous clock groups, `test_mode_i = 0` (case analysis), same I/O budgets. ASIC additions: clock uncertainty and transition (no clock tree yet), and the electrical environment of the ports. That depends on what is built: for the core alone (synthesis, pre-layout STA, `PADS=0`) a block-level model (inputs driven by `sg13g2_buf_4`, outputs 50 fF); for the whole chip (`PADS=1`) the board behind the pads (inputs with 1 ns edges, outputs 10 pF). The SDC picks the case by checking whether the pad library is loaded.

**Why 25 MHz SPI on the ASIC:** our chip is the SPI slave and the SPI master (microcontroller, Raspberry Pi, USB-SPI adapter, FPGA) sets the clock. SPI has no minimum clock, so 25 MHz is a maximum: every master that runs at 25 MHz or slower works. The output data leaves on the falling SPI edge and the master samples on the next rising edge, so the path clock pad → clock tree → flip-flop → output pad → board (4 ns budget) must fit into half a period. The output pads alone need 2.8 ns (typical) to 4.5 ns (slow corner) at 10 pF; with 50 MHz (10 ns) the slow corner would fail by about 2 ns, with 25 MHz (20 ns) it has 8 ns slack. The FPGA has no pads and keeps 50 MHz.

Before place & route the numbers are estimates:

- **no wires**: only cell delays and pin capacitances count (real wires add delay)
- **ideal clocks**: no clock tree yet; the clock uncertainty in the SDC is the margin for it. Hold results are only meaningful after clock tree synthesis.
- **no buffering**: nets with very high fanout (reset, tie cells, enables) are still driven by a single cell and show huge slews in `06_drv_violations.rpt`. Place & route inserts buffers there.

## Place & route (OpenROAD)

Every place & route stage is its own OpenROAD script (`scripts/or_<stage>.tcl`) and its own `run.sh` stage. Each stage reads the checkpoint of the stage before (`build/pnr/<n>_<stage>.odb`), does one job, and writes its own checkpoint and reports. So every stage can be run, inspected and repeated on its own. Common settings (PDK files, loading/saving, reports) are in `scripts/or_setup.tcl`.

The flow can build two things (`PADS`):

- **Whole chip** (`PADS=1`, default): top level `chip_top` (`chip/chip_top.v`), the core `soc` surrounded by a ring of I/O pads. This is what gets manufactured and bonded into a package. See [Whole chip with I/O pad ring](#whole-chip-with-io-pad-ring-pads1).
- **Core only** (`PADS=0`): top level `soc`, the ports are simple pins at the die edge. Smaller and faster to run; this is how a block (an accelerator, a CPU) is built before it goes into a chip.

The stage descriptions and results below were made with the core only (`PADS=0`); the core is identical in both, so they apply to the whole chip too. The differences with pads are in the pad ring section after stage 9.

To look at a checkpoint in the OpenROAD GUI (from `asic/ihp130`):

```bash
openroad -gui
```

Then in the Tcl console at the bottom of the window:

```tcl
source scripts/or_setup.tcl
load_checkpoint 3_pins        ;# or 1_floorplan, 2_pdn, ...
```

`load_checkpoint` reads the `.odb` (layout, LEF data, netlist) plus the liberty files and the SDC, so the timing views of the GUI work too. (`read_db build/pnr/3_pins.odb` alone shows only the layout.) The PNG images in `build/pnr/reports/<stage>/` are snapshots of the same database; the GUI cannot open them, but any image viewer can.

Useful in the GUI:

| Action | How |
|--------|-----|
| zoom | mouse wheel, or drag a rectangle with the right mouse button |
| fit the whole die | `F` |
| zoom to an area (µm) | `gui::zoom_to 1775 1130 1800 1146` (`PADS=0`: the SPI input pins at the right edge) |
| show / hide layers | "Display Control" panel on the left, under *Layers* |
| details of an object (net, layer, position) | click it, see the *Inspector* panel |
| highlight a whole net | `gui::highlight_net VDD`, remove with `gui::clear_highlights` |
| measure a distance | `k`, then click two points |

To see which cells belong to which top-level module (NPU, PicoRV32, crossbar, ...), load a placed checkpoint and run `source scripts/or_modules.tcl` in the console (takes about 1.5 minutes). Every module gets its own highlight colour, and a table with cells and area per module is printed and written to `build/pnr/reports/modules.rpt`. Synthesis flattens the design, so the module of each cell is reconstructed from the hierarchical net names (an approximation at module borders).

### Stage 1: floorplan

The floorplan decides the "map" of the chip before any standard cell is placed:

1. **Die and core**: a square die (`DIE_SIZE`, default 1800 µm core only, 2480 µm with pads); the core is the inner area for cells, `CORE_MARGIN` (30 µm, with pads 370 µm) away from the edge. The margin stays free for the power ring and pins (or the pad ring, bond pads and seal ring).
2. **Rows and tracks**: the core is filled with rows of `CoreSite` (0.48 × 3.78 µm, from the cell LEF): every standard cell is one row high. `make_tracks` creates the routing grid per metal layer from the tech LEF.
3. **Pad ring** (only with pads): `scripts/or_padring.tcl`, see [Whole chip with I/O pad ring](#whole-chip-with-io-pad-ring-pads1).
4. **SRAM macros**: placed by hand. Both macro types have all signal pins on the bottom edge (Metal2), and the pins must face standard cells.
   - Main SRAMs (784 × 336 µm, 2×): side by side at the top edge of the core, 10 µm from the core edge, orientation R0 (pins towards the standard cells below).
   - DMA FIFO macros (703 × 75 µm, 6× = 3 FIFOs × 2): a band at the bottom of the core, one FIFO per row, right-aligned (the free column on the left connects the logic above and below the band), 100 µm corridor between the two macros of a row. Row 1 (bottom, NPU read FIFO) is mirrored (`MX`, pins on top), then a 100 µm channel of standard cells, row 2 (NPU write FIFO, `R0`, pins down into the channel) and row 3 (data sampler FIFO) back to back with row 2 (`MX`, pins up into the core). Rows 2 and 3 have no pins on their facing edges, so only the two halos (2 × 10 µm) are between them. The two NPU FIFOs share the channel because their logic belongs together; see the lessons in [Effect of the FIFO macros](#effect-of-the-fifo-macros).
    `cut_rows` removes the rows below the macros plus a 10 µm keep-out ring (halo). The distance to the core edge equals the halo, so no narrow strips of rows remain between macro and core edge: such strips would get no power stripe (the power grid stage fails with `PDN-0179`).

#### Routing tracks

Tracks are the "lanes" for wires: a grid of parallel lines per metal layer. The router may only draw wires along these lines. Each layer has a preferred direction, and the directions alternate from layer to layer; a wire changes direction by going through a via to the next layer. `make_tracks` (without arguments) creates the tracks for every routing layer from the pitches in the tech LEF:

| Layer | Direction | Wire width | Min. spacing | Track pitch |
|-------|-----------|-----------:|-------------:|------------:|
| Metal1 | horizontal | 0.16 µm | 0.18 µm | 0.42 µm |
| Metal2 | vertical | 0.20 µm | 0.21 µm | 0.48 µm |
| Metal3 | horizontal | 0.20 µm | 0.21 µm | 0.42 µm |
| Metal4 | vertical | 0.20 µm | 0.21 µm | 0.48 µm |
| Metal5 | horizontal | 0.20 µm | 0.21 µm | 0.42 µm |
| TopMetal1 | vertical | 1.64 µm | 1.64 µm | 3.28 µm |
| TopMetal2 | horizontal | 2.00 µm | 2.00 µm | 4.00 µm |

How the pitch is chosen:

- **At least wire width + minimum spacing** (Metal2–5: 0.20 + 0.21 = 0.41 µm), so wires on neighbouring tracks never violate the spacing rule. The pitch is chosen a bit larger (0.42 / 0.48 µm): vias need a landing pad that is wider than the wire, and a wire next to a via must still keep the spacing.
- **Matching the standard cells**: the vertical pitch 0.48 µm is the width of one placement site, so cell pins line up with the vertical tracks; a cell row is 3.78 µm = 9 × 0.42 µm high, so every row holds exactly 9 horizontal tracks.
- **Metal1 is a special case**: its minimum would allow 0.16 + 0.18 = 0.34 µm, but Metal1 is mostly used *inside* the standard cells (internal wiring, power rails). For routing between cells it uses the same grid as the other layers (0.42 / 0.48 µm), so all layers share one grid.

Why tracks are needed:

1. **Correct by construction**: wires on tracks keep the minimum spacing automatically; the router does not have to check every wire against every other wire.
2. **Speed**: the router searches a grid (a graph) instead of continuous coordinates, which is fast even for 60,000 nets.
3. **Reachable pins**: cell pins sit on track positions. The SRAM pins do not match the 0.48 µm grid (warning `MPL-0002`: 11 of 348 pins on a track), so the router reaches the others with short detours.

#### Background: the metal stack

The transistors are all in one plane at the bottom of the chip. Millions of connections between them cannot be drawn in one plane without crossing, so wires are stacked in several metal layers above the transistors, separated by insulator and connected by vias. More layers mean more routing space and smaller chips, but every layer costs extra masks and process steps.

- **The number of layers** is decided by the foundry (IHP) when it defines the process. Some processes offer options (e.g. 4–8 layers) that the customer chooses and pays for; IHP SG13G2 has one fixed stack: 5 thin layers (Metal1–5) for signals and 2 thick top layers (TopMetal1/2) for power distribution and RF parts such as inductors (SG13G2 is a BiCMOS/RF process).
- **Minimum width and spacing** are design rules from the foundry: limits of lithography and etching, yield, and reliability (current density, electromigration). They are in the design rule manual and are checked by DRC.
- **Track pitch** is set by whoever builds the digital library and routing setup (here IHP, in the tech LEF): a routing grid that respects the design rules and fits the standard cell dimensions.

Result (typ netlist, core only):

| | |
|---|---|
| Die / core area | 3.24 mm² / 3.02 mm² |
| SRAM macros | 2 × 0.264 mm² (main SRAMs) + 6 × 0.053 mm² (FIFO macros) |
| Standard cells | 33,644, 0.61 mm² |
| Utilization (all cells / core) | 48 % |
| Utilization (standard cells / free core area) | 28 % |

Around 40–60 % standard cell utilization leaves room for buffers (repair) and for the wires; our 28 % is low: the die is larger than this design needs. Warning `MPL-0002` is expected (see routing tracks above).

### Stage 2: power grid (pdn)

Every cell needs VDD and VSS. Power comes in from outside and travels down through the metal stack to the transistors:

| Part | Layer | Purpose |
|------|-------|---------|
| Ring around the core | TopMetal1 + TopMetal2, 5 µm wide | collects the power from outside (later: from the pads) |
| Stripes, pitch 75.6 µm | TopMetal1 (vertical), TopMetal2 (horizontal), 2.2 µm wide | distribute it across the core with low resistance |
| Via stacks | Metal2 … Metal5 | bring it down |
| Rails | Metal1, 0.44 µm, along every row | the cells touch them with their VDD/VSS pins |
| SRAM connection | via stacks TopMetal2 → Metal4 | the SRAM power pins (`VDD!`, `VSS!`, `VDDARRAY!`) are vertical Metal4 stripes; the TopMetal2 stripes cross them |
| FIFO macro connection | own Metal5 stripes (horizontal, 2 µm, VDD and VSS every 15 µm) over each FIFO macro, vias down to Metal4 and up to TopMetal1 | the FIFO macros are only 75 µm high and `VDDARRAY!` covers only a 21 µm strip: the TopMetal2 stripes (75.6 µm apart per net) could miss it. Checked: every FIFO macro has 32–64 vias on `VDDARRAY!` |

Steps in `scripts/or_pdn.tcl`:

1. **`global_connect`**: the netlist from synthesis has no power nets. This connects every power pin to `VDD` or `VSS` by pin name (`VDDARRAY!` of the SRAM joins `VDD`: same 1.2 V supply).
2. **Core grid**: `define_pdn_grid`, then `add_pdn_ring`, `add_pdn_stripe` (rails with `-followpins`, stripes) and `add_pdn_connect` (where vias go). `-pins` makes the top-layer shapes the power pins of the design: the place where power enters.
3. **SRAM grids**: a macro grid per main SRAM, only via stacks from the TopMetal2 stripes down to Metal4; a macro grid per FIFO macro with its own Metal5 stripes (see the table above).
4. **`pdngen`** builds everything.
5. **`check_power_grid`**: every shape of VDD/VSS must be connected to the pins.

With pads, the grid has no `-pins`: power enters through the VDD/VSS pads. `scripts/or_pad_straps.tcl` then connects every VDD/VSS pad to the core ring with a strap (see the pad ring section).

Result (core only): all shapes connected; about 3,600 via stacks per net from the Metal1 rails to TopMetal1, 680 (VDD) / 544 (VSS) via stacks into the main SRAMs and 1,072 / 1,200 vias into the FIFO macros. The stripe pitch is a trade-off: more stripes mean less voltage drop (IR drop), but take routing space away from the signal wires.

### Stage 3: I/O pins (pins)

Places the 16 signal ports of the SoC (clock, reset, test mode, SPI, trap) on the die edge. A pin is a small metal shape at the edge where a signal enters or leaves (later: where the wire to the pad ring connects).

Chicken-and-egg problem: good pin positions need the positions of the connected cells, and placement needs the pin positions. Solved like OpenROAD-flow-scripts (ORFS stages `3_1_place_gp_skip_io` and `3_2_place_iop`):

1. **No pins along the macros**: the macros block Metal1–4. For every macro next to a core edge, that edge along the macro (plus halo) is excluded: the top edge above the main SRAMs (and part of the left edge), the bottom edge below the FIFO macros (and three pieces of the right edge).
2. **`global_placement -skip_io`**: a rough placement that ignores the pins. Now we know roughly where the logic of each port is. (Only a first guess: cells still overlap; the placement stage places everything again.)
3. **`place_pins`**: every pin on the edge, close to its cells. Layer by preferred direction: Metal3 (horizontal) on the left/right edge, Metal2 (vertical) on the top/bottom edge, on the routing tracks, at least 2 tracks apart.
4. Report `pins.rpt`: edge, layer and position of every pin.

Result (sum of the I/O wire lengths 14.95 mm):

| Pins | Edge | Where |
|------|------|-------|
| `spi_sclk_i`, `spi_cs_i`, `spi_sdi0..3_i`, `spi_mode_o[1:0]`, `spi_sdo0..3_o`, `test_mode_i`, `cpu_trap_o` | right | y ≈ 977–1292 µm |
| `rst_ni` | right | y ≈ 205 µm |
| `clk_i` | bottom | x ≈ 967 µm, in the corridor between the FIFO macros |

With pads (`PADS=1`) this stage does nothing: every port already sits on its pad (floorplan stage). The pads are placed by hand, grouped by function (see the pad ring section); there the logic follows the pads, here the pins follow the logic.

### Stage 4: placement (place)

Every standard cell gets its final position, in two steps (ORFS `3_3_place_gp` and `3_5_place_dp`):

1. **Global placement** (`global_placement`): where roughly? Same algorithm as the helper placement in the pins stage, now with the pins fixed: wires pull connected cells together, density pushes crowded cells apart (target density 0.7: free space for wires and for buffers added later).
2. **Detailed placement** (`detailed_placement`, `optimize_mirroring`): exactly where? Every cell moves as little as possible to a legal position: inside a row, on a site, no overlaps, in the row's orientation. Now the cells' VDD/VSS pins touch the rails. `check_placement` confirms it.
3. **Timing with estimated wires**: `estimate_parasitics -placement` estimates every wire from the cell positions (resistance and capacitance per µm: calibrated averages for signal and clock wires from ORFS `setRC.tcl`, see stage 9), then STA runs again.
4. **IR drop** (`analyze_power_grid`): the voltage at every node of the power grid, with the cells' power from STA (default switching activity).

Results:

| | Value |
|---|---|
| Legalization | all 33,644 cells placed; average move 2.8 µm, max 90.3 µm |
| Wire length (HPWL) | 1.34 m after global placement, 1.41 m after legalization and mirroring |
| Setup slack (typ) | −144.4 ns (pre-layout STA: −20.3 ns) |
| Hold slack (typ) | −0.54 ns (no clock tree yet) |
| IR drop VDD / VSS | 5.4 mV / 9.0 mV worst case (0.45 % / 0.75 % of 1.2 V), total power 70 mW |

- **Timing got worse**: the wires add resistance and capacitance. The worst path starts at the reset input driving 3,477 loads (41.0 ns) and an inverter driving 111 loads (77.9 ns). The repair stage (buffer trees) fixes this.
- **IR drop is far below the usual 5 % limit**: the power grid is stronger than needed; fewer stripes would leave more room for signal wires. (The power estimate uses default switching activity.)
- **The cells cluster below the main SRAMs** and reach down through the corridor between the FIFO macros into the channel (DMA logic next to the FIFO pins); large areas on the left and right stay empty: the die is larger than this design needs.

To see the IR drop map: open `4_place` in the GUI, run `analyze_power_grid -net VDD` in the console (after `set_pdnsim_net_voltage -net VDD -voltage 1.2`), then *Heat Maps → IR Drop*.

### Stage 5: repair (repair)

After placement some outputs drive hundreds of loads spread over the die. Every cell output has electrical limits from the liberty file: max capacitance (load it may drive), max slew (how slow its edges may become) and max fanout. `scripts/or_repair.tcl` fixes them (ORFS `3_4_place_resized`):

1. **Timing before repair** (`reports/5_repair_before/`), with estimated wires.
2. **`buffer_ports`**: a buffer behind every input port and in front of every output port. Nets driven directly by a port (e.g. `rst_ni` → thousands of flip-flops) are otherwise not repaired.
3. **`repair_tie_fanout`**: synthesis created one tie-high and one tie-low cell for the whole chip. Every constant input now gets its own tie cell next to it.
4. **Buffers at the SRAM macro outputs** (320: 2 × 64 main SRAM + 6 × 32 FIFO outputs): a `sg13g2_buf_4` right in front of every macro output pin, 15 µm from the macro edge (outside the 10 µm halo), marked `dont_touch`. A macro output may only drive 0.06 pF, and the wire from a macro to its logic can make a long detour around the macros. The placer and `repair_design` do not see such detours (they estimate every wire as a straight Steiner tree), so without the buffers the macro outputs had max-capacitance violations after global routing. Their power pins are connected (`global_connect`) before `dont_touch` is set, because `global_connect` skips `dont_touch` cells (warning `ODB-0383`, suppressed in `or_setup.tcl`).
5. **`repair_design -slew_margin 20 -cap_margin 20`**: buffer trees on nets with too many or too distant loads, stronger cells where needed. The margins make it repair as if the limits were 20 % tighter: the real routes are longer than the estimate, and without margins up to 112 SRAM inputs (slew limit 0.48 ns) were above the limit after global routing. The same margins are used in the repair after global routing (`or_grt.tcl`).
6. **Detailed placement again** (the new cells need legal positions), then timing again.
7. **`global_connect`**: the new cells' VDD/VSS pins are put on the power nets (the rules from the pdn stage are stored in the checkpoint). Every stage that adds cells does this.

Results (typical corner, estimated wires, core only):

| | After placement | After repair |
|---|---|---|
| Worst setup slack | −144.4 ns | **−6.85 ns** |
| Total negative slack | −301,314 ns | −3,904 ns |
| Max slew / max cap violations | 18,056 / 400 | 9 / 0 |
| Worst hold slack | −0.54 ns | −0.54 ns (fixed after CTS) |
| Standard cells | 33,644 | 42,503 |
| Std cell utilization (core − macros) | 27.8 % | 31.0 % |

- **4,734 buffers in 1,117 nets**, plus the 320 macro output buffers: the high-fanout nets are now buffer trees (each buffer drives at most about 8 loads).
- **3,794 tie cells** (about 4 % of the standard cell area): the IHP library has no flip-flop without reset, so synthesis uses reset flip-flops with `RESET_B` tied to 1 for the 3,276 registers without reset. Each of them now has its own tie-high cell.
- **The worst path is now real logic**: about 58 logic cells and 19 buffers in a row (16.5 ns), no more single slow stages. Fixing it is the job of `repair_timing` (after CTS) or of the RTL (pipelining).
- **9 slew violations remain**, all at mask inputs (`A_BM`) of the main SRAMs, up to 0.54 ns against the tight 0.48 ns limit: one byte enable drives the 8 mask pins of its byte, spread along the macro edge, and with the calibrated wire resistance the far pins see slow edges. Small and not critical for timing; they stay until the end (stage 9: 1–2 at the typical corner).

### Stage 6: clock tree synthesis (cts)

Until now the clocks were ideal: the edge reaches all flip-flops at the same moment. CTS builds a tree of clock buffers from each clock pin to every flip-flop, with low skew (the clock arrives everywhere at nearly the same time) and sharp edges. `scripts/or_cts.tcl` (ORFS `4_1_cts`):

1. **`clock_tree_synthesis`**: one tree per clock net. Nearby flip-flops are grouped into clusters (up to 8, one buffer each), the clusters are connected by an H-tree. The IHP library has no special clock buffers: `sg13g2_buf_8` is used. The SPI clock tree is built behind the fixed clock inverter / mux cells.
2. **Real clocks in STA** (`use_real_clocks` in `or_setup.tcl`): `set_propagated_clock`, and the clock uncertainty is reduced from 0.25 ns to 0.1 ns. In the SDC, 0.25 ns covers jitter *and* the expected skew of the future tree; now the real skew is computed, so only jitter and a margin remain. (With 0.25 ns, hold repair inserts 2,516 delay buffers instead of 247: the skew counted twice.) Every later stage calls `use_real_clocks` after loading, because `load_checkpoint` reads the SDC with ideal clocks again.
3. **`repair_clock_nets`**, detailed placement, reports: clock tree, latency, skew, timing before `repair_timing`.
4. **`repair_timing -setup -hold`**: hold first (delay buffers on paths that are too fast, 0.05 ns margin), then setup (stronger cells on the slow paths, without breaking hold).
5. Detailed placement, `global_connect`, final timing.

Results (typical corner, estimated wires):

| | After repair | After CTS | After `repair_timing` |
|---|---|---|---|
| Worst setup slack | −6.85 ns | −6.72 ns | **−0.644 ns** |
| Worst hold slack | −0.54 ns (ideal clock) | −0.37 ns | **+0.039 ns** |
| Setup / hold violating endpoints | | 1,504 / 327 | 7 / 0 |
| Standard cells | 42,503 | | 44,013 |
| Std cell utilization (core − macros) | 31.0 % | | 32.5 % |

- **Clock trees**: 1,028 clock buffers (`sg13g2_buf_8`), 161 dummy loads (balance the load of clock nets). `sys_clk`: 6,213 sinks (6,199 flip-flops and 14 macro clock pins) in 785 clusters, 4–5 buffer levels, latency 0.80–1.12 ns, **skew 0.31 ns** (worst pair: flip-flop → data sampler FIFO macro; the 14 macro clock pins have their own small tree and get the edge earliest).
- **Setup at 100 MHz is not quite met**: `repair_timing` resized 168 cells and inserted 71 buffers on the worst paths; 7 endpoints remain, worst −0.64 ns (warning `RSZ-0062`: unable to repair all setup violations). These are the long logic paths of the repair stage; the repair after global routing tries again.
- **Hold**: 247 delay buffers on 327 endpoints that were too fast.
- Module table after CTS (`scripts/or_modules.tcl`): the clock tree is 1.8 % of the area.
- **Clock power**: the clock tree buffers use **20 % of the power** (15.2 of 76 mW, typical corner, `report_power` with default activities), with only 1.8 % of the area: the clock switches every cycle, normal signals much less often. The flip-flops (49 %) also spend most of their internal power on their clock input.
- **Clock routing** comes in the routing stage: clock nets are usually routed with special rules (wider wires or extra spacing, higher layers) so they are robust against crosstalk.

#### Which corner? (`./run.sh corners`)

All place & route stages optimize at the typical corner only. "Timing met" always means "met at which corner": slow silicon at low voltage and high temperature is the worst case for setup, fast silicon at high voltage and low temperature the worst case for hold. `scripts/or_corners.tcl` loads `6_cts` with the liberty files of one corner (`PNR_CORNER`, set by `run.sh`) and only reports:

| Corner | Setup WNS | Setup violating endpoints | Hold WNS | Hold violating endpoints | Power |
|---|---|---|---|---|---|
| typ (1.20 V, 25 °C) | −0.644 ns | 7 | +0.039 ns | 0 | 76 mW |
| fast (1.32 V, −40 °C) | +2.95 ns | 0 | **+0.006 ns** | 0 | 99 mW |
| slow (1.08 V, 125 °C) | **−6.82 ns** | 2,499 | +0.023 ns | 0 | 60 mW |

- **Hold at the fast corner** is met, but only by 6 ps: the hold margin of 0.05 ns at typ was just enough.
- **Setup at the slow corner** fails by 6.8 ns: in the worst case the design runs at about 59 MHz, not 100 MHz. The same logic paths are about 1.6× slower than at typ.
- Repairing at all corners at once (multi-corner analysis) belongs to the final STA after routing.

To see the clock tree in the GUI: before routing it has no wires yet, only logical connections, so the GUI draws it as flylines (straight lines from a driver to its loads) of highlighted nets. Open `6_cts` and run in the console:

```tcl
source scripts/or_setup.tcl
load_checkpoint 6_cts
use_real_clocks            ;# timing views with the real clock tree
estimate_wires

gui::clear_highlights -1
foreach n [[ord::get_db_block] getNets] {
   if {[$n getSigType] ne "CLOCK"} continue
   if {[string match *leaf* [$n getName]]} {
      gui::highlight_net [$n getName] 1   ;# leaf nets: buffer -> ~8 flip-flops
   } else {
      gui::highlight_net [$n getName] 0   ;# upper tree levels
   }
}
```

Then untick *Instances* in *Display Control*. `gui::clear_highlights 1` hides the leaf nets and leaves only the tree shape: the line from the `clk_i` pin to the root, then stars (one buffer driving the next level) over the whole die, and a separate branch to the SRAM clock pins. *Windows → Clock Tree Viewer → Update* shows the same trees with the latency on the vertical axis; the height of the band of sinks at the bottom is the skew.

### Stage 7: global routing (grt)

The plan for the wires. The core is divided into a coarse grid of tiles (gcells, each spanning many tracks); for every net (one driver and all inputs connected to it) the global router decides which gcells and which layers its wire passes through. The exact wires on the tracks follow in detailed routing, which uses this plan (route guides). `scripts/or_grt.tcl` (ORFS `5_1_grt`):

1. **Routing layers**: signals and clocks on Metal2–Metal5. Metal1 is used inside the cells (the router only uses it to reach the pins), TopMetal1/2 carry the power grid. `set_global_routing_layer_adjustment 0.1`: only 90 % of the tracks count as capacity, the rest is a reserve for detailed routing.
2. **`global_route`**: every net gets a path through the gcells. Congestion = more wires want to pass a gcell than it has tracks (demand > capacity); the excess is the overflow, which the router removes by detours in iterations.
3. **Timing with the planned wires**: `estimate_parasitics -global_routing` uses the routed length and the actual layers of every net, instead of one average layer.
4. **Repair again**: `repair_design` (with the 20 % margins, see repair) and `repair_timing` with the better wire data (margins: setup 0.1 ns, hold 0.15 ns, see stage 9); incremental routing (`-start_incremental` / `-end_incremental`) only reroutes the nets that change.
5. **Antennas**: during manufacturing, metal connected only to a gate collects charge from the plasma etching and can damage the thin gate oxide. `repair_antennas` fixes violations with jumpers (a short detour to a higher layer, so the long lower piece is not connected to the gate while it is etched) and diodes (`sg13g2_antennanp`, drains the charge); `check_antennas` verifies.
6. Final timing, `global_connect` for the new cells, route guides (`7_grt.guide`).

Results (typical corner, core only):

| | After CTS (estimated wires) | Global routing, before repair | After repair + antennas |
|---|---|---|---|
| Worst setup slack | −0.644 ns | −1.323 ns | −0.434 ns (TNS −1.4 ns) |
| Worst hold slack | +0.039 ns | −0.124 ns | +0.143 ns |
| Standard cells | 44,013 | | 44,364 |

- **No congestion**: overflow 0 on all layers. Usage of the routing capacity: Metal2 23 %, Metal3 20 %, Metal4 4 %, Metal5 2 % (the router prefers the low layers: short connections, fewer vias). The density 0.7 from placement left enough room.
- **Wire length**: 2.91 m in 44,181 nets, about 1.5× the half-perimeter estimate (1.94 m): real wires go around corners, through Steiner points, to every pin.
- **Timing got worse with the planned routes** (−1.32 ns before repair): the estimate from placement (average values, ideal lengths) was optimistic. `repair_timing` resized 115 cells and inserted 115 buffers; 178 hold buffers bring hold to +0.143 ns (margin 0.15 ns, for the SRAM inputs after extraction, see stage 9). About −0.4 ns remains on a few endpoints (warning `RSZ-0062`): the long paths cannot be fixed by resizing and buffering alone.
- **Antennas**: 91 violations after routing, fixed with 106 jumpers and 56 diodes in a few iterations; 0 remaining.
- Remaining DRV: 8 slew violations at SRAM mask pins (see repair, up to 0.55 ns vs. 0.48 ns), no capacitance violations. The max fanout limit (8, `default_max_fanout` in the liberty file) is exceeded by a CTS buffer (fanout 16; clock nets are not repaired by `repair_design`) and by two macro output buffers (fanout 13 and 12; they are `dont_touch`).

### Stage 8: detailed routing (drt)

Global routing only planned the wires (which gcells and layers each net uses). Detailed routing (TritonRoute) draws the real wires on the tracks, with vias, following all design rules (width, spacing, via enclosure, ...). `scripts/or_drt.tcl` (ORFS `5_2_route` and `5_3_fillcell`):

1. **`detailed_route`** on Metal2–Metal5 (`set_routing_layers`, as in global routing), with the route guides stored in the `7_grt` checkpoint. It works in iterations: the first pass routes everything and leaves design rule violations, the next passes rip up and reroute the wires around each violation until none are left. Log: `Number of violations = ...` per iteration; remaining violations in `drc.rpt`.
2. **Antennas with the real wires**: `check_antennas`; while violations are left (at most 5 rounds): `repair_antennas` (diodes) and `detailed_route` again for the changed nets. A final check prints a warning if violations remain.
3. **Filler cells** (`filler_placement`): the manufacturing rules need continuous wells and power rails along every row, so every gap between the cells is filled: larger gaps with decoupling cells (`sg13g2_decap_8`, `_4`: small capacitors between VDD and VSS, a local charge reservoir for the current peaks at the clock edges), the smallest with plain fillers (`sg13g2_fill_2`, `_1`). Fillers have no signal pins, so the routing is not affected. `report_stage` lists them separately.
4. Checkpoint `8_drt.odb`. Timing with the real wires follows with extraction in the next stage (the router changes the wires only slightly compared to global routing).

Detailed routing is the slowest stage and the only one that runs on several threads (`THREADS`, default all CPU cores).

Results (typical netlist, 24 threads each, both runs in parallel):

| | Core only (`PADS=0`) | Whole chip (`PADS=1`) |
|---|---|---|
| Design rule violations: first iteration → final | 33,697 → **0** | 35,545 → **0** |
| Antenna violations after routing → final | 52 → **0** (88 + 2 diodes, 2 rounds) | 41 → **0** (70 + 1 diodes, 2 rounds) |
| Wire length (detailed) | 2.24 m | 2.22 m |
| Vias | 320,298 | 321,115 |
| Standard cells (with diodes) | 44,454 | 44,591 |
| Filler cells | 123,088 (1.31 mm²) | 123,040 (1.31 mm²) |
| Runtime / peak memory | 23 min / 5.9 GB | 25 min / 5.9 GB |

- **Clean routing** (as far as the router checks): no design rule and no antenna violations left, also at the SRAM macros, whose pins mostly lie off the routing tracks (warning `MPL-0002` in the floorplan). The first iteration leaves about 35,000 violations, the next iterations remove them.
- **Not the final DRC**: the router skips some via enclosure rules of the tech LEF (warning `LEF58_ENCLOSURE with no CUTCLASS is not supported` for Via1–4, TopVia1–2 and Cont). The final check is the KLayout DRC with the IHP rule deck in the GDS stage.
- **Wire length 2.2 m**, about 25 % shorter than the global routing estimate (2.9 m): the global router counts gcell-to-gcell distances, the detailed router draws the real, shorter paths inside the gcells.
- **Antennas need the real wires**: after global routing all antennas were fixed on the planned wires, but the real wires create new ones (52 / 41 nets). Most are fixed in the first round, the last 2 / 1 nets in a second round.
- **Runtime**: most of the time is the first routing pass (17–19 min); each antenna round reroutes the changed nets (1–2 min per round).

### Stage 9: extraction and final timing (final)

Until now every wire was estimated. Now the wires exist: **extraction** (OpenRCX) computes the resistance and capacitance of every wire piece from its real geometry (width, length, layer, distance to the neighbours: coupling capacitance), with the extraction rules of the technology (`IHP_rcx_patterns.rules`, from ORFS, see [Required tools](#required-tools)). The result is a SPEF file, the standard input for sign-off timing. `scripts/or_final.tcl` (ORFS `6_report`), one run per corner (`./run.sh final`: typ, fast, slow):

1. Load `8_drt`, real clocks; `extract_parasitics` (8 s for 44,000 nets), `write_spef` / `read_spef`.
2. Timing with the extracted parasitics: `summary.rpt` (setup/hold, violating endpoints, slew/cap violations, max. frequency), worst setup and hold paths, design rule violations.
3. Power with the extracted wire capacitances (default switching activity).
4. Typical corner only: IR drop with this power, final netlist `9_final.v`.

The stage only reports, it changes nothing in the layout.

**First lesson: the wire estimate was too optimistic.** The first extraction of a layout from the earlier flow gave −2.2 ns setup slack at the typical corner, where the global routing estimate had shown −0.04 ns. Up to then, the flow estimated wire resistance and capacitance from the tech LEF (`set_wire_rc -layer Metal3`); these values were too low, so placement, repair and CTS optimized against wires that were too fast. ORFS has calibrated values for IHP (`setRC.tcl`): on the same layout they estimated −2.6 ns, close to the extraction. The flow now uses them in all stages before routing (`set_wire_models` in `or_setup.tcl`). Result after a new run from placement (with the hold margins below): −0.35 ns (whole chip, then 2200 µm die) / −0.14 ns (core only) instead of −2.2 ns at the typical corner. All stage results above are from this run. With the realistic wires the earlier stages look worse than before (e.g. setup after CTS −0.64 ns instead of +0.02 ns), but their numbers now predict the result after routing.

**Second lesson: hold at the SRAM inputs.** With the real wires, a few SRAM inputs (data and address of the FIFO and exec SRAM macros, hold time 0.4–0.5 ns) missed hold by up to 0.06 ns at the fast corner. The last repair before routing (`or_grt.tcl`) now uses larger margins: `-hold_margin 0.15 -setup_margin 0.1` (CTS stage: 0.05 ns).

Results (whole chip, `PADS=1`, 2480 µm die, extracted parasitics, `sys_clk` target 7 ns = 143 MHz, after the [timing optimization](#timing-optimization-crossbar-registers-143-mhz)):

| Corner | Setup WNS | Violating endpoints | Hold WNS | Max. frequency `sys_clk` | Slew / cap violations | Power |
|---|---|---|---|---|---|---|
| typ (1.20 V, 25 °C) | **+0.31 ns** | 0 | +0.042 ns | **149.5 MHz** | 0 / 0 | 104 mW |
| fast (1.32 V, −40 °C) | +2.13 ns | 0 | +0.024 ns | 228 MHz | 0 / 0 | 131 mW |
| slow (1.08 V, 125 °C) | **−3.66 ns** | 3,691 | +0.007 ns | **93.9 MHz** | 0 / 0 | 82 mW |

IR drop (typ, whole chip): 28.3 mV VDD / 24.9 mV VSS (2.36 % / 2.07 %). Before the timing optimization (10 ns target): typ −1.20 ns (89.3 MHz), slow −7.73 ns (56.4 MHz), 17 slew violations at the slow corner; core only (`PADS=0`, 1800 µm die): typ 98.7 MHz, slow 62 MHz; SPI outputs (25 MHz, typ, 2200 µm die): +10.6 ns slack.

- **Hold is met at all corners**: the chip works at any clock frequency up to its setup limit.
- **143 MHz is met at the typical corner**, with a small margin (149.5 MHz). The slowest paths now run inside the NPU (read FIFO SRAM → NPU stub → write FIFO SRAM, see the timing optimization).
- **Slow corner: 93.9 MHz guaranteed.** The same paths are about 1.6× slower there. Repair runs at the typical corner only; a chip that must run at 143 MHz in the worst case needs a multi-corner repair and more pipeline stages.
- **No slew violations** at any corner (before: 17 at the slow corner, at SRAM inputs and weak gates).

### Stage 10: sign-off (lec, gds, drc, lvs)

The stages after `final` build the GDS for the foundry and check it (how they work: [Run](#run)). Results of a complete run from `synth` to `report` (whole chip, 2480 µm die, commit `f0c1166`, after the [timing optimization](#timing-optimization-crossbar-registers-143-mhz)):

| Check | Result |
|---|---|
| DRC (PDK minimum rule set, 82 rules) | **0 violations** |
| LEC (synthesis netlist vs. `9_final.v`) | **equivalent**, 36,085 partitions proved |
| LVS (GDS vs. `9_final.v`, pads and SRAMs as black boxes) | **match**, all 58 circuits (chip and 57 cell types) |

The way to a clean DRC:

| Run | Change | Violations |
|---|---|---|
| 1 | die 2480 µm with bond pads and seal ring space | 1,426: `TV2.a/b` 1,414 (pad straps), `M2Fil.h`/`M3Fil.h`/`M4Fil.h` 12 windows (density) |
| 2 | no strap vias where the VDD pad has its own pins on both top metals; denser metal fill (`kl_fill.py`) | 18 (`TV2`, all where the west straps meet the core ring) |
| 3 | no strap vias where the net already has a via (placed by `pdngen`) | **0** |
| 4 | timing optimization: more cells in the centre of the core, less room for Metal2 fill | 1: `M2Fil.h` (centre window 22.6 % Metal2, rule ≥ 25 %) |
| 5 | Metal2 fill with rectangles instead of small squares (`kl_fill.py`) | **0** (centre window 33.5 %; Metal2 whole chip 56.1 %, rule ≤ 60 %) |

- **LEC** found exactly one failed partition when one NAND gate in `9_final.v` was replaced by a NOR on purpose: the check does find errors.
- **LVS** first left two differences on the chip level: the substrate ties of the seal ring and of the pad ring (`ptap1`), which the OpenROAD netlist cannot contain. They are removed on the chip level (`lvs_deck.py`), then the netlists match.
- **Runtimes** on a 48-core server (three runs): `lec` 30–50 min, `gds` 30–60 min, `drc` 1–2.5 h, `lvs` 1–2.5 h; together about 3–6 h. They vary with the load of the server.

### Whole chip with I/O pad ring (PADS=1)

A chip is connected to its package by bond wires: thin gold or aluminium wires from a square of top metal on the chip to the package leads. The chip's transistors are tiny and run at 1.2 V; the outside world has long board wires, 3.3 V logic and electrostatic discharges (touching a pin can mean several kV). So every signal and every supply goes through an **I/O pad cell** at the die edge (IHP `sg13g2_io` library):

| Part of a pad cell | Purpose |
|---|---|
| bond area (`pad` pin, top metal) | where the bond wire lands (added with the bond pads in the GDS stage) |
| ESD protection | diodes/clamps that drain an electrostatic discharge to the supply rails |
| output driver (`sg13g2_IOPadOut4mA`, `…16mA`, `…30mA`) | drives the board wire at 3.3 V; 4, 16 or 30 mA (stronger = faster edges for large loads, more switching noise; same cell size) |
| input receiver (`sg13g2_IOPadIn`) | turns the 3.3 V signal into a 1.2 V core signal (level shifter) |
| supply rails `vdd`, `vss`, `iovdd`, `iovss` | run through every pad cell |

Pads are 80 µm wide and 180 µm deep. Neighbouring pad cells touch (**abutment**), so their four supply rails join into four rings around the chip: `VDD`/`VSS` (core, 1.2 V) and `IOVDD`/`IOVSS` (pad drivers, 3.3 V; separate, so the switching noise of the drivers stays out of the core supply).

**`chip/chip_top.v`** (written by hand): ports identical to `soc`, one pad per port (inputs `sg13g2_IOPadIn`, all outputs `sg13g2_IOPadOut30mA`, see the output pad choice below), and the core `soc i_soc`. `link_design chip_top` flattens it: core cells and nets get the prefix `i_soc/`.

**`scripts/or_padring.tcl`** (OpenROAD ICeWall, sourced by the floorplan stage):

1. `make_io_sites`: one pad row along each die edge (like the standard cell rows, but for pads).
2. `place_pad`: 16 signal pads by hand, on the edges where the pin stage put their pins (SPI at the top between the SRAMs, SPI inputs and mode outputs left, clock and reset right, trap at the bottom). Plus on **every edge one VDD, VSS, IOVDD and IOVSS pad** (16 power pads): short current paths, and every signal has a supply pad nearby for its return current.
3. `place_corners`, `place_io_fill`: corner cells (180 × 180 µm) and pad fillers (1–50 µm) close the gaps, so the rails are continuous.
4. `connect_by_abutment`: creates the four ring nets, renamed to `VDD`, `VSS`, `IOVDD`, `IOVSS`.
5. `place_io_terminals */pad`: every chip port sits on the bond area of its pad. The supply ports get one pin on each of their four power pads (created in the script; `place_io_terminals` only handles signals).

**`scripts/or_pad_straps.tcl`** (sourced by the pdn stage): one **strap** per VDD/VSS pad, a 20 µm wide piece of top metal from the pad's `vdd`/`vss` rail (TopMetal1, 140–178 µm from the die edge) to the core ring (VDD outside at about 214–219 µm, VSS inside at about 221–226 µm). The path of the supply: bond wire → VDD pad → `vdd` rail of the pad ring → strap → VDD core ring → stripes → rails → cells.

- **Why by hand:** `add_pdn_ring -connect_to_pads` should create these straps. With the IHP pads it plans them (debug output: about 310 connections) but creates none: the pad LEF blocks TopMetal1 over the whole pad (`OBS`), including the area above its supply pins, so no via may be placed there. `check_power_grid` and the IR drop analysis did not notice the missing metal.
- **Layer choice:** a strap must not cross metal of the other net on its own layer. VDD straps cross the pad's `vss` band (TopMetal1), so they run on TopMetal2 with a via array onto the pad rail. VSS straps cross the VDD ring, so they use the layer the ring on that side is *not* on (north/south: TopMetal1, east/west: TopMetal2). Via arrays (`TopVia2`) where the strap changes layer.
- **Position:** the first place along the pad (20 µm wide) without stripes of the other net; the script reads pin and ring positions from the database.
- **Check:** the stage stops if a VDD/VSS pad has no strap. Log: `Strap pad_vdd_n VDD side N: TopMetal2, depth 140.0-219.1 um, 90 vias`, … `Pad straps: 8`.

To see a strap: `load_checkpoint 2_pdn`, `gui::zoom_to 480 120 600 240` (VDD pad on the south edge).

Changes in the other stages with pads: die 2480 µm and core margin 370 µm (70 µm seal ring space + 70 µm bond pads + 180 µm pads + 50 µm for the power ring and the wires from the pads; the core keeps its size), the PDN ring is connected to the pad rails by straps instead of being the supply pins, the pin stage is skipped, and all timing and power includes the pad cells (corner `PNR_CORNER` also selects the pad library: 3.3 V typ, 3.0 V slow, 3.6 V fast).

Results, core only vs. whole chip (typical corner):

| | Core only (`PADS=0`) | Whole chip (`PADS=1`) |
|---|---|---|
| Die area | 1.8 × 1.8 mm = 3.24 mm² | 2.48 × 2.48 mm = **6.15 mm²** |
| Core area | 3.02 mm² | 3.02 mm² |
| Pad ring cells | – | 161 (32 pads, 4 corners, 125 fillers), 1.45 mm² |
| IR drop VDD / VSS (after placement) | 5.4 mV / 9.0 mV | **19.7 mV / 17.8 mV** (1.6 % / 1.5 %) |
| Power (after placement) | 70 mW | 77 mW |
| Setup slack: place / repair / CTS | −144.4 / −6.85 / −0.644 ns | −163.1 / −6.49 / −1.314 ns |
| Setup slack: grt before / after repair | −1.323 / −0.434 ns | −2.210 / −1.748 ns |
| Hold slack after grt | +0.143 ns | +0.121 ns |
| Setup slack / max. frequency after extraction (stage 9) | −0.14 ns / 98.7 MHz | −1.20 ns / 89.3 MHz |
| Wire length (global routing) | 2.91 m | 2.89 m |
| Antenna violations → fixed (grt) | 91 → 0 | 120 → 0 |
| Standard cells after grt | 44,364 | 44,421 |
| Port environment (SDC) | inputs driven by `sg13g2_buf_4`, outputs 50 fF | inputs 1 ns edges, outputs 10 pF (board) |
| SPI outputs (25 MHz, 30 mA pads, 10 pF, stage 9, 2200 µm die) | – | pad delay 2.9 ns, slack +10.6 ns (slow corner: 4.7 ns, +7.5 ns) |
| Max slew / cap violations after grt | 8 / 0 (SRAM mask pins) | 5 / 0 (SRAM mask and data pins); no output pad violations (typ and slow) |

- **Half of the die is chip edge** (pad ring, bond pads, seal ring space; the core is 3.02 of 6.15 mm²): for a small design the pads, not the logic, set the chip size ("pad limited"). With 32 pads the ring could not be much shorter anyway.
- **IR drop several times higher** (VDD 3.6×, VSS 2×): without pads the whole ring was the supply; now the current enters only at the four VDD and four VSS pads and flows through the straps and the core ring. Still below the usual 5 %. Caution: the IR analysis also reported plausible numbers *before* the straps existed (it places its voltage sources at the supply ports and apparently does not need a metal path from there), so it does not prove that the pads are connected. The straps are verified by the script check and in the layout, and LVS (stage `lvs`) matches, so every supply pad is connected to its net.
- **Output pad choice (10 pF on the board)**: the rule is "the weakest pad that meets the requirement in every corner". Edge time (slew) at 10 pF, limit 3.5 ns (the library default):

  | Pad | typ | slow | |
  |---|---|---|---|
  | 4 mA | 9.2 ns | worse | too weak; only for about 3 pF |
  | 16 mA | 2.5 ns | 3.8 ns | slightly too slow in the slow corner |
  | 30 mA | 1.6 ns | 2.5 ns | **used for all 7 outputs** |

  The stronger pad costs no area (all are 80 × 180 µm) and hardly any power (charging 10 pF needs the same energy). It hardly makes the output earlier either (30 mA vs 16 mA: about 0.2 ns), its benefit is the slew. Ground bounce (supply noise from fast current changes through the bond wire inductance) is small with 7 outputs and 4 IOVSS pads (estimate: about 40 mV). Board recommendation: on traces longer than about 4 cm, a 22–33 Ω series resistor next to the chip damps ringing from the fast edges. For the receiving chip the pad size makes no difference: it sees the same 0 V / 3.3 V levels.

  Comparison with Croc (PULP platform, taped out on IHP SG13G2, tag `mlem-tapeout-final` of github.com/pulp-platform/croc): 30 mA for the 26 bidirectional GPIOs (`sg13g2_IOPadInOut30mA`) and the NeoPixel LED output, 16 mA for the 7 fixed outputs (JTAG TDO, UART TX, status, …), no 4 mA. Load: 15 pF on all outputs ("2 × 74HC inputs + 5 pF trace"). Timing is checked at the typical and fast corners only. With that setup 16 mA is acceptable; we also check the slow corner, where only 30 mA meets the slew limit at 10 pF. Why a research chip can skip the slow corner: a setup or slew problem only lowers the maximum clock (the clock comes from outside and can be slowed down), a hold problem breaks the chip at every frequency, so the fast corner (hold) is mandatory and the slow corner is optional. We check it because the slow corner tells the frequency the chip is guaranteed to reach.
- **Timing is worse with pads** (after extraction −1.20 vs. −0.14 ns), but the worst paths are the same long paths inside the core. The clock now comes through `pad_clk_i` (about 0.25 ns more latency), but that delay is the same for all flip-flops, so it does not change the skew. The difference comes from the optimizer taking different decisions on these paths (after CTS −1.31 vs. −0.64 ns, after the last repair −1.75 vs. −0.43 ns).
- **Bond pads and seal ring**: the bond pads (the opening in the passivation for the bond wire) are placed in the floorplan, the seal ring is added in the `gds` stage (see [Stage 10](#stage-10-sign-off-lec-gds-drc-lvs)).

To look at the pad ring in the GUI: `load_checkpoint 2_pdn`, then `gui::zoom_to 0 0 700 700` (lower left corner: corner cell, power pads, fillers, the straps from the core ring to the pad rails). `gui::highlight_net IOVDD` shows one of the four rings.

### Effect of the FIFO macros

Whole chip (`PADS=1`), typical corner, before (all FIFO memories as flip-flops; an earlier version of the flow, without the 20 % repair margin and the macro output buffers) and after (FIFO data in 6 × `RM_IHPSG13_2P_64x32_c2`, see [DMA FIFO macros](#dma-fifo-macros)). Power with the default switching activity of `report_power`. Both columns were made before the wire calibration of stage 9 (wire values from the tech LEF), so they compare with each other, not with the stage results above. All other sections show the design with the FIFO macros.

| | Before | After |
|---|---|---|
| Flip-flops (synthesis) | 13,023 | **6,698** |
| Standard cells (synthesis) | 59,742, 1.094 mm² | **33,644, 0.607 mm²** |
| SRAM macros | 2, 0.528 mm² | 8, 0.844 mm² |
| Total cell area (synthesis) | 1.622 mm² | **1.450 mm²** |
| Standard cells after grt | 81,355 | **44,142** |
| Wire length (global routing) | 4.67 m | **2.89 m** |
| Power after CTS | 122 mW | **72 mW (−41 %)** |
| – sequential (flip-flops) | 72.7 mW | 37.2 mW |
| – clock tree | 26.2 mW | 13.6 mW |
| – combinational | 17.4 mW | 12.6 mW |
| – macros | 5.3 mW | 8.0 mW |
| IR drop VDD / VSS (after placement) | 26.8 / 24.9 mV | **16.9 / 16.0 mV** |
| Setup slack after CTS (estimated wires) | −0.096 ns | +0.029 ns |
| Setup / hold slack after grt and repair | −0.046 / +0.070 ns | −0.020 ns (1 endpoint) / +0.064 ns |
| Max slew / max cap violations after grt | 3 / 1 | **0 / 0** |
| Antenna violations → fixed | 156 → 0 | 148 → 0 |
| Corners at 7_grt (estimated wires): typ setup, fast hold, slow setup | +0.417, −0.001, −5.162 ns | +0.401, **+0.019**, −5.144 ns |

- **Power −41 %**: half of the flip-flops are gone, and with them half of the clock tree (fewer clock sinks, fewer clock buffers). The 6 FIFO macros add 2.7 mW. Flip-flop power is mostly the internal power of the clock input, which switches every cycle, so this saving does not depend much on the assumed switching activity.
- **Area**: less cell area (−0.17 mm²), but the core and die stay the same: the core was already large enough, and the pad ring sets the die size.
- **Timing**: about the same; the FIFO macros are not on the critical paths. Hold is now met in the fast corner too (+0.019 ns); the slow corner (−5.1 ns) is for the final multi-corner step.

Lessons from the floorplan:

1. **Placement does not see macros as walls.** In the first floorplan the data sampler FIFO shared the channel with the NPU read FIFO, and the NPU write FIFO faced the core above. The placer put logic of the NPU write FIFO into the channel, on the wrong side of two macro rows: the real wires make a detour around the macros, which the placer and `repair_design` do not see (they estimate wires as straight lines). Result after global routing: 112 slew violations (84 at FIFO macro pins, the rest at the main SRAM inputs) and 34 capacitance violations (at FIFO macro outputs); slew up to 1.28 ns vs. the 0.48 ns limit. Fix: the two NPU FIFOs share the channel (their logic belongs together), the data sampler FIFO faces the core, and a 100 µm corridor between the two macros of each row.
2. **Repair with margins** (`-slew_margin 20 -cap_margin 20`): nets just below a limit with estimated wires end up above it with real routes; the SRAM inputs (0.48 ns limit) are the first to fail.
3. **Buffers at the macro outputs**: a macro output may only drive 0.06 pF; a buffer right at the pin isolates it from the long wire.
4. **Scripts contain assumptions**: the pins stage (`PADS=0`) blocked the top edge above every macro, because until then all macros sat at the top. With the FIFO macros it blocked the whole top edge, without any error message: only the log showed it. Now `or_pins.tcl` checks for every macro which core edge it is next to.


### Timing optimization (crossbar registers, 143 MHz)

Before this step the chip missed its 100 MHz target: 89 MHz at the typical corner, 56 MHz at the slow corner. The repair steps of the flow cannot shorten a path that is long by design, so three small RTL changes were made, each checked in simulation and with the flow.

**1. Find the slowest paths.** A small OpenROAD script listed the worst path to every failing endpoint and named its start and end flip-flop by the net on their output (the netlist is flat, but the nets keep the RTL names). Grouped by module, all failing paths ran from the AXI crossbar into the SPI slave (`u_axiplug.tx_counter`, a 16-bit counter). The counter itself is short; the problem was the path in front of it: crossbar register → write data handshake (`w_ready`) through the crossbar → SPI slave → counter, about 11 ns of logic in one cycle.

**2. Registers in the crossbar** (`modules/soc_top/soc.sv`). The crossbar connects 5 masters with 4 targets; every connection has 5 channels (AW, W, B, AR, R). `LatencyMode: CUT_ALL_AX` put registers only on the two address channels, so data and responses ran through the crossbar as pure logic: master logic + crossbar + target logic in one cycle. `LatencyMode` is a 10-bit switch (one bit per channel, on the master side and on the target side); each bit adds a spill register (2-entry buffer that cuts `valid`/`data` and `ready`, full throughput, 1 cycle latency). Four settings, each run up to global routing (typical corner, 10 ns target):

| Setting | Registers on | Setup slack | Std cells | BFM write / read (cycles) |
|---|---|---|---|---|
| `CUT_ALL_AX` (before) | address channels | −1.75 ns | 44,421 | 4 / 4 |
| `+ CUT_SLV_PORTS` | + all channels, at the 5 masters | −0.06 ns | +7 % | 5 / 5 |
| **`+ CUT_MST_PORTS`** (new) | + all channels, at the 4 targets | +0.03 ns | +10 % | 6 / 5 |
| `CUT_ALL_PORTS` | all channels, both sides | +0.06 ns | +17 % | 7 / 6 |

`CUT_ALL_AX | CUT_MST_PORTS` is the best compromise: one register stage in front of every target, so no path runs from a master through the crossbar into a target. Cost: reads take 1 cycle longer, writes 2 cycles. PicoRV32 needs about 4 cycles per instruction and has no cache, so one more cycle per fetch makes an instruction about 10 % longer in cycles, but the clock is about 65 % faster. The DMAs move bursts of up to 16 words: the extra cycle is paid once per burst.

**3. Sparse connectivity matrix** (`soc.sv`). The two DMAs (NPU, data sampler) only move data to and from the data RAM, so they are connected to that target only. An unconnected entry becomes a small error slave inside the crossbar (decode error, `DECERR`). Same timing, about 4 % fewer cells. The simulation behaves exactly as before (same results, same transfers).

**4. Push the clock target.** Repair stops as soon as the target is met: with a 10 ns target, +0.03 ns slack only says "100 MHz works". Tighter targets (8, 7, 6.5 ns, SDC and `CLK_PERIOD_PS`) showed the next limits. At 8 ns: the test data counter of the data sampler, `dummy_data_q` (64-bit counter, 63 AND gates in a row). It restarts at 2 for every transfer and counts at most 2^17 − 1 beats, so it never exceeds 2^18: an 18-bit counter, zero-extended to 64 bits, gives exactly the same data (`modules/data_sampler_wrapper/data_sampler_wrapper.sv`). Variants at 8 ns (up to global routing, typical corner):

| Variant (all with the sparse matrix) | Setup slack | Std cells | Slowest path |
|---|---|---|---|
| `CUT_ALL_AX` | −1.04 ns | 43,528 | `dummy_data_q` counter |
| + Kogge-Stone adders in Yosys (`-extra-map +/choices/kogge-stone.v`) | −1.41 ns | 43,687 | crossbar |
| + 18-bit counter | −1.43 ns | 43,219 | crossbar |
| + 18-bit counter + `CUT_MST_PORTS` (new) | +0.07 ns | 46,639 | – |

The flow-only fix (fast parallel-prefix adders everywhere) removed the counter path but made the crossbar paths slower; the targeted RTL change won. Only crossbar registers and the counter change together meet 8 ns. Further targets with this design: 7 ns met after extraction with +0.31 ns (149.5 MHz), 6.5 ns with +0.18 ns (158 MHz). The flow now uses **7 ns (143 MHz)**, a small margin below the limit. The slowest path is now inside the NPU: read FIFO SRAM → NPU stub (+1 on each 32-bit half) → write FIFO SRAM. SRAM outputs are slow, so SRAM → logic → SRAM in one cycle is a natural limit; the stub will be replaced by the real NPU core.

**Tried, not used:** an extra register stage (`axi_cut`) between the SPI slave and the crossbar (with the crossbar registers no measurable gain: both variants meet 7 ns within the run-to-run noise); registers only on the read data channel at the targets (`MuxR`, −2.35 ns at 8 ns). The SPI counter needs no change: it is no longer on a critical path.

**Simulation.** `soc_tb` with Verilator 5.055: BFM, data sampler and PicoRV32 tests pass, with the same data as before; DMA equivalence test (`sim/run_dma_equiv.sh`): pass. The SPI test of `soc_tb` failed even without any change (Verilator 5.052 and 5.055): the SPI IP updated registers with blocking assignments (`=`) in clocked blocks, and the simulator may evaluate them in a different order than the clock edge implies (a simulation race). Fixed in the SPI IP (`modules/spi/`, five clocked blocks now use non-blocking `<=`); all `soc_tb` tests pass. The synthesis netlist is byte-identical to before, so the hardware and all results here are unchanged. Also in `soc_tb.sv`: the SPI handshake counters are declared before their first use (newer Verilator versions stop with `USEBEFOREDECL` otherwise).

Result (whole chip, complete run to sign-off, extracted parasitics):

| | Before (10 ns target) | After (7 ns target) |
|---|---|---|
| Max. frequency typ / slow / fast | 89.3 / 56.4 / 136 MHz | **149.5 / 93.9 / 228 MHz** |
| Setup slack typ | −1.20 ns | +0.31 ns |
| Hold | met at all corners | met at all corners |
| Slew violations (slow corner) | 17 | 0 |
| Standard cells / flip-flops | 44,503 / 6,698 | 46,815 (+5 %) / 7,494 |
| Utilization (std cells / core − macros) | 39.9 % | 42.3 % |
| Power typ (default activity) | 77 mW at 100 MHz | 104 mW at 143 MHz |
| Energy per clock cycle | 0.77 nJ | 0.73 nJ |
| IR drop VDD / VSS (typ) | 22.2 / 16.3 mV | 28.3 / 24.9 mV |
| DRC / LEC / LVS | 0 / equivalent / match | 0 / equivalent / match |

### FIFO depth 64

The DMA output FIFOs (NPU read and write DMA, data sampler write DMA) had 32 entries, but their SRAM macros (`RM_IHPSG13_2P_64x32_c2`) have 64 words: half of every macro was unused. Two changes, in the original DMAs (`modules/dma/`, FPGA and simulation) and in the ASIC copies (`dma/`) alike:

1. `OUTPUT_FIFO_ADDR_WIDTH = 6`: 64 entries.
2. New parameter `OUTPUT_FIFO_RESERVE = 4`: the DMA stops accepting new data when only 4 entries are free. Before, it stopped at half full, so a 64-entry FIFO would still only fill to 34 entries.

Why a reserve: the "almost full" signal is a register, and the side that sends the data also reacts one clock later. When the FIFO says stop, up to 2 more entries arrive. The equivalence test (`sim/tb_dma_equiv.sv`, 200,000 random cycles with back-pressure) now also counts overflows, i.e. data that arrives while the FIFO is full (it would be lost):

| Stop when | FIFO max. | Overflows |
|---|---|---|
| half full (old), 32 entries | 18 of 32 | 0 |
| half full, 64 entries | 34 of 64 | 0 |
| 1 entry free | 64 of 64 | 2,337 (data lost) |
| 2 entries free | 64 of 64 | 0 |
| **4 entries free (used)** | **62 of 64** | **0** |

2 is the exact limit; 4 keeps a margin. Simulation: `soc_tb` (all tests pass) and the equivalence test (original and ASIC copy identical).

Cost (flow up to global routing, typical corner, 7 ns): the byte enables and last flags of the FIFOs are flip-flops and double; the read side needs 64:1 instead of 32:1 multiplexers.

| | Before | FIFO depth 64 |
|---|---|---|
| Flip-flops | 7,494 | 8,320 (+826) |
| Standard cells (after global routing) | 46,718 | 51,806 (+11 %) |
| Utilization (std cells / core − macros) | 42.3 % | 46.0 % |
| Setup slack after global routing (7 ns) | −0.023 ns | +0.020 ns |
| Hold slack after global routing | +0.147 ns | +0.085 ns |

The timing still holds (the worst path in both runs is the reset input, not the FIFO). A full run to sign-off is still open. Alternative if the area matters: put the 9 flip-flop bits per entry (byte enables + last) into a third macro per FIFO (`2P_64x22`).

## TODO

- **Separate, adjustable supply for the SRAM array** (research on BNN bit error tolerance at reduced SRAM voltage):
  - The IHP SRAM macros already separate the supplies: `VDDARRAY` feeds only the memory cells, `VDD` the periphery (decoders, wordline drivers, sense amplifiers, pins). Lowering only `VDDARRAY` keeps all macro signals at 1.2 V, so no level shifters or isolation cells are needed.
  - Chip: a new supply net (e.g. `VDD_SRAM`) with 1–2 own supply pads; the macro power grid connects `VDDARRAY!` to it (`VDD!`/`VSS!` unchanged); own straps and IR drop check. E.g. only the data SRAM, the exec SRAM stays at nominal voltage as a reference. Also allows measuring the array current separately.
  - Limits: the macros are specified for 1.08–1.32 V only. Below that there are no timing or power models, so STA cannot sign off the low-voltage mode (experiment mode outside the datasheet).
  - Bit errors cannot be predicted with the digital flow (ideal simulation model, the liberty has no error model). They need transistor-level SPICE with Monte Carlo of the 6T cell (netlist in the PDK, `libs.ref/sg13g2_sram/cdl/`) plus the periphery at reduced `VDDARRAY`, giving a failure probability per operation and voltage, p(V). Needs the PDK SPICE models (incl. statistical/mismatch models, to check) and ngspice or Xyce (not installed yet); rare events need importance sampling.
  - Use p(V) in an error model (bit flips in an error-injecting SRAM wrapper in simulation, or at BNN level). Real error maps (which cells fail) only come from silicon.
  - SRAM share of the chip power today: about 5 % (5.4 of 104 mW at 143 MHz, whole chip after extraction, default switching activity; 8 of 77 mW at 100 MHz before the timing optimization), so the saving on this chip is modest; larger for accelerators with big weight memories.
- **DMA burst length** (for heavier workloads; measure first, then change; the FIFO depth is done, see [FIFO depth 64](#fifo-depth-64)):
  - Burst length: `AXI_MAX_BURST_LEN` is 16 today (default; one line per DMA instance in `modules/npu_wrapper/npu_wrapper.sv` and `modules/data_sampler_wrapper/data_sampler_wrapper.sv`). 64 is supported by the DMAs (1–256, 4 KB boundaries handled), the AXI crossbar and the SRAM node. Gain: less address overhead per transfer (a few to about 10 % throughput on long transfers). Cost: a burst blocks the SRAM node longer, CPU accesses wait up to 64 instead of 16 cycles.
  - How: a simulation test (one DMA transfer of e.g. 4 KB, burst 16/64; count cycles and bus occupancy). If it pays off, change the original RTL in `modules/` (FPGA and ASIC stay the same) in its own PR. The bigger bottleneck may be elsewhere: one 64-bit SRAM port shared by CPU, NPU, data sampler and SPI.

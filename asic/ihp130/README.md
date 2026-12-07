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
| `build/synth/reports/03_mapped_stat.rpt` | IHP cell statistics and area in µm² (without SRAMs) |
| `build/synth/soc_netlist.v` | gate-level netlist with IHP standard cells (input for OpenSTA / OpenROAD) |

## Flow steps

| Step | Tool | Status |
|------|------|--------|
| 1. Read the design (SRAMs blackboxed) | Yosys + slang | done |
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
│   └── scripts/
│       └── yosys_synth.tcl    Yosys steps
└── stubs/
    └── sram_behavioral_bb.sv  SRAM blackbox
```

## Memories (blackbox)

The behavioral SRAMs (`modules/sram_node/sram_behavioral.sv`, 2 × 64 KB) would turn into about one million flip-flops in an ASIC. Instead, `sources_asic.f` lists the stub `asic/stubs/sram_behavioral_bb.sv`: same module name, parameters and ports, but marked `(* blackbox *)` and empty. The RTL itself is unchanged; the filelist selects the implementation.

Check in `01_read_stat.rpt`: `sram_behavioral` appears as a cell with 2 instances.

Later, the stub becomes a wrapper around an IHP SRAM macro. Since an ASIC SRAM cannot be preloaded (`InitFile` is ignored), the firmware is loaded via SPI.

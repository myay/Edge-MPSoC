# UVM Verification with Verilator

UVM environment of the Edge-MPSoC, running on Verilator. It contains

* a **SoC-level environment**: a CPU AXI agent drives the CPU BFM, and a
  scoreboard with a golden memory checks SRAM reads and writes;
* an **NPU environment**: NPU workloads run at SoC level, two passive
  monitors observe the AXI ports of the NPU wrapper, and every job is checked
  against a reference model of the accelerator. Functional coverage shows which
  kinds of jobs were exercised.

The NPU environment is generic: for a new accelerator, only the reference
model (and later the workload and coverage) has to be written.

## Prerequisites

### Supported versions

This project has been tested with:

* **Verilator:** `5.052`
* **UVM:** IEEE 1800.2-2020, release **2020.3.2**
* **Verilator-specific UVM branch:** `uvm-2020-3.2-vlt`
* **Z3 SMT solver** (any recent version): needed at run time by `randomize()`

Verilator 5.052 documents support for UVM 2020-3.2. The Verilator extended-test repository also uses the `uvm-2020-3.2-vlt` branch from the `chipsalliance/uvm-verilator` repository.

References:

* Verilator 5.052 release notes: https://verilator.org/guide/latest/changes.html?page=1
* Verilator extended tests: https://github.com/verilator/verilator_ext_tests
* UVM for Verilator: https://github.com/chipsalliance/uvm-verilator

## Install Verilator 5.052

Clone the Verilator repository and check out version `v5.052`:

```bash
git clone https://github.com/verilator/verilator.git
cd verilator
git checkout v5.052

autoconf
./configure
make -j"$(nproc)"
sudo make install
```

## Install the correct UVM library

Use the Verilator-specific UVM repository:

```text
https://github.com/chipsalliance/uvm-verilator
```

For UVM 2020.3.2 with Verilator, use the `uvm-2020-3.2-vlt` branch:

```bash
git clone --branch uvm-2020-3.2-vlt \
    https://github.com/chipsalliance/uvm-verilator.git \
    uvm-verilator
```

## Install Z3

Verilator solves `randomize()` constraints with an external SMT solver. Without
it, every `randomize()` fails with `Unable to communicate with SAT solver`.

```bash
sudo apt install z3              # system-wide
pip install --user z3-solver     # or user space (puts 'z3' in ~/.local/bin, must be on PATH)
```

Check with `which z3`.

## Set `UVM_HOME`

For the simulation script in this project, `UVM_HOME` must point to the UVM `src` directory:

```bash
export UVM_HOME=/path/to/uvm-verilator/src
```

## Required UVM workaround for Verilator 5.052

Verilator 5.052 can fail to resolve the inherited `size_t` typedef used by `uvm_lru_cache`. The following small compatibility workaround is required for this setup.

Open:

```text
$UVM_HOME/base/uvm_lru_cache.svh
```

Find:

```systemverilog
class uvm_lru_cache#(type KEY_T=int, type DATA_T=int) extends uvm_cache#(KEY_T, DATA_T);

  typedef uvm_lru_cache#(KEY_T,DATA_T) this_type;
```

Add a local `size_t` typedef immediately after `this_type`:

```systemverilog
class uvm_lru_cache#(type KEY_T=int, type DATA_T=int) extends uvm_cache#(KEY_T, DATA_T);

  typedef uvm_lru_cache#(KEY_T,DATA_T) this_type;
  typedef int unsigned size_t;
```

This avoids the Verilator error:

```text
Reference to 'size_t' before declaration
```

The workaround is specific to this Verilator 5.052/UVM 2020.3.2 combination and should be reapplied when a fresh UVM checkout is created.

## Build and run

After setting `UVM_HOME`, run from the repository root:

```bash
./run_soc_tb.sh uvm
```

Without `+UVM_TESTNAME`, the default test of `soc_uvm_tb.sv` runs
(`soc_sram_read_write_test`). Select another test with a plusarg:

```bash
./run_soc_tb.sh uvm +UVM_TESTNAME=<test_name>
./run_soc_tb.sh uvm +UVM_TESTNAME=<test_name> wf      # with waveforms
./run_soc_tb.sh uvm debug +UVM_TESTNAME=<test_name>   # with the RTL debug prints
```

| Argument | Effect |
| --- | --- |
| `+UVM_TESTNAME=<name>` | test to run |
| `+NUM_JOBS=<n>` | number of jobs in `npu_stub_rand_test` (default 20) |
| `+verilator+seed+<n>` | random seed; the same seed gives the same jobs |
| `+UVM_VERBOSITY=UVM_HIGH` | also print every AXI burst of the NPU monitors |
| `debug` | compiles the RTL debug prints and the crossbar protocol checker in (`-DDEBUG_PRINT`, needs a rebuild) |
| `wf` | opens the waveform (`obj_dir_uvm/dump.fst`) in Surfer |

A test is found by name only if it is registered with
`` `uvm_component_utils `` and included in `tests/test_pkg.sv`.

### Tests

| Test | What it does |
| --- | --- |
| `soc_sram_read_write_test` | writes and reads the data SRAM through the CPU BFM; the SoC scoreboard compares with a golden memory |
| `npu_stub_smoke_test` | one fixed NPU job (6 register writes, data from the SRAM init file) on the stub accelerator |
| `npu_stub_rand_test` | `NUM_JOBS` random NPU jobs on the stub: random addresses, lengths (1–2048 bytes) and data patterns |

Examples:

```bash
./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_smoke_test
./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=100 +verilator+seed+7
```

A passing NPU test ends with

```text
[npu_sb]  20 job(s) checked: 20 PASS, 0 FAIL
[npu_cov] functional coverage: 88.2 % of all bins hit (20 jobs sampled)
UVM_ERROR :    0
```

### Functional coverage

In `uvm` mode the model is built with `--coverage-user`; the hit count of every
covergroup bin is written to `obj_dir_uvm/coverage.dat` (overwritten by the
next run). Print it per bin:

```bash
python3 verification/uvm/scripts/cov_report.py
```

```text
cp_len            80.0 %  (4/5 bins)
    below_beat                5
    one_beat                  0   <-- not hit
    ...
total             88.2 %  (15/17 bins)
```

Bins that are not hit show which cases the test has not exercised yet: run
more jobs or other seeds, or add a directed workload for them.

## NPU environment

### Structure

```text
                         npu_stub_rand_test / npu_stub_smoke_test  (extend npu_base_test)
                                         │ sequences
                                         ▼
   CPU AXI agent (sequencer → driver) ─► CPU BFM ─► crossbar ─► NPU wrapper registers
                                                        │
                                  NPU wrapper DMAs ◄────┘──► data SRAM
                                    │            │
          cfg port (axi_mon_if) ────┘            └──── data port (axi_mon_if)
                 │                                          │
              cfg_mon                                    dat_mon        (axi_port_monitor, passive)
                 └───────────────► npu_observer ◄──────────┘
                                        │ npu_job (registers + all DMA bursts)
                          ┌─────────────┴─────────────┐
                          ▼                           ▼
                npu_scoreboard                  npu_coverage
           (npu_ref_model: expected data)      (covergroup per job)
```

1. A **sequence** (`npu_job_seq`) does what firmware would do: write the input
   data into the data SRAM, program the six NPU registers, and wait for the
   job to complete.
2. Two **passive monitors** (`axi_port_monitor`, one class used twice) watch the
   configuration port and the data port of the NPU wrapper and report every
   complete AXI burst (`axi_mon_item`).
3. The **observer** (`npu_observer`) combines register writes, DMA reads and DMA
   writes into one **job** (`npu_job`). It also triggers the event
   `npu_job_done`, which the sequence waits for: the NPU has no status
   register.
4. The **scoreboard** (`npu_scoreboard`) gets the read data of each job, asks
   the **reference model** (`npu_ref_model`) for the expected output, and
   compares it with the DMA writes byte by byte (only bytes with a strobe bit
   set), including addresses and strobes. One PASS/FAIL line per job.
5. **Coverage** (`npu_coverage`) records per job: length class, partial last
   beat, 4 KiB crossings, number of bursts and data kind.

The reference model is chosen by the test with a UVM factory override:

```systemverilog
set_type_override_by_type(npu_ref_model::get_type(), npu_stub_ref_model::get_type());
```

### Directory layout

| Path | Content |
| --- | --- |
| `tb_top/` | testbench top (`soc_uvm_tb.sv`), BFM interface |
| `common/` | generic AXI monitor: interface, connect macro, item, monitor class |
| `agents/cpu_axi_agent/` | CPU AXI agent (drives the CPU BFM) |
| `agents/cpu_axi_agent/sequences/` | sequences: SRAM test, NPU smoke job, random NPU job |
| `env/` | SoC environment and scoreboard; NPU job, workload, observer, reference model base, scoreboard, coverage |
| `accel/stub/` | accelerator-specific part for the stub: reference model |
| `tests/` | tests and `test_pkg.sv` |
| `scripts/` | `cov_report.py` (coverage report) |
| `uvm.f` | file list of the UVM mode |

### Where new files go

* **Classes** (components, items, sequences, tests): `` `include `` them in
  `tests/test_pkg.sv`, after the classes they use.
* **Interfaces, modules and packages**: add them to `uvm.f`.
* **New folders**: add them to `uvm.f` as `+incdir+...`.

## Adding an accelerator (preliminary)

The stub is the first example. For a new accelerator:

1. Create `accel/<name>/` and add it to `uvm.f` as `+incdir`.
2. Write `<name>_ref_model extends npu_ref_model` and implement `predict()`:
   it gets the words read by the read DMA and returns the words the write DMA
   must write. Configuration registers of the accelerator are in `job.regs`.
3. Include it in `test_pkg.sv` and select it in the test with
   `set_type_override_by_type`.
4. If the accelerator needs other input data or registers, extend
   `npu_workload` and `npu_job_seq`; for accelerator-specific coverage, extend
   `npu_coverage`.

Monitors, observer, scoreboard and the testbench stay unchanged.

## Known tool limitations (Verilator 5.052)

* **Covergroups:** sampling and `get_inst_coverage()` of the whole covergroup
  work; per-coverpoint queries (`cg.cp.get_coverage()`) and
  `covergroup ... with function sample(...)` do not. Per-bin results come from
  `coverage.dat` (see above).
* **`$past()` with a loop index** returned wrong values; the protocol checker in
  `soc.sv` uses registered previous-cycle copies instead.
* **Comments starting with "Verilator"** (e.g. `// Verilator note: ...`) are read
  as pragmas and cause a compile error.
* **`$finish` after `uvm_fatal`** takes effect at the end of the time step, so a
  few messages can appear after the fatal.

## Version summary

| Component            | Version / branch                                 |
| -------------------- | ------------------------------------------------ |
| Verilator            | `v5.052`                                         |
| UVM standard release | `2020.3.2` / IEEE 1800.2-2020                    |
| Verilator UVM branch | `uvm-2020-3.2-vlt`                               |
| UVM repository       | `https://github.com/chipsalliance/uvm-verilator` |
| Z3                   | any recent version (tested: 4.x / 5.x via pip)   |

## References

* Verilator: https://github.com/verilator/verilator
* Verilator v5.052: https://github.com/verilator/verilator/releases/tag/v5.052
* Verilator documentation: https://verilator.org/guide/latest/
* Verilator-specific UVM: https://github.com/chipsalliance/uvm-verilator
* UVM 2020.3.2 Verilator branch: https://github.com/chipsalliance/uvm-verilator/tree/uvm-2020-3.2-vlt
* Z3: https://github.com/Z3Prover/z3
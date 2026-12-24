# UVM Verification with Verilator

UVM environment of the Edge-MPSoC, running on Verilator. It contains

* a **SoC-level environment**: a CPU AXI agent drives the CPU BFM, and a
  scoreboard with a golden memory checks SRAM reads and writes;
* an **NPU environment**: NPU workloads run at SoC level, passive monitors
  observe the AXI ports of the NPU wrapper, and every job is checked against a
  reference model of the accelerator. Functional coverage shows which kinds of
  jobs were exercised;
* two accelerators checked with it: the **stub** (+1 per 32-bit half) and the
  **BNN core** in each of the five layout candidates of the paper (OS 8/64,
  WS 8/64, WS 8/128 split+xbuf+wpre, WS 16/64 split+wpre, WS 16/128
  split+xbuf+wpre; M units of N XNORs);
* a **regression script** that runs all tests with several random seeds and
  merges their coverage.

The NPU environment is generic: a new accelerator needs a reference model,
and, depending on how it is controlled, subclasses of a few classes with
defined hooks. See [Adding an accelerator](#adding-an-accelerator) and the
BNN core as the worked example.

The BNN core also has a core-level UVM environment at its stream pins
(`verification/uvm/bnn/`, all configurations of the design space); the
environment here checks it inside the SoC.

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

`UVM_HOME` must point to the UVM `src` directory:

```bash
export UVM_HOME=/path/to/uvm-verilator/src
```

`run_soc_tb.sh` uses this value; only if `UVM_HOME` is not set does it fall
back to the default path written in the script.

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
./run_soc_tb.sh uvm bnn +UVM_TESTNAME=npu_bnn_rand_test         # BNN core WS 16/128
./run_soc_tb.sh uvm bnn_os8x64 +UVM_TESTNAME=npu_bnn_rand_test  # another layout candidate
```

The UVM testbench has the **stub** in the NPU wrapper by default (build in
`obj_dir_uvm/`). A BNN option builds it with the BNN core in one of the layout
candidates of the paper (build in `obj_dir_uvm_<option>/`):

| Option | Candidate | Parameters |
| --- | --- | --- |
| `bnn_os8x64` | OS 8/64 (reference, 1 SRAM) | `-GBnnM=8 -GBnnN=64 -GBnnDataflow=0` |
| `bnn_ws8x64` | WS 8/64 (no change to the SoC) | `-GBnnM=8 -GBnnN=64 -GBnnDataflow=1` |
| `bnn_ws8x128` | WS 8/128 split+xbuf+wpre | `-GBnnM=8 -GBnnN=128 -GBnnDataflow=1 -GBnnSplit=1 -GBnnXbuf=1 -GBnnWpre=1` |
| `bnn_ws16x64` | WS 16/64 split+wpre | `-GBnnM=16 -GBnnN=64 -GBnnDataflow=1 -GBnnSplit=1 -GBnnWpre=1` |
| `bnn_ws16x128`, `bnn` | WS 16/128 split+xbuf+wpre | `-GBnnM=16 -GBnnN=128 -GBnnDataflow=1 -GBnnSplit=1 -GBnnXbuf=1 -GBnnWpre=1` |

Each option also sets `-GNpuBnn=1`. Other configurations: pass the
parameters of `soc_uvm_tb` with `-G` (`N` >= 64, the descriptor generator
needs whole bus words). The `npu_stub_*` tests need the stub build, the
`npu_bnn_*` tests a BNN build (they stop with a message otherwise); the BNN
tests take M, N, dataflow, ... from the build.

| Argument | Effect |
| --- | --- |
| `+UVM_TESTNAME=<name>` | test to run |
| `+NUM_JOBS=<n>` | number of jobs in `npu_stub_rand_test` (default 20) and `npu_bnn_rand_test` (default 10) |
| `+verilator+seed+<n>` | random seed; the same seed gives the same jobs |
| `+UVM_VERBOSITY=UVM_HIGH` | also print every AXI burst of the NPU monitors |
| `debug` | compiles the RTL debug prints and the crossbar protocol checker in (`-DDEBUG_PRINT`, needs a rebuild) |
| `wf` | dumps the waveform (`+WAVES`) and opens `obj_dir_uvm/dump.fst` in Surfer; without it, no waveform is written |
| `bnn`, `bnn_<candidate>` | BNN core in a layout candidate instead of the stub (table above) |
| `-G<param>=<value>` | parameter of the top module, e.g. `-GBnnM=8` |

A test is found by name only if it is registered with
`` `uvm_component_utils `` and included in `tests/test_pkg.sv`.

### Tests

| Test | What it does |
| --- | --- |
| `soc_sram_read_write_test` | writes and reads the data SRAM through the CPU BFM; the SoC scoreboard compares with a golden memory |
| `npu_stub_smoke_test` | one fixed NPU job (6 register writes, data from the SRAM init file) on the stub accelerator |
| `npu_stub_rand_test` | `NUM_JOBS` random NPU jobs on the stub: random addresses, lengths (1–2048 bytes) and data patterns |
| `npu_stub_corner_test` | directed corner cases found as coverage holes: one beat, one byte, 4 KiB crossings (read and write), the longest job, all-ones data |
| `npu_bnn_smoke_test` | one fixed BNN job (C = 3, G = 2, D = 3) on the BNN core |
| `npu_bnn_rand_test` | `NUM_JOBS` random BNN jobs: layer size (C, G, D), placement in the SRAMs, data patterns and thresholds |
| `npu_bnn_corner_test` | directed BNN jobs, sized from the configuration: smallest job, largest weight block (across 4 KiB), largest D (WS: all accumulators; with input buffer: buffer full), 8 groups, partial result word, thresholds at the decision boundary and at the extremes |

Examples:

```bash
./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_smoke_test
./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=100 +verilator+seed+7
./run_soc_tb.sh uvm bnn +UVM_TESTNAME=npu_bnn_corner_test
```

A passing NPU test ends with

```text
[npu_sb]  20 job(s) checked: 20 PASS, 0 FAIL
[npu_cov] functional coverage: 88.2 % of all bins hit (20 jobs sampled)
UVM_ERROR :    0
```

### Functional coverage

In `uvm` mode the model is built with `--coverage-user`; the hit count of every
covergroup bin is written to `coverage.dat` in the directory the simulation
runs in (`obj_dir_uvm/` for `run_soc_tb.sh`, overwritten by the next run).
Print it per bin:

```bash
python3 verification/uvm/scripts/cov_report.py                      # obj_dir_uvm/coverage.dat
python3 verification/uvm/scripts/cov_report.py a/coverage.dat b/coverage.dat   # merged
```

```text
covergroup npu_job_cg
  cp_len            80.0 %  (4/5 bins)
      below_beat                5
      one_beat                  0   <-- not hit
      ...
total               88.2 %  (15/17 bins)
```

A covergroup without a single hit (e.g. the DMA-level `npu_job_cg` in the BNN
tests, which use `bnn_job_cg` instead) is listed as "not sampled" and not
counted.

Bins that are not hit show which cases the tests have not exercised yet: run
more jobs or other seeds, or add a directed job for them. Example: random jobs
never produced a write buffer across a 4 KiB boundary (the solver's choice of
solutions is not uniform), so `npu_stub_corner_test` adds that job directly.
The same happened for the BNN core: per layout candidate, 30 random jobs left
1 to 3 bins empty (largest C, largest D, one column, full input buffer);
`npu_bnn_corner_test` adds them.

### Regression

```bash
verification/uvm/scripts/regress.sh            # 5 seeds: 20 stub jobs, 10 BNN jobs each
verification/uvm/scripts/regress.sh 10 50 20   # 10 seeds: 50 stub jobs, 20 BNN jobs each
```

The script

1. builds the model with the stub and with the BNN core in each of the five
   layout candidates (`run_soc_tb.sh uvm [bnn_<candidate>]`, logs in
   `regress_out/build_*.log`; `BNN_CFGS="bnn_ws16x128"` limits the BNN builds);
2. runs `soc_sram_read_write_test`, `npu_stub_smoke_test`,
   `npu_stub_corner_test` and `npu_stub_rand_test` with seeds 1..N on the stub
   build, and `npu_bnn_smoke_test`, `npu_bnn_corner_test` and
   `npu_bnn_rand_test` with seeds 1..N on each BNN build, each in its own
   folder `regress_out/<run>/` (`sim.log`, `coverage.dat`);
3. prints one PASS/FAIL line per run (PASS: report summary reached, 0
   `UVM_ERROR`, 0 `UVM_FATAL`) and the merged coverage of all runs;
4. exits with 0 if all runs pass and 1 otherwise, so it can be used in CI.

```text
run                result details
soc_sram           PASS   -
npu_smoke          PASS   1 job(s) checked: 1 PASS, 0 FAIL
npu_corner         PASS   6 job(s) checked: 6 PASS, 0 FAIL
npu_rand_s1        PASS   20 job(s) checked: 20 PASS, 0 FAIL
...
os8x64_smoke       PASS   1 job(s) checked: 1 PASS, 0 FAIL
os8x64_corner      PASS   9 job(s) checked: 9 PASS, 0 FAIL
os8x64_rand_s1     PASS   10 job(s) checked: 10 PASS, 0 FAIL
...
ws16x128_rand_s3   PASS   10 job(s) checked: 10 PASS, 0 FAIL

merged coverage of 31 runs
...
total              100.0 %  (39/39 bins)

REGRESSION PASSED (31 runs)
```

(`regress.sh 3 20 10`: about 8 minutes on a 48-core machine, six builds included.)
The merged coverage can hide a hole of one candidate; the coverage of one
candidate alone:

```bash
python3 verification/uvm/scripts/cov_report.py regress_out/ws8x64_*/coverage.dat
```

A failing random run is reproduced with its seed:

```bash
./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=20 +verilator+seed+3
./run_soc_tb.sh uvm bnn_ws8x64 +UVM_TESTNAME=npu_bnn_rand_test +NUM_JOBS=10 +verilator+seed+3
```

## NPU environment

### Structure

```text
   npu_stub_*_test, npu_bnn_*_test (extend npu_base_test; BNN: npu_bnn_base_test)
                                         │ sequences
                                         ▼
   CPU AXI agent (sequencer → driver) ─► CPU BFM ─► crossbar ─► NPU wrapper registers
                                                        │
                                  NPU wrapper DMAs ◄────┘──► data SRAM (+ input SRAM, BNN split)
                                    │            │
          cfg port (axi_mon_if) ────┘            └──── data port, 2nd read port (axi_mon_if)
                 │                                          │
              cfg_mon                                 dat_mon, dx_mon    (axi_port_monitor, passive)
                 └───────────────► npu_observer ◄──────────┘
                                        │ npu_job (registers + all DMA bursts)
                          ┌─────────────┴─────────────┐
                          ▼                           ▼
                npu_scoreboard                  npu_coverage
           (npu_ref_model: expected data)      (covergroup per job)
```

1. A **sequence** (`npu_job_seq`) does what firmware would do: write the input
   data into the data SRAM, program the six NPU registers, and wait for the
   job to complete. It randomizes a workload (`npu_workload`), unless the test
   hands it a fixed one (`seq.wl = ...`, used by the corner test).
2. Three **passive monitors** (`axi_port_monitor`, one class used three times)
   watch the configuration port, the data port and the second read port of the
   NPU wrapper (inputs of the BNN core with split SRAMs; idle otherwise) and
   report every complete AXI burst (`axi_mon_item`).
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
| `agents/cpu_axi_agent/sequences/` | sequences: SRAM test, NPU smoke job, NPU job (random or fixed workload) |
| `env/` | SoC environment and scoreboard; NPU job, workload, observer, reference model base, scoreboard, coverage |
| `accel/stub/` | accelerator-specific part for the stub: reference model |
| `accel/bnn/` | accelerator-specific part for the BNN core: configuration, workload, sequence, reference model, observer, scoreboard, coverage |
| `tests/` | tests and `test_pkg.sv` |
| `scripts/` | `regress.sh` (regression), `cov_report.py` (coverage report, merges several runs) |
| `results/` | results of verification runs, e.g. the BNN layout candidates |
| `uvm.f` | file list of the UVM mode |

### Where new files go

* **Classes** (components, items, sequences, tests): `` `include `` them in
  `tests/test_pkg.sv`, after the classes they use.
* **Interfaces, modules and packages**: add them to `uvm.f`.
* **New folders**: add them to `uvm.f` as `+incdir+...`.

## Adding an accelerator

Two worked examples: the stub (adds 1 to each 32-bit half of every word; only
a reference model) and the BNN core (own registers, a descriptor generator
that drives the read DMA, a second read port; see
[Example: the BNN core](#example-the-bnn-core)). Everything that depends on
the accelerator is in `accel/<name>/` and in the tests; monitors, agent,
testbench and the comparison of the scoreboard stay unchanged.

### What is generic and what is not

| Part | Generic? | For a new accelerator |
| --- | --- | --- |
| monitors, `npu_job` | yes | nothing (accelerator registers are recorded in `job.regs`) |
| `npu_observer` | yes, for CPU-programmed DMAs | if the accelerator starts its jobs otherwise: subclass with the hooks `reg_written()`, `job_complete()`, `job_overrun()` |
| `npu_scoreboard` | yes | write side and comparison: nothing; read side: override `collect_inputs()` if the read DMA does not read one range once |
| `npu_ref_model` | base class | **write a subclass** (required) |
| `npu_workload`, `npu_job_seq` | DMA-level stimulus | own workload; sequence subclass overrides the steps `prepare()`, `write_data()`, `program_job()` |
| `npu_coverage` | DMA-level coverage | extend for accelerator-specific coverage |
| tests | per accelerator | copy the stub tests and change the override |

### Step 1: folder

Create `verification/uvm/accel/<name>/` and add it to `uvm.f`, next to the stub:

```text
+incdir+verification/uvm/accel/stub
+incdir+verification/uvm/accel/<name>
```

### Step 2: reference model (required)

`predict()` gets the job and the words the read DMA read (one 64-bit word per
beat, in address order). It returns the words the write DMA must write (one
per beat, in address order). Template, `accel/<name>/<name>_ref_model.sv`:

```systemverilog
// ============================================================================
// Class: <name>_ref_model
// Reference model of the <name> accelerator: <what it computes>.
// ============================================================================
class <name>_ref_model extends npu_ref_model;
   `uvm_object_utils(<name>_ref_model)

   function new(string name = "<name>_ref_model");
      super.new(name);
   endfunction

   virtual function npu_words_t predict(npu_job job, npu_words_t in);
      npu_words_t out;
      // configuration registers of the accelerator (offset in the NPU window),
      // if any:  logic [31:0] mode = job.regs.exists('h18) ? job.regs['h18] : '0;
      foreach (in[i]) begin
         logic [63:0] w = in[i];
         out.push_back(w);          // <-- replace with the function of the accelerator
      end
      return out;
   endfunction
endclass
```

Rules the scoreboard checks:

* `out.size()` must equal the number of write beats, `(WDMA_LEN + 7) / 8`;
  otherwise the job fails with "model predicts N words, WDMA_LEN gives M beats".
* Only bytes with a write strobe are compared, so the unused bytes of a partial
  last beat may have any value in `out`.
* If the output has a different size than the input (e.g. a reduction), the
  model computes it from `in` and the registers; `job.rdma_len` and
  `job.wdma_len` give both lengths in bytes.

### Step 3: tests

Copy `npu_stub_smoke_test.sv` and `npu_stub_rand_test.sv` (and, once coverage
shows holes, `npu_stub_corner_test.sv`) to `tests/npu_<name>_*_test.sv`. Rename
the classes and change the override:

```systemverilog
virtual function void build_phase(uvm_phase phase);
   set_type_override_by_type(npu_ref_model::get_type(), <name>_ref_model::get_type());
   super.build_phase(phase);    // the override must come before this line
endfunction
```

Include the model and the tests in `tests/test_pkg.sv`:

```systemverilog
`include "<name>_ref_model.sv"
`include "npu_<name>_rand_test.sv"
```

and add the tests to the run list in `scripts/regress.sh`.

### Step 4: build the RTL in

Instantiate the accelerator in the NPU wrapper instead of the stub (RTL side,
outside this folder) and run the smoke test first:

```bash
./run_soc_tb.sh uvm +UVM_TESTNAME=npu_<name>_smoke_test
```

A FAIL line of `npu_sb` shows the first differing byte (address, expected,
actual). With `+UVM_VERBOSITY=UVM_MEDIUM` the observer prints every job with
all its registers and bursts; with `wf` the waveform is written.

### Step 5 (if needed): workload, sequence, observer, scoreboard, coverage

* **Input data:** if the accelerator needs special input (e.g. weights,
  restricted values, a header), write `<name>_workload extends npu_workload`
  with additional constraints and its own `post_randomize()`, and select it
  in the test with a second override:
  `set_type_override_by_type(npu_workload::get_type(), <name>_workload::get_type());`
  `npu_job_seq` then randomizes the new class without a change.
* **Registers and lengths:** `npu_job_seq` writes the same length to both DMAs
  and programs only the six DMA registers. An accelerator with its own
  configuration registers, or with an output length different from the input
  length, needs an extended sequence (`<name>_job_seq extends npu_job_seq`);
  `body()` calls the virtual steps `prepare()` (workload), `write_data()`,
  `program_job()` and `wait_done()`, so only the steps that differ are
  overridden. Accelerator registers must be written **before** the start,
  because the observer takes the snapshot `job.regs` at the start.
* **Start and end of a job:** `npu_observer` opens a job at the RDMA/WDMA
  start and closes it when all programmed beats were seen. An accelerator
  with a start register or its own read transfers overrides
  `reg_written(off, val)` (open the job with `open_job()`, take `regs`),
  `job_complete(job)` and `job_overrun(job)` in `<name>_observer extends
  npu_observer`, selected with an override of `npu_observer`. Both data
  monitors feed the same job.
* **Read side:** `npu_scoreboard::collect_inputs(job)` checks the read bursts
  and returns the input words of the model; the base version expects one
  range `RDMA_ADDR .. +RDMA_LEN`, every beat read once. Override it in
  `<name>_scoreboard extends npu_scoreboard` (override of `npu_scoreboard`)
  if the accelerator reads several ranges or the same data several times.
* **Hardware parameters:** pass them to `soc_uvm_tb` (`-G`); the testbench
  puts them into `uvm_config_db`, where the classes of the accelerator read
  them (BNN: `bnn_cfg`).
* **Timeout:** `npu_job_seq` reports an error if a job takes longer than
  `timeout` (200 us); a slower accelerator sets `seq.timeout` in the test.
* **Coverage:** write `<name>_coverage extends npu_coverage` with its own
  covergroup (register values, data features) and select it with an override
  of `npu_coverage`.

### Checklist

- [ ] `accel/<name>/` created and in `uvm.f`
- [ ] `<name>_ref_model` with `predict()`
- [ ] tests with the factory override, included in `test_pkg.sv`
- [ ] smoke test passes, then the random test with several seeds
- [ ] coverage holes closed (more seeds or a corner test)
- [ ] tests added to `regress.sh`, regression passes
- [ ] fault injection: a deliberate error in the RTL (and in the model) makes the tests fail

### Example: the BNN core

The BNN core does not fit the stub's job model: the CPU writes C, G, D, two
addresses and a start register, the descriptor generator in the wrapper
issues the read transfers itself (the same data several times, in the order
of the dataflow), the inputs come over a second read DMA from their own SRAM,
and the result is shorter than the input. What was written for it
(`accel/bnn/`, about 600 lines; tests about 150 lines):

| Class | Extends | What it does |
| --- | --- | --- |
| `bnn_cfg` | `uvm_object` | M, N, dataflow, split, xbuf, ... of the build (from `uvm_config_db`), derived sizes |
| `bnn_workload` | `uvm_sequence_item` | random layer (C, G, D), placement in the SRAMs, weights, thresholds (also at the decision boundary), inputs; memory images in the layout of `modules/bnn_core/README.md` |
| `bnn_job_seq` | `npu_job_seq` | `prepare()`, `write_data()`, `program_job()`: BNN registers, write DMA, start |
| `bnn_observer` | `npu_observer` | job starts with `BNN_CTRL`, ends when all result beats are written |
| `bnn_scoreboard` | `npu_scoreboard` | `collect_inputs()`: weight block and inputs completely read, nothing else, repeated reads equal, number of read beats as the dataflow needs (inputs once with XBUF) |
| `bnn_ref_model` | `npu_ref_model` | `out[a][d] = popcount(XNOR(W[a], X[d])) > T[a]`, written from the specification, decoded from the words read from memory |
| `bnn_coverage` | `npu_coverage` | C, G, D relative to the limits of the configuration, result all 0 / all 1 / mixed, partial result word, weight block across 4 KiB; input buffer fill and result SRAM in own covergroups, sampled only if the build has the input buffer or split SRAMs |

`npu_bnn_base_test` selects the four classes with factory overrides and
checks that the build has the BNN core. Unchanged: agent, monitors (a third
instance for the second read port), the write-side comparison of the
scoreboard, the regression and the coverage report. The generic classes got
the hooks listed above (observer, scoreboard read side, sequence steps), with
no change in behaviour for the stub.

Results: all five layout candidates of the paper pass the smoke test, the
corner test (9 jobs) and the random test (3 seeds x 10 jobs), and each
candidate reaches all of its coverage bins (`regress.sh 3 20 10`). Random
jobs alone left 1 to 3 bins per candidate empty (largest C, largest D, one
column, full input buffer), which the corner test closes. Fault injection,
each change made on purpose and reverted:

* binarization `acc >= 0` instead of `acc > 0` in `bnn_core.sv`: WS 16/128:
  6 of 9 corner jobs and 11 of 20 random jobs fail; OS 8/64: 5 of 9 corner
  jobs fail (the boundary jobs fail first);
* input DMA address off by 16 bytes in `npu_wrapper.sv` (WS 16/128): the
  smoke job fails with "read beat ... outside" / "not read" and wrong result
  words.

Summary with the regression output: `results/bnn_layout_candidates.md`.

Not covered by the workload yet: the OS weight buffer (`BnnWbuf`) and
configurations with `N` < 64 (no descriptor generator).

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
* **`dist` with dependent constraints:** the range of a `dist` is drawn first and
  then fixed; if it conflicts with other constraints (e.g. sizes that must fit
  into the SRAM together), `randomize()` fails instead of drawing another
  range. `bnn_workload` therefore has no `dist` on C, G and D.
* **Waveforms (`--trace-fst`)** need the `lz4` development headers
  (`liblz4-dev`) to build.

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
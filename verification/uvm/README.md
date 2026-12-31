# UVM Verification with Verilator

UVM environment of the Edge-MPSoC, running on Verilator. It contains

* a **SoC-level environment**: a CPU AXI agent drives the CPU BFM, and a
  scoreboard with a golden memory checks SRAM reads and writes;
* an **NPU environment**: NPU workloads run at SoC level, two passive
  monitors observe the AXI ports of the NPU wrapper, and every job is checked
  against a reference model of the accelerator. Functional coverage shows which
  kinds of jobs were exercised;
* a **regression script** that runs all tests with several random seeds and
  merges their coverage.

The NPU environment is generic: for a new accelerator, only the reference
model (and, if needed, the workload and coverage) has to be written. See
[Adding an accelerator](#adding-an-accelerator).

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
```

| Argument | Effect |
| --- | --- |
| `+UVM_TESTNAME=<name>` | test to run |
| `+NUM_JOBS=<n>` | number of jobs in `npu_stub_rand_test` (default 20) |
| `+verilator+seed+<n>` | random seed; the same seed gives the same jobs |
| `+UVM_VERBOSITY=UVM_HIGH` | also print every AXI burst of the NPU monitors |
| `debug` | compiles the RTL debug prints and the crossbar protocol checker in (`-DDEBUG_PRINT`, needs a rebuild) |
| `wf` | dumps the waveform (`+WAVES`) and opens `obj_dir_uvm/dump.fst` in Surfer; without it, no waveform is written |

A test is found by name only if it is registered with
`` `uvm_component_utils `` and included in `tests/test_pkg.sv`.

### Tests

| Test | What it does |
| --- | --- |
| `soc_sram_read_write_test` | writes and reads the data SRAM through the CPU BFM; the SoC scoreboard compares with a golden memory |
| `npu_stub_smoke_test` | one fixed NPU job (6 register writes, data from the SRAM init file) on the stub accelerator |
| `npu_stub_rand_test` | `NUM_JOBS` random NPU jobs on the stub: random addresses, lengths (1–2048 bytes) and data patterns |
| `npu_stub_corner_test` | directed corner cases found as coverage holes: one beat, one byte, 4 KiB crossings (read and write), the longest job, all-ones data |
| `npu_status_test` | the NPU status registers `REG_RDMA_STATUS` and `REG_WDMA_STATUS`: reset value, busy, done, write-1-to-clear, and the error flag and code of each DMA (DMA access to the Exec SRAM, which the crossbar answers with DECERR) |
| `sampler_status_test` | the data sampler status register `REG_WDMA_STATUS` and `REG_WDMA_ERR`: reset value, busy for the whole transfer, done as a flag (write-1-to-clear, cleared by the next launch), the samples in memory at done (checked by the SoC scoreboard), and the error code (write to the Exec SRAM: DECERR) |
| `cv32_ctrl_test` | needs a model with the CV32E40P (`./run_soc_tb.sh uvm BOTH`): its control registers and TCM slave port: reset values, first/last word of both TCMs through the crossbar, doorbell set / write-1-to-clear, start of a small program (marker in the DTCM, doorbell, `sleep`), stop (`in_reset`) and restart |
| `fw_test` | PicoRV32 runs a firmware program (`+FIRMWARE=firmware/build/<name>.hex`, see the [firmware README](../../firmware/)); exit code 0 is a pass, another code, a CPU trap or a timeout (`+FW_TIMEOUT_US`, default 50 000 us) is an error |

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
covergroup bin is written to `coverage.dat` in the directory the simulation
runs in (`obj_dir_uvm/` for `run_soc_tb.sh`, overwritten by the next run).
Print it per bin:

```bash
python3 verification/uvm/scripts/cov_report.py                      # obj_dir_uvm/coverage.dat
python3 verification/uvm/scripts/cov_report.py a/coverage.dat b/coverage.dat   # merged
```

```text
cp_len            80.0 %  (4/5 bins)
    below_beat                5
    one_beat                  0   <-- not hit
    ...
total             88.2 %  (15/17 bins)
```

Bins that are not hit show which cases the tests have not exercised yet: run
more jobs or other seeds, or add a directed job for them. Example: random jobs
never produced a write buffer across a 4 KiB boundary (the solver's choice of
solutions is not uniform), so `npu_stub_corner_test` adds that job directly.

### Code coverage of the own RTL

```bash
./run_soc_tb.sh uvm cov +UVM_TESTNAME=npu_stub_rand_test       # one test
python3 verification/uvm/scripts/code_cov_report.py            # obj_dir_uvm/coverage.dat
python3 verification/uvm/scripts/code_cov_report.py -u a/coverage.dat b/coverage.dat   # merged, with the uncovered points
verilator_coverage --annotate annotated --annotate-min 1 obj_dir_uvm/coverage.dat     # annotated sources
```

`cov` builds with `--coverage-line --coverage-toggle` and
`verification/uvm/code_coverage.vlt`, which instruments only the own RTL
(`soc.sv`, NPU wrapper, data sampler, SRAM node, PicoRV32 AXI wrapper and the
generated register blocks); third-party IP (PULP `axi`/`common_cells`, DMA
engines, PicoRV32 core, SPI slave), the CPU BFM, the testbenches and UVM are
excluded. Per file: statement blocks, branches (if/else, case) and toggles
(every bit 0->1 and 1->0). The regression builds with `cov` and prints the
code coverage of all runs; annotated sources are in `regress_out/annotated/`.

Code coverage complements functional coverage: it shows RTL that no test
exercised, but not whether
results were checked. Toggle coverage of wide AXI fields (address high bits,
IDs, `prot`, `qos`) stays low by design; read it per signal (`-u`).

### Regression

```bash
verification/uvm/scripts/regress.sh            # 5 seeds x 20 jobs
verification/uvm/scripts/regress.sh 10 50      # 10 seeds x 50 jobs
```

The script

1. builds the model twice: with the default CPU (`run_soc_tb.sh uvm`, log
   in `regress_out/build.log`) and with the CV32E40P (`run_soc_tb.sh uvm
   BOTH`, `obj_dir_uvm_BOTH/`, log in `regress_out/build_both.log`);
2. runs `soc_sram_read_write_test`, `npu_stub_smoke_test`,
   `npu_stub_corner_test`, `npu_status_test`, `sampler_status_test`,
   `fw_test` with `boot_test` and `freertos_demo` (built with
   `make -C firmware`; skipped if no RISC-V GCC is found) and
   `npu_stub_rand_test` with
   seeds 1..N on the default model, and `cv32_ctrl_test` and `fw_test`
   with `cv32_host_test` on the model with the CV32E40P, each in its
   own folder `regress_out/<run>/` (`sim.log`, `coverage.dat`);
3. prints one PASS/FAIL line per run (PASS: report summary reached, 0
   `UVM_ERROR`, 0 `UVM_FATAL`), the merged functional coverage of all runs
   and the code coverage per model (the same file in two models gives
   separate coverage points, so they are not merged);
4. exits with 0 if all runs pass and 1 otherwise, so it can be used in CI.

```text
run            result details
soc_sram       PASS   -
npu_smoke      PASS   1 job(s) checked: 1 PASS, 0 FAIL
npu_corner     PASS   6 job(s) checked: 6 PASS, 0 FAIL
npu_rand_s1    PASS   20 job(s) checked: 20 PASS, 0 FAIL
...
total            100.0 %  (17/17 bins)

REGRESSION PASSED (8 runs)
```

A failing random run is reproduced with its seed:

```bash
./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=20 +verilator+seed+3
```

## NPU environment

### Structure

```text
          npu_stub_rand_test / _smoke_test / _corner_test  (extend npu_base_test)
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
   data into the data SRAM, program the six NPU registers, and poll the status
   register `REG_WDMA_STATUS` until `done` = 1 (then it checks in both status
   registers that the job finished without error and clears `done`). It randomizes a workload (`npu_workload`), unless the test
   hands it a fixed one (`seq.wl = ...`, used by the corner test).
2. Two **passive monitors** (`axi_port_monitor`, one class used twice) watch the
   configuration port and the data port of the NPU wrapper and report every
   complete AXI burst (`axi_mon_item`).
3. The **observer** (`npu_observer`) combines register writes, DMA reads and DMA
   writes into one **job** (`npu_job`). It also triggers the event
   `npu_job_done`, which the sequence uses as a cross-check: when `REG_WDMA_STATUS`
   reports `done`, the observer must have seen all DMA beats of the job.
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
| `agents/cpu_axi_agent/sequences/` | sequences: SRAM test, NPU smoke job, register access through the CPU BFM (`cpu_reg_seq`: `read`/`write`), NPU register access (`npu_reg_seq`: register map, `wait_done`), NPU job (random or fixed workload), NPU and data sampler status register tests |
| `env/` | SoC environment and scoreboard; NPU job, workload, observer, reference model base, scoreboard, coverage |
| `accel/stub/` | accelerator-specific part for the stub: reference model |
| `tests/` | tests and `test_pkg.sv` |
| `scripts/` | `regress.sh` (regression), `cov_report.py` (coverage report, merges several runs) |
| `uvm.f` | file list of the UVM mode |

### Where new files go

* **Classes** (components, items, sequences, tests): `` `include `` them in
  `tests/test_pkg.sv`, after the classes they use.
* **Interfaces, modules and packages**: add them to `uvm.f`.
* **New folders**: add them to `uvm.f` as `+incdir+...`.

## Adding an accelerator

The stub accelerator (adds 1 to each 32-bit half of every word) is the worked
example. Everything that depends on the accelerator is in `accel/<name>/` and
in the tests; monitors, observer, scoreboard and testbench stay unchanged.

### What is generic and what is not

| Part | Generic? | For a new accelerator |
| --- | --- | --- |
| monitors, observer, `npu_job` | yes | nothing (accelerator registers are recorded in `job.regs`) |
| `npu_scoreboard` | yes | nothing (compares DMA writes with the model's prediction) |
| `npu_ref_model` | base class | **write a subclass** (required) |
| `npu_workload`, `npu_job_seq` | DMA-level stimulus | extend if the input data or registers are special |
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

### Step 5 (if needed): workload, sequence, coverage

* **Input data:** if the accelerator needs special input (e.g. weights,
  restricted values, a header), write `<name>_workload extends npu_workload`
  with additional constraints and its own `post_randomize()`, and select it
  in the test with a second override:
  `set_type_override_by_type(npu_workload::get_type(), <name>_workload::get_type());`
  `npu_job_seq` then randomizes the new class without a change.
* **Registers and lengths:** `npu_job_seq` writes the same length to both DMAs
  and programs only the six DMA registers. An accelerator with its own
  configuration registers, or with an output length different from the input
  length, needs an extended sequence (`<name>_job_seq extends npu_job_seq`).
  Accelerator registers must be written **before** the DMA start, because the
  observer takes the snapshot `job.regs` at the start.
* **Timeout:** `npu_job_seq` reports an error if `REG_WDMA_STATUS.done` does not
  come within `timeout` (200 us, from `npu_reg_seq`); a slower accelerator
  sets `seq.timeout` in the test. Own sequences extend `npu_reg_seq` (or
  `npu_job_seq`) to reuse the register map, `read`/`write` and `wait_done`.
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
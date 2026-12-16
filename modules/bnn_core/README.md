# BNN core

Binary neural network layer accelerator for the NPU wrapper, after the DAEBI architecture ([DAEBI](https://github.com/myay/DAEBI): computing units with XNOR gates, popcount adder tree, accumulator, binarization), written as parameterizable SystemVerilog.

One job computes one layer: for every neuron `a` and input column `d`

```
out[a][d] = popcount(XNOR(W[a], X[d])) > T[a]
```

`W[a]` and `X[d]` have `beta` bits, `T[a]` is the threshold on the popcount (from batch normalization). Padding (`beta` not a multiple of `N`, `alpha` not a multiple of `M`) is done by software: pad weights and inputs with equal bits and add the padding to `T`.

## Files

| File | Content |
|---|---|
| `bnn_core.sv` | sequencer (OS or WS), operand registers, `M` PEs, accumulators, binarization, output packer |
| `bnn_popcount.sv` | popcount as a balanced adder tree, register after every `PC_PIPE` levels |
| `bnn_gearbox.sv` | 64-bit stream words to `N`-bit chunks (`N` < 64: several chunks per word, `N` > 64: several words per chunk) |
| `tb/tb_bnn_core.sv` | self-checking unit test (golden model, random layers, random gaps and back-pressure) |
| `tb/run_tb.sh` | unit test over a grid of configurations |

## Parameters

| Parameter | Meaning | Values |
|---|---|---|
| `M` | computing units (PEs) in parallel | divides 64 (1, 2, 4, ..., 64) |
| `N` | XNOR gates per PE | 16, 32, 64, 128, 256, 512 |
| `DATAFLOW` | 0 = output stationary (OS), 1 = weight stationary (WS) | 0, 1 |
| `R` | WS: accumulators per PE = max. input columns per job | e.g. 64 |
| `PC_PIPE` | popcount pipeline: register after every `PC_PIPE` adder levels | 0 (none), 1, 2, ... |

In the SoC they are set in `modules/npu_wrapper/npu_wrapper.sv` (`BnnM`, `BnnN`, `BnnDataflow`, `BnnR`, `BnnPcPipe`; `NpuCore = "STUB"` selects the old +1 placeholder).

## Stream format

The core has no weight memory: weights, inputs and thresholds come through the read DMA, in the order of the dataflow, as chunks of `N` bits (a threshold uses bits [15:0] of a chunk). `C` = chunks per neuron (`beta / N`), `G` = neuron groups (`alpha / M`), `D` = input columns.

| Dataflow | Input stream | Output bits (M per step) |
|---|---|---|
| OS | for d in D: for g in G: `T[M]`, then for c in C: `X[d][c]`, `W[g*M+0..M-1][c]` | for d: for g: M bits |
| WS | for g in G: `T[M]`, then for c in C: `W[g*M+0..M-1][c]`, `X[0..D-1][c]` | for g: for d: M bits |

- OS sends the weights again for every input column, WS sends the inputs again for every neuron group: the memory traffic of the DAEBI analysis (weight writes OS vs. WS) appears directly on the SoC bus. Example (`M` = 8, `N` = 64, `C` = 2, `G` = 2, `D` = 3): OS 156 stream words, WS 60.
- Output bits are packed into 64-bit words, LSB first; the last word of a job is padded with zeros and carries `last`.
- The threshold initializes the accumulator (`acc = popcount - T` on the first chunk), so the binarization is just `acc > 0`. Two threshold banks (alternating per group) let the next group load while the previous one is still in the pipeline; an interlock stalls only if a bank is still in use.

## Registers (NPU wrapper, base `0x4000_0000`)

| Offset | Register | Content |
|---|---|---|
| `0x18` | `REG_BNN_CHUNKS` | `C` |
| `0x1C` | `REG_BNN_GROUPS` | `G` |
| `0x20` | `REG_BNN_COLS` | `D` (WS: at most `R`) |
| `0x24` | `REG_BNN_STATUS` | bit 0 busy, bits [31:16] completed jobs |

A job: write the stream into the data SRAM, set `C`, `G`, `D`, start the write DMA (result address, length in bytes), then the read DMA (stream address, length in bytes), wait until the job counter increases. Example: the BNN test in `modules/soc_top/soc_tb.sv`.

## Tests

```bash
modules/bnn_core/tb/run_tb.sh                              # grid: OS/WS, M, N, PC_PIPE (52 configurations)
modules/bnn_core/tb/run_tb.sh -GM=8 -GN=128 -GDATAFLOW=1   # one configuration
```

- Every configuration runs 50 random layers (200 for the stress cases); all output bits are compared with the golden model, including padding bits and `last`.
- Assertions (SVA): output data stable while not accepted, WS column limit, non-zero layer size.
- Mutation check: with the threshold interlock disabled on purpose, the stress configuration (`M` = 1, `N` = 16, deepest popcount pipeline, no gaps) fails; the random configurations alone did not find it.
- SoC level: `soc_tb` runs one layer through DMA, core and DMA (checked with OS and WS, `N` = 16, 64, 128).

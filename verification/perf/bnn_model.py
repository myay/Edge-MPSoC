#!/usr/bin/env python3
"""
Analytical performance model of the BNN core in the SoC (traffic + compute).

1. Counts per layer, with the same tiling as bnn_perf_tb.sv: words read from
   the data SRAM, read-DMA descriptors, jobs, compute steps.
2. Calibrates the baseline model  cycles = words + a * descriptors
   (a = cycles lost per read-DMA descriptor) against the measured cycles (perf
   CSV from run_bnn_perf.sh) and reports the error.
3. Estimates variants of the memory system (what-if):
     base   one 64-bit SRAM port, one read DMA (measured system)
     bw2    2x read bandwidth: two interleaved SRAM banks, two read DMAs,
            two crossbar ports, 128-bit core input
     buf    operand buffer in the core for the operand that the dataflow
            reads again (OS: weight block, WS: inputs of the job): read once
            per job, then from the buffer; loading and computing overlap
     both   bw2 + buf
     split  weights and inputs in two SRAMs, each with its own crossbar port
            and read DMA (no interleaving): the two streams run in parallel
     split_buf  split + buf
   For a variant:  cycles = max(words / bw, steps) + a * descriptors
   split:          cycles = max(Ww + a*Dw, Wx + a*Dx, steps)
   (a step is one compute cycle of all M units; at most one per cycle;
   Ww/Wx words and Dw/Dx descriptors of the weight and input stream).

Usage:  bnn_model.py perf.csv            validation + what-if tables (markdown)
"""
import csv
import math
import sys

ALPHA, BETA, DELTA, DT, SRAM = 64, 576, 196, 28, 8192


def layer(df, m, n):
    """Counts for one layer: dict with words, words_once, desc, jobs, steps."""
    c = math.ceil(BETA / n)
    tc = math.ceil(16 * m / n)
    cw = n // 64                                  # words per chunk
    at = ALPHA
    while True:                                   # neuron tile (as in the test bench)
        g = at // m
        wb = g * (tc + c * m) * n // 8
        xb = DT * c * n // 8
        ob = math.ceil(at * DT / 64) * 8
        if wb + xb + ob <= SRAM or at <= m:
            break
        at //= 2
    g = at // m
    jobs = 0
    words = words_once = desc = steps = 0
    ww = wx = ww1 = wx1 = 0                       # per stream (split), 1 = once
    for _a0 in range(0, ALPHA, at):
        for d0 in range(0, DELTA, DT):
            d = min(DT, DELTA - d0)
            jobs += 1
            wblk = g * (tc + c * m) * cw          # weight block, words
            xall = d * c * cw                     # inputs of the job, words
            steps += d * g * c
            words_once += wblk + xall
            ww1 += wblk
            wx1 += xall
            if df == "OS":                        # weight block again per column
                words += d * (c * cw + wblk)
                desc += 2 * d
                ww += d * wblk
                wx += d * c * cw
            else:                                 # inputs again per group
                words += g * (wblk // g + xall)
                desc += 2 * g * c
                ww += wblk
                wx += g * xall
    return dict(c=c, at=at, jobs=jobs, words=words, words_once=words_once,
                desc=desc, steps=steps, ww=ww, wx=wx, ww1=ww1, wx1=wx1)


def fit(rows):
    """Least squares for cycles - words = a * desc."""
    num = den = 0.0
    for r in rows:
        k = layer(r["dataflow"], int(r["M"]), int(r["N"]))
        num += k["desc"] * (int(r["cycles"]) - k["words"])
        den += k["desc"] ** 2
    return num / den


def cycles(df, m, n, variant, a):
    k = layer(df, m, n)
    if variant in ("split", "split_buf"):
        ww, wx = k["ww"], k["wx"]
        if variant == "split_buf":                # the re-read operand once
            if df == "OS":
                ww = k["ww1"]
            else:
                wx = k["wx1"]
        half = k["desc"] / 2                      # one descriptor per stream each
        return max(ww + a * half, wx + a * half, k["steps"]), k
    bw = 2 if variant in ("bw2", "both") else 1
    words = k["words_once"] if variant in ("buf", "both") else k["words"]
    # without buffer the core also cannot compute faster than it takes chunks
    return max(words / bw, k["steps"]) + a * k["desc"], k


def main():
    rows = list(csv.DictReader(open(sys.argv[1])))
    a = fit(rows)
    print(f"Model: cycles = words + {a:.2f} * descriptors\n")
    print("| dataflow | M | N | measured | model | error |")
    print("|---|---|---|---|---|---|")
    worst = 0.0
    for r in rows:
        df, m, n = r["dataflow"], int(r["M"]), int(r["N"])
        meas = int(r["cycles"])
        mod, _ = cycles(df, m, n, "base", a)
        err = (mod - meas) / meas * 100
        worst = max(worst, abs(err))
        print(f"| {df} | {m} | {n} | {meas} | {mod:.0f} | {err:+.1f} % |")
    print(f"\nlargest error {worst:.1f} %\n")
    print("What-if (cycles per layer, speed-up vs. the measured system):\n")
    print("| dataflow | M | N | base | 2x bandwidth | operand buffer | both | W/X split | split + buffer | compute bound | buffer size |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for df in ("OS", "WS"):
        for m, n in ((8, 64), (8, 128), (4, 64)):
            base, k = cycles(df, m, n, "base", a)
            cells = []
            for v in ("bw2", "buf", "both", "split", "split_buf"):
                cy, _ = cycles(df, m, n, v, a)
                cells.append(f"{cy:.0f} ({base / cy:.1f}x)")
            g = k["at"] // m
            tc = math.ceil(16 * m / n)
            if df == "OS":
                buf = g * (tc + k["c"] * m) * n // 8
                what = f"weights {buf} B, read {m * n} bit/cycle"
            else:
                buf = DT * k["c"] * n // 8
                what = f"inputs {buf} B, read {n} bit/cycle"
            cells.append(f"{k['steps']}")
            print(f"| {df} | {m} | {n} | {base:.0f} | " + " | ".join(cells) + f" | {what} |")
    print("\nShare of the traffic (base): weights / inputs\n")
    for df in ("OS", "WS"):
        k = layer(df, 8, 64)
        print(f"{df} M=8 N=64: weights {k['ww']} words ({100 * k['ww'] / k['words']:.1f} %), "
              f"inputs {k['wx']} words ({100 * k['wx'] / k['words']:.1f} %)")


if __name__ == "__main__":
    main()

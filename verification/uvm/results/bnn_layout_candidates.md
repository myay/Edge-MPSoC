# UVM verification of the BNN layout candidates

Date: 2026-12-24. Branch `bnn-uvm`. Verilator 5.052, UVM 2020.3.2 (uvm-verilator), Z3.
Command: `verification/uvm/scripts/regress.sh 3 20 10` (3 seeds; 20 stub jobs, 10 BNN jobs per seed),
about 8 minutes on a 48-core machine (six builds included).

Layout candidates of the paper (Table "PPA of the layout candidates"), each built with its
`run_soc_tb.sh` option and checked with the smoke test (1 job), the corner test (9 jobs)
and the random test (3 seeds x 10 jobs):

| Candidate | Option | Jobs | Result | Coverage (own bins, all runs) | Random runs alone |
| --- | --- | --- | --- | --- | --- |
| OS 8/64 | `bnn_os8x64` | 40 | all PASS | 100.0 %  (17/17 bins) | 88.2 %  (15/17 bins) |
| WS 8/64 | `bnn_ws8x64` | 40 | all PASS | 100.0 %  (17/17 bins) | 82.4 %  (14/17 bins) |
| WS 8/128 split+xbuf+wpre | `bnn_ws8x128` | 40 | all PASS | 100.0 %  (22/22 bins) | 90.9 %  (20/22 bins) |
| WS 16/64 split+wpre | `bnn_ws16x64` | 40 | all PASS | 100.0 %  (19/19 bins) | 94.7 %  (18/19 bins) |
| WS 16/128 split+xbuf+wpre | `bnn_ws16x128` | 40 | all PASS | 100.0 %  (22/22 bins) | 95.5 %  (21/22 bins) |

Stub accelerator (same regression): smoke 1, corner 6 and random 3 x 20 jobs, all PASS.
Merged coverage of all 31 runs: 100.0 % (39/39 bins). `REGRESSION PASSED (31 runs)`.

Regression output (one line per run):

```text
run                result details
soc_sram           PASS   -
npu_smoke          PASS   1 job(s) checked: 1 PASS, 0 FAIL
npu_corner         PASS   6 job(s) checked: 6 PASS, 0 FAIL
npu_rand_s1        PASS   20 job(s) checked: 20 PASS, 0 FAIL
npu_rand_s2        PASS   20 job(s) checked: 20 PASS, 0 FAIL
npu_rand_s3        PASS   20 job(s) checked: 20 PASS, 0 FAIL
os8x64_smoke       PASS   1 job(s) checked: 1 PASS, 0 FAIL
os8x64_corner      PASS   9 job(s) checked: 9 PASS, 0 FAIL
os8x64_rand_s1     PASS   10 job(s) checked: 10 PASS, 0 FAIL
os8x64_rand_s2     PASS   10 job(s) checked: 10 PASS, 0 FAIL
os8x64_rand_s3     PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws8x64_smoke       PASS   1 job(s) checked: 1 PASS, 0 FAIL
ws8x64_corner      PASS   9 job(s) checked: 9 PASS, 0 FAIL
ws8x64_rand_s1     PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws8x64_rand_s2     PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws8x64_rand_s3     PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws8x128_smoke      PASS   1 job(s) checked: 1 PASS, 0 FAIL
ws8x128_corner     PASS   9 job(s) checked: 9 PASS, 0 FAIL
ws8x128_rand_s1    PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws8x128_rand_s2    PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws8x128_rand_s3    PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws16x64_smoke      PASS   1 job(s) checked: 1 PASS, 0 FAIL
ws16x64_corner     PASS   9 job(s) checked: 9 PASS, 0 FAIL
ws16x64_rand_s1    PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws16x64_rand_s2    PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws16x64_rand_s3    PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws16x128_smoke     PASS   1 job(s) checked: 1 PASS, 0 FAIL
ws16x128_corner    PASS   9 job(s) checked: 9 PASS, 0 FAIL
ws16x128_rand_s1   PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws16x128_rand_s2   PASS   10 job(s) checked: 10 PASS, 0 FAIL
ws16x128_rand_s3   PASS   10 job(s) checked: 10 PASS, 0 FAIL
```

Fault injection (each change made on purpose in a scratch copy and reverted; not in the repository):

| Change | Candidate | Result |
| --- | --- | --- |
| `bnn_core.sv`: binarization `acc >= 0` instead of `acc > 0` | WS 16/128 | corner: 6 of 9 jobs FAIL; random (seed 1, 20 jobs): 11 of 20 FAIL |
| same | OS 8/64 | corner: 5 of 9 jobs FAIL |
| `npu_wrapper.sv`: input DMA address + 16 bytes | WS 16/128 | smoke job FAIL: reads outside the inputs, inputs not read, wrong result words |

Not covered yet: the OS weight buffer (`BnnWbuf`) and `N` < 64 (no descriptor generator).

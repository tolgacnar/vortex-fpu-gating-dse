# Vortex GPGPU — FPU Removal & Design Space Exploration

Work done during my internship at the University of Ferrara on
[Vortex](https://github.com/vortexgpgpu/vortex), an open-source RISC-V GPGPU
(commit `e2b9745`). Two questions:

1. **Can the FPU be removed from Vortex, and what does it save?**
2. **Which microarchitectural knob actually pays off?** — a configuration sweep
   over warps, threads, cores, L2, tiling and cache parameters (54 runs).

## 1. FPU removal — synthesis results

1 cluster, 1 core, 4 warps, 4 threads, XLEN=32 · sv2v → Yosys 0.52 → OpenSTA ·
NanGate open cell library · disabled with `-DVX_CFG_EXT_F_DISABLE`.

| Metric | FPU on | FPU off | Change |
|---|---:|---:|---:|
| Standard cells | 714,241 | 242,601 | **−66.0 %** |
| Flip-flops | 106,900 | 53,181 | **−50.3 %** |
| Chip area (lib units) | 1,254,759 | 496,408 | **−60.4 %** |
| SRAM area (µm²) | 58,842 | 55,103 | −6.4 % |
| Total power (vectorless) | 8.03 W | 0.76 W | **−90.5 %** |

All 8 floating-point modules disappear from the netlist, and the register file
halves (64 → 32 registers). Full write-up, including a per-module correction of
an earlier wrong claim and hierarchical power analysis:
[`results/synth_results.md`](results/synth_results.md).

Key gotcha: `-DVX_CFG_EXT_F_ENABLE=0` does **not** disable the FPU (the RTL uses
`` `ifdef ``); the supported switch is `VX_CFG_EXT_F_DISABLE`.

## 2. Design space exploration — speed-up per axis

Workloads: `sgemm3` (compute-bound) and `bfs` (memory-bound), cycle counts from rtlsim.

| Axis | `bfs` | `sgemm3` | Hardware cost |
|---|---:|---:|---|
| **L2 (off → 1 MB)** | **2.08×** | **3.52×** | medium (memory) |
| L2 size (64 KB → 1 MB) | 1.68× | 3.22× | medium |
| **Tiling (`-t2` → `-t8`)** | — | **2.55×** | **zero (software)** |
| Warps | 2.01× | 1.14× | low |
| Cores (no L2) | 1.81× | 1.33× | very high |
| Threads | 1.57× | 0.80× | +80 % area |
| L1 associativity (4 → 8) | 1.005× | 1.02× | free |
| L1 size (16 → 64 KB) | — | 1.03× | 4× area |
| Socket sharing | 0.92× | 0.87× | negative |
| L2 1 MB → 4 MB | 1.00× | 0.99× | harmful |

**Takeaway:** memory hierarchy (L2) and software tiling dominate; adding
threads or cores without fixing memory gives little or even negative return.

## Repository layout

```
results/    synthesis results write-up
slides/     final 19-slide presentation (PDF) + speaker script
reports/    FPU removal evidence (EN + TR PDF, Yosys screenshots, text report)
scripts/    FPU on/off test script, Yosys commands
patches/    the small local changes made to the Vortex tree (build flag, STA power report fix)
logs/dse/   raw rtlsim logs for every sweep run
logs/sta/   synthesis + STA logs, FPU on vs. off
notes_tr/   working notes and guides (Turkish): rtlsim, STA, sweep plans, perf counters
```

## Caveats

- ASIC standard-cell numbers from an open library, not FPGA utilisation; relative savings carry over, absolute ones don't.
- RAM macros are black-boxed, so register-file area is under-counted.
- Power is vectorless (no switching activity file) — directional, not exact.
- The FPU-off build synthesises cleanly but was not functionally verified.

## Acknowledgements

Supervised by Assoc. Prof. Cristian Zambelli, University of Ferrara.
Vortex is © Georgia Tech, Apache 2.0.

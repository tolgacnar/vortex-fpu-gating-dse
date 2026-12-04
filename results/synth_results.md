# Vortex FPU Gating — Synthesis Results

Can the FPU and the FP registers be removed from the Vortex microarchitecture,
and what does it save?

## Setup

| | |
|---|---|
| Vortex commit | `e2b9745` |
| Configuration | 1 cluster, 1 core, 4 warps, 4 threads, XLEN=32 |
| FPU type | `STD` (Vortex's own FP units), 4 FPU lanes, 1 FPU block |
| Flow | `sv2v v0.0.13` -> `Yosys 0.52`, `make techmap` |
| Library | NangateOpenCellLibrary (typical), ASIC standard cells |
| Disabled by | `EXTRA_CONFIGS=-DVX_CFG_EXT_F_DISABLE` |

RAM macros (`VX_dp_ram_asic`, `VX_sp_ram_asic`) are blackboxed by the flow,
so their internal area is not included in the numbers below.

## Results

| Metric | FPU enabled | FPU disabled | Change |
|---|---:|---:|---:|
| Standard cells | 714,241 | 242,601 | **-66.0 %** |
| Flip-flops (DFF_X1) | 106,900 | 53,181 | **-50.3 %** |
| Chip area (lib units) | 1,254,759 | 496,408 | **-60.4 %** |
| SRAM area (um^2) | 58,842.4 | 55,102.8 | **-6.4 %** |
| Modules in netlist | 82 | 66 | -16 |
| Generated Verilog | 2.68 MB | 2.40 MB | -10 % |
| Synthesis runtime | 4 m 19 s | 2 m 29 s | -42 % |
| Total power (vectorless) | 8.03 W | 0.762 W | **-90.5 %** |
| Sequential / Combinational power split | 13 % / 87 % | 53 % / 47 % | FPU shifts the design combinational-heavy |

### FP modules removed

With the F extension enabled, the netlist contains 8 floating-point modules:

    VX_fma_unit        VX_fma_unit_rtl    VX_fdivsqrt_unit   VX_fcvt_unit
    VX_fncp_unit       VX_fpu_std         VX_fp_classifier   VX_fp_rounding

With `-DVX_CFG_EXT_F_DISABLE`, **none of them appear at all**.

### FP registers

`VX_gpu_pkg.sv:63` derives the register file size from the same switch:

    localparam REG_TYPES = 1 + `VX_CFG_EXT_F_ENABLED;   // 2 -> 1
    localparam NUM_REGS  = REG_TYPES * RV_REGS;         // 64 -> 32

This feeds `BANK_SIZE` in `VX_opc_unit.sv:49`, which sizes the `gpr_ram`
instances.

The register file lives in SRAM (`VX_dp_ram_asic`, blackboxed by the flow),
not in flip-flops, so its saving shows up in the SRAM estimate rather than in
the standard-cell count: **58,842.4 -> 55,102.8 um^2 (-6.4 %)**. The ratio is
small because caches dominate total SRAM and they are unchanged.

> **Correction.** An earlier version of this file claimed the ~50 % flip-flop
> drop was "consistent with the register file halving". That was wrong. A
> per-module comparison shows the register file (`VX_dp_ram`) accounts for only
> **-186** flops; the rest comes from the FPU's own pipeline registers
> (`VX_pipe_register` -4,093) and its dispatch/commit buffers
> (`VX_stream_buffer` ~-6,500, `VX_shift_register` -324). The near-50 %
> coincidence is not a causal link.

### Where the power actually goes (hierarchical)

The total-power numbers above only say *how much*; they don't say *where*.
OpenSTA 2.7.0 (the version this flow uses, `~/tools/sta`) has no `-hier`
option for `report_power` — `run_sta.tcl` was calling it anyway inside a
`catch {}`, so the call failed silently and `power_hier.rpt` was empty in
every run to date, undetected until now. Fixed by switching to the option
this OpenSTA version actually supports:

    report_power -highest_power_instances 20 > power_hier.rpt

Re-running both configurations with the fix gives a per-instance ranked
list, not just a total.

**FPU disabled** — the top 20 highest-power instances are entirely cache
infrastructure (`icache`/`dcache` `cache_mshr` entries, arbiter stream
buffers). No FPU-related instance appears, as expected.

**FPU enabled** — the top 20 highest-power instances are, without
exception, `fpu_unit.fpu_std` FMA pipeline stages (`g_fma.g_units[0..3]`,
i.e. all 4 FPU lanes), specifically the `fma64` sub-block at several
pipeline depths (`_38414_`, `_37450_`, `_49202_`, `_49755_`, `_38917_`
instances, each ~4 lanes × ~0.48 mW).

This corroborates the aggregate ratio above with instance-level evidence:
when the FPU is present, its own arithmetic units are the single dominant
power sink in the design, not a peripheral cost.

## How to disable

Two equivalent mechanisms:

* **Per-build:** add `-DVX_CFG_EXT_F_DISABLE` to the design macros
  (e.g. `EXTRA_CONFIGS=-DVX_CFG_EXT_F_DISABLE` for the syn Makefiles).
* **Permanent:** set `VX_CFG_EXT_F_ENABLE = false` in `VX_config.toml`
  and re-run `configure`.

Note that `-DVX_CFG_EXT_F_ENABLE=0` does **not** work: the RTL tests the
macro with `` `ifdef ``, so defining it to 0 still counts as enabled. The
supported override is the separate `VX_CFG_EXT_F_DISABLE` guard found in the
generated `VX_config.vh`.

## Clock gating (the other reading of "gating")

Vortex ships a proper ICG primitive at `hw/rtl/libs/VX_clockgate.sv`
(glitch-free, portable across Synopsys / Vivado / Quartus / Yosys). It is
instantiated in exactly one place, `VX_socket.sv:457` for core-level gating,
and **that instantiation is commented out**. So no runtime clock gating is
active anywhere in the current RTL.

Adding FPU-level clock gating would therefore be new work. The hook point is
the `VX_fpu_unit` instantiation in `VX_execute.sv`, with the enable driven by
that lane's dispatch valid / busy status — the same pattern the commented-out
core-level block uses.

Note that clock gating keeps the hardware in place: it saves dynamic power
when the FPU is idle but **recovers none of the 60 % area** shown above.

## Caveats

* Area figures are ASIC standard-cell numbers from an open-source library,
  not FPGA LUT/DSP/BRAM utilisation. The relative saving should carry over,
  the absolute numbers will not.
* Blackboxed RAM macros are excluded, so the register-file area saving is
  under-counted here; only its flip-flops show up.
* Functional verification was not run: the FPU-disabled build elaborates and
  synthesises cleanly, but no program was executed on it.
* Power figures are **vectorless** (OpenSTA's default activity model, no
  `SAIF_FILE` supplied) — per the professor's instruction to disable the FPU
  and report area/power *without running* a program on it. Vectorless power
  is a static estimate from average toggle-rate assumptions, not a measured
  trace; treat the numbers as directional (10x, dominant-consumer identity)
  rather than exact wattage.

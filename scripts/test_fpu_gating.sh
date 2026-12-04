#!/bin/bash
# Test whether Vortex's FPU and FP registers can be removed at build time.
#
# Compares the RTL with the F extension enabled (stock) against the same RTL
# with -DVX_CFG_EXT_F_DISABLE, checking three things:
#   1. is the VX_fpu_unit instantiation actually gone?
#   2. does the register file shrink (REG_TYPES 2 -> 1)?
#   3. does the design still elaborate cleanly without the FPU?
#
# Requires: verilator, a Vortex checkout that has been configured once
# (so that build/hw/VX_config.vh exists).

set -u

VORTEX="${VORTEX:-$HOME/vortex}"
VERILATOR="${VERILATOR:-$HOME/tools/verilator/bin/verilator}"
OUT="${OUT:-/tmp/vx_fpu_test}"

cd "$VORTEX" || { echo "Vortex not found at $VORTEX"; exit 1; }
mkdir -p "$OUT"

INC="-Ibuild/hw -Ibuild/sw -Ihw/rtl -Ihw/rtl/libs -Ihw/rtl/interfaces \
     -Ihw/rtl/core -Ihw/rtl/mem -Ihw/rtl/cache -Ihw/rtl/fpu -Isw -Ihw"
YD="-y hw/rtl -y hw/rtl/libs -y hw/rtl/interfaces -y hw/rtl/core \
    -y hw/rtl/mem -y hw/rtl/cache -y hw/rtl/fpu"
BASE="-DVX_CFG_XLEN=32 -DVX_CFG_XLEN_32"
# packages must be given first so their types are declared before use
PKGS="hw/rtl/VX_gpu_pkg.sv hw/rtl/fpu/VX_fpu_pkg.sv"

OFF_FLAG="-DVX_CFG_EXT_F_DISABLE"

echo "=================================================================="
echo " Vortex FPU gating test"
echo " repo:      $VORTEX  ($(git rev-parse --short HEAD 2>/dev/null))"
echo " verilator: $($VERILATOR --version 2>/dev/null)"
echo "=================================================================="

# ---- 1. is the FPU module instantiated? -------------------------------
echo
echo "--- 1. VX_fpu_unit instantiations in VX_execute.sv ---"
for M in ON OFF; do
    D=""; [ "$M" = OFF ] && D="$OFF_FLAG"
    n=$($VERILATOR -E $INC $BASE $D hw/rtl/core/VX_execute.sv 2>/dev/null \
        | grep -c "VX_fpu_unit")
    echo "  F=$M  -> $n"
done

# ---- 2. how many register types / registers? --------------------------
echo
echo "--- 2. register file size (REG_TYPES x RV_REGS) ---"
for M in ON OFF; do
    D=""; [ "$M" = OFF ] && D="$OFF_FLAG"
    t=$($VERILATOR -E $INC $BASE $D hw/rtl/VX_gpu_pkg.sv 2>/dev/null \
        | grep -o "localparam REG_TYPES = 1 + [0-9]*" | head -1)
    echo "  F=$M  -> $t"
done

# ---- 3. does it still elaborate, and how big is it? -------------------
echo
echo "--- 3. lint VX_core + design size ---"
for M in ON OFF; do
    D=""; [ "$M" = OFF ] && D="$OFF_FLAG"
    rm -rf "$OUT/obj_$M"
    $VERILATOR --lint-only -Wno-fatal --stats $INC $YD $BASE $D \
        --Mdir "$OUT/obj_$M" --top-module VX_core \
        $PKGS hw/rtl/core/VX_core.sv > "$OUT/lint_$M.log" 2>&1
    rc=$?
    errs=$(grep -c '^%Error' "$OUT/lint_$M.log")
    mods=$(grep -E "^  Node count, MODULE" "$OUT/obj_$M"/*__stats.txt 2>/dev/null \
           | awk '{print $4}')
    alws=$(grep -E "^  Node count, ALWAYS " "$OUT/obj_$M"/*__stats.txt 2>/dev/null \
           | awk '{print $4}')
    echo "  F=$M  -> lint exit=$rc errors=$errs | modules=$mods always_blocks=$alws"
done

echo
echo "Logs and stats in: $OUT"

#!/usr/bin/env bash
# Build and run tb_iisi (Verilator 5, GHDL for the CPU), from WSL:
#   sim/iisi/run.sh +ROM=<IIsi ROM> +EGRET=<firmware> [plusargs...]
#   BUILD=only sim/iisi/run.sh            build, don't run
# The TG68K kernel is converted from the VHDL Quartus uses, with tg68k.v's
# generics, into obj/ when the VHDL changes.  Verilator builds in WSL's own
# filesystem (VL).  EXTRA adds Verilator options, OPT replaces the C++ compiler's.
set -eu
cd "$(dirname "$0")/../.."
OBJ=sim/iisi/obj
VL=${VL:-$HOME/.cache/iisi_tb}
mkdir -p $OBJ/ghdl

T=rtl/tg68k
G="-fsynopsys -fexplicit --workdir=$OBJ/ghdl"
if [ ! -f $OBJ/kernel.v ] || [ -n "$(find $T -name '*.vhd' -newer $OBJ/kernel.v)" ]; then
  for f in TG68K_Pack TG68K_ALU TG68K_PMMU_030 TG68KdotC_Kernel; do ghdl -a $G $T/$f.vhd; done
  ghdl synth $G --latches -gSR_Read=2 -gVBR_Stackframe=2 -gextAddr_Mode=2 -gMUL_Mode=2 -gDIV_Mode=2 \
    -gBitField=2 -gBarrelShifter=2 -gMUL_Hardware=1 -gADDR_SUM3=1 -gDATA_WIDTH=32 \
    --out=verilog TG68KdotC_Kernel 2>$OBJ/ghdl.log |
    sed 's/^module TG68KdotC_Kernel$/module TG68KdotC_Kernel #(parameter SR_Read=0, VBR_Stackframe=0, extAddr_Mode=0, MUL_Mode=0, DIV_Mode=0, BitField=0, BarrelShifter=0, MUL_Hardware=0, ADDR_SUM3=0, DATA_WIDTH=0)/' \
    > $OBJ/kernel.v.tmp
  mv $OBJ/kernel.v.tmp $OBJ/kernel.v
fi

verilator --binary --timing -j 0 -O3 --x-assign fast --x-initial fast -DSIMULATION \
  -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-UNOPTFLAT ${EXTRA:-} \
  -MAKEFLAGS "OPT_FAST='${OPT:--O3 -march=native}' OPT_SLOW=-O1" \
  -Irtl/fpu -Irtl/fpu/ucode --top-module tb_iisi -Mdir $VL -o tb_iisi \
  sim/iisi/tb_iisi.sv $OBJ/kernel.v \
  $T/tg68k.v $T/se30_cache030.v $T/se30_pace030.v \
  rtl/iici_machine.v rtl/iici_mdu.v rtl/iici_rbv.v rtl/iicx_nuchip.v \
  rtl/se30_ncr53c80.v rtl/se30_scsi.v rtl/scsi.v rtl/se30_scc.v rtl/se30_scc_chan.v \
  rtl/se30_via.v rtl/se30_swim.v rtl/se30_fdhd.v rtl/se30_asc.v \
  rtl/se30_pic1654.v rtl/se30_adb_xcvr.v rtl/se30_adb_dev.v rtl/se30_rtc.v \
  rtl/egret/m68hc05_alu.sv rtl/egret/m68hc05_core.sv rtl/egret/iisi_egret.sv \
  rtl/fpu/se30_fpu.v rtl/fpu/se30_fpu_apu.v rtl/fpu/se30_fpu_unpack.v rtl/fpu/se30_fpu_cond.v \
  > $OBJ/build.log 2>&1 || { grep -m 20 -A4 -i "%Error" $OBJ/build.log; exit 1; }

[ "${BUILD:-}" = only ] || exec $VL/tb_iisi "$@"

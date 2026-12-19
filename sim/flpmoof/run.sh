#!/usr/bin/env bash
# Run tb_se30_flp_moof under Icarus Verilog: the loader, encoder, drive,
# SWIM and SD writer with a MOOF image the bench builds.  Two runs: the
# playback and GCR writeback case, then +mfm_write (HD MFM writeback).
# ARGS adds plusargs to both (e.g. +ar_capture=<file>).  IVERILOG: the
# iverilog bin directory.  Exit status: 0 when both say "==== PASS".
set -u
cd "$(dirname "$0")"
IVERILOG=${IVERILOG:-/c/iverilog/bin}
R=../../rtl
mkdir -p out
"$IVERILOG/iverilog.exe" -g2005-sv -o out/tb_se30_flp_moof.vvp tb_se30_flp_moof.v \
  $R/se30_flp_loader.v $R/se30_flp_encoder.v $R/se30_fdhd.v $R/se30_flp_sdwriter.v $R/se30_flp_dkmux.v $R/se30_swim.v || exit 1
rc=0
"$IVERILOG/vvp.exe" -n out/tb_se30_flp_moof.vvp ${ARGS:-} > run.log 2>&1
grep -E '^(====|mounted|ERROR|FATAL)' run.log; grep -q '^==== PASS' run.log || rc=1
"$IVERILOG/vvp.exe" -n out/tb_se30_flp_moof.vvp +mfm_write ${ARGS:-} > run_mfm.log 2>&1
grep -E '^(====|mounted|ERROR|FATAL)' run_mfm.log; grep -q '^==== PASS' run_mfm.log || rc=1
exit $rc

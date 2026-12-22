#!/usr/bin/env bash
# Invoked in an isolated per-design directory by compare_nodes.sh
set -euo pipefail
lib=NangateOpenCellLibrary_typical.lib
param=""
case "$1" in
    historical) ;;
    blocking) param='chparam -set MASK_DEPTH 1 lif_mesh_node_2d' ;;
    buffered) param='chparam -set MASK_DEPTH 4 lif_mesh_node_2d' ;;
    *) echo "Unknown architecture: $1" >&2; exit 1 ;;
esac
cat > map.ys <<EOF
read_verilog -sv rtl/*.v
$param
hierarchy -check -top lif_mesh_node_2d
synth -top lif_mesh_node_2d -flatten -noabc
check -assert
dfflibmap -liberty $lib
abc -liberty $lib
clean
tee -o stat.json stat -liberty $lib -json
stat -liberty $lib
write_verilog -noattr -noexpr -nohex -nodec mapped.v
write_json mapped.json
EOF
yosys -ql synthesis.log map.ys
sta -exit node_sta.tcl > timing.log 2>&1
if grep -q '^Error:' timing.log || ! grep -q 'slack (' timing.log; then
    tail -35 timing.log >&2
    exit 1
fi

#!/usr/bin/env bash
# One design point at a time. No GPU, no network, no edits to the worktree.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
baseline=da00cc99038efab0cabdd1fdd2f76e7413da2125
lib="${NANGATE45_LIB:-$root/../mcp-openroad/platforms/nangate45/NangateOpenCellLibrary_typical.lib}"
asic=ghcr.io/zesun33/asic:v0.2.0
sim=ghcr.io/zesun33/verilog:v0.2.0
[[ -f "$lib" ]] || { echo 'Set NANGATE45_LIB to the typical liberty file' >&2; exit 2; }
git -C "$root" cat-file -e "$baseline^{commit}" || { echo 'Fetch the historical commit first' >&2; exit 2; }
if [[ $# == 0 ]]; then
    out=$(mktemp -d "${TMPDIR:-/tmp}/node-comparison.XXXXXXXX")
else
    # Refuse reuse to prevent stale reports.
    mkdir "$1"
    out=$(cd "$1" && pwd)
fi
echo "Comparison directory $out"
mkdir "$out"/{historical,blocking,buffered}
git -C "$root" archive "$baseline" rtl | tar -x -C "$out/historical"
for variant in blocking buffered; do cp -R "$root/rtl" "$out/$variant/"; done
cp "$root"/tests/{node_load_tb,packet_regression_tb}.sv "$out/"
cp "$root/scripts/"{map_node.sh,node_sta.tcl} "$out/"
cp "$lib" "$out/NangateOpenCellLibrary_typical.lib"
cd "$out"
echo "$baseline" > baseline.txt
podman image inspect "$asic" "$sim" --format '{{.ID}} {{.Digest}}' > images.txt
sha256sum */rtl/*.v *.sv *.tcl *.sh *.lib > inputs.sha256
run=(podman run --rm --network=none --pull=never -v "$out:/work:Z" -w /work)

"${run[@]}" "$sim" bash -ec '
    iverilog -V > iverilog-version.txt 2>&1
    for variant in historical blocking buffered; do
        case "$variant" in
            historical) param=-DHISTORICAL ;;
            blocking) param=-Pnode_load_tb.DEPTH=1 ;;
            buffered) param=-Pnode_load_tb.DEPTH=4 ;;
        esac
        if [[ $variant != blocking ]]; then
            flag=""; if [[ $variant == historical ]]; then flag=-DHISTORICAL; fi
            iverilog -g2012 -s packet_regression_tb $flag -o pairs "$variant"/rtl/*.v packet_regression_tb.sv
            if vvp pairs > "$variant/pairs.log"; then
                [[ $variant == buffered ]]
                grep -Fx "pairs=504 repeats=40 duplicates=0 drops=0 other=0" "$variant/pairs.log"
            else
                [[ $variant == historical ]]
                grep -Fx "pairs=504 repeats=40 duplicates=49 drops=3 other=0" "$variant/pairs.log"
                grep -q "packet conservation failed" "$variant/pairs.log"
            fi
        fi
        iverilog -g2012 -s node_load_tb "$param" -o load "$variant"/rtl/*.v node_load_tb.sv
        for profile in paced burst; do
            log="$variant/$profile.log"
            if vvp load "+$profile" > "$log"; then
                [[ $variant != historical || $profile != burst ]]
            else
                [[ $variant == historical && $profile == burst ]]
                grep -q "lost or reordered events" "$log"
            fi
        done
    done
'
"${run[@]}" "$asic" bash -ec '
    yosys -V > yosys-version.txt
    for variant in historical blocking buffered; do
        cd /work/"$variant"
        ln -s ../NangateOpenCellLibrary_typical.lib .
        ln -s ../node_sta.tcl .
        bash ../map_node.sh "$variant" > tool.log 2>&1 || { tail -30 tool.log >&2; exit 1; }
    done
'
python3 "$root/scripts/summarize_nodes.py" | tee summary.csv

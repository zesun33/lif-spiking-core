"""Run fresh, isolated cocotb suites. Reject empty, partial and skipped test runs."""
from pathlib import Path
import os
import subprocess
import sys
import xml.etree.ElementTree as ET

# Minimum counts are the full pre-existing suites, not just the two previously
# invoked from verify.sh. New suites get their own gates and result files.
SUITES = [
    ("lif_neuron", "test_lif_neuron", 4),
    ("lif_tile_8x8", "test_lif_tile_8x8", 8),
    ("lif_router_2d", "test_lif_router_2d", 5),
    ("lif_mesh_2x2", "test_lif_mesh_2x2", 5),
    ("lif_mesh_2x2", "test_mesh_contract", 4),
]


def run(*args):
    subprocess.run(args, check=True, timeout=120)


def simulate(top, module, minimum, *options):
    results = Path(f"{module}.xml")
    results.unlink(missing_ok=True)
    makefiles = subprocess.check_output(["cocotb-config", "--makefiles"], text=True).strip()
    run("make", "-f", f"{makefiles}/Makefile.sim", "SIM=icarus", "TOPLEVEL_LANG=verilog",
        f"TOPLEVEL={top}", f"COCOTB_TEST_MODULES=tests.{module}",
        "VERILOG_SOURCES=" + " ".join(str(p) for p in sorted(Path("rtl").glob("*.v"))),
        f"SIM_BUILD=build_{module}", f"COCOTB_RESULTS_FILE={results}", *options)
    cases = ET.parse(results).findall(".//testcase")
    names = {item.get("name") for item in cases}
    if len(names) < minimum or any(c.find(tag) is not None for c in cases
                                   for tag in ("skipped", "failure", "error")):
        raise SystemExit(f"{module} incomplete or failed. Expected ≥{minimum}, observed {names}")
    print(f"{module} verified {len(names)} cases", flush=True)
    return len(names)


if __name__ == "__main__":
    os.environ["COCOTB_RANDOM_SEED"] = "294"
    gate = sys.argv[1]
    total = 0
    if gate in ("3", "all"):
        for suite in SUITES:
            total += simulate(*suite)
        total += simulate("lif_router_2d", "test_router_flow", 2,
                          "COMPILE_ARGS=-Plif_router_2d.TILE_X=1 -Plif_router_2d.TILE_Y=1")
        run("iverilog", "-g2012", "-s", "packet_regression_tb", "-o", "pairs",
            *sorted(Path("rtl").glob("*.v")), "tests/packet_regression_tb.sv")
        run("vvp", "pairs")
        for depth in (1, 4):
            run("iverilog", "-g2012", "-s", "node_load_tb", f"-Pnode_load_tb.DEPTH={depth}",
                "-o", "load", *sorted(Path("rtl").glob("*.v")), "tests/node_load_tb.sv")
            for workload in ("paced", "burst"):
                print(f"Checking {depth} masks, {workload} workload", flush=True)
                run("vvp", "load", "+" + workload)
    if gate in ("4", "all"):
        total += simulate("lif_tile_8x8", "uvm.test_lif_tile_uvm", 1)
    if not total:
        raise SystemExit("no tests executed")
    print(f"Verified {total} cocotb tests", flush=True)

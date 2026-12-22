"""Read the three mapped designs and reject incomplete timing or simulation data."""
import csv
import json
from pathlib import Path
import re
import sys


def timing(directory):
    log = (directory / "timing.log").read_text()
    if "Error:" in log or "Path Type: max" not in log or "Path Type: min" not in log:
        raise ValueError(f"{directory}: missing min/max paths")
    # OpenSTA lists the constant outputs of the corner node as unconstrained.
    # Check each exception against the mapped netlist independently.
    ports = json.loads((directory / "mapped.json").read_text())["modules"]["lif_mesh_node_2d"]["ports"]
    constants = set()
    for name, port in ports.items():
        if port["direction"] == "output":
            for i, bit in enumerate(port["bits"]):
                if bit in ("0", "1"):
                    constants.add(name if len(port["bits"]) == 1 else f"{name}[{i}]")
    warnings = re.findall(r"^Warning: (.*)$", log, re.M)
    if warnings:
        if len(warnings) != 1 or "unconstrained endpoints" not in warnings[0]:
            raise ValueError(f"{directory}: unexpected timing warnings {warnings}")
        listed = set(log.split(warnings[0], 1)[1].split("Startpoint:", 1)[0].split())
        if constants != listed or len(listed) != 37:
            raise ValueError(f"{directory}: unconstrained endpoints require review {listed ^ constants}")
    setup, hold = map(float, re.findall(r"^worst slack (-?\d+\.\d+)$", log, re.M))
    return setup, hold, len(constants)


def rows():
    for directory in map(Path, ("historical", "blocking", "buffered")):
        stats = json.loads((directory / "stat.json").read_text())["design"]
        cells = stats["num_cells_by_type"]
        if any(cell.startswith("$") and cell != "$scopeinfo" for cell in cells):
            raise ValueError(f"{directory}: unmapped cells")
        if directory.name != "historical" and re.search(
                r"^Latch inferred", (directory / "synthesis.log").read_text(), re.M):
            raise ValueError(f"{directory}: inferred latch")
        registers = sum(n for cell, n in cells.items() if cell.startswith("DFF"))
        setup, hold, constants = timing(directory)
        for profile in ("paced", "burst"):
            log = (directory / f"{profile}.log").read_text()
            line, = re.findall(r"^METRICS (.*)$", log, re.M)
            m = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", line)}
            passed = m["delivered"] == m["emitted"] and not m["errors"]
            if m["emitted"] != 128 or passed == (directory.name == "historical" and profile == "burst"):
                raise ValueError(f"{directory}: unexpected result for {profile}")
            yield dict(
                design=directory.name, workload=profile, area_um2=stats["area"],
                cells=stats["num_cells"] - cells.get("$scopeinfo", 0), dff=registers,
                setup_ns=setup, hold_ns=hold, constant_outputs=constants,
                emitted=m["emitted"], delivered=m["delivered"], correct=passed,
                completion_cycles=m["elapsed"] if passed else "",
                events_per_cycle=round(m["delivered"]/m["elapsed"], 5) if passed else "",
                mean_latency=round(m["latency_sum"]/m["delivered"], 5) if passed else "",
                max_latency=m["max_latency"] if passed else "",
                peak_masks=m["peak_masks"], tick_stalls=m["tick_stalls"],
                observed_io_toggles=m["toggles"],
            )


if __name__ == "__main__":
    results = list(rows())
    writer = csv.DictWriter(sys.stdout, fieldnames=results[0].keys(), lineterminator="\n")
    writer.writeheader()
    writer.writerows(results)

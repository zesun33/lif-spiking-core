# lif-spiking-core

<!-- BEGIN GENERATED PROJECT GUIDE -->

## Purpose and first steps

Verify a buffered spiking processor and a synchronized 2×2 mesh.

**Who it is for:** RTL and neuromorphic-computing developers studying event-driven neuron tiles and routing.

**First task:** Run the fixed and randomized regressions, then compare one and four masks.

**What to expect:** An independent neuron model, packet ledger and a throughput versus latency comparison.

**Current scope:** The four-mask FIFO passed 544 event-timing cases and the 32-spike mesh drained in 37 clocks. Node mapping uses pre-placement estimates.

**Start here:** [Verification and negative controls](VERIFICATION.md).

**Related projects:** [hw-verification-suite](https://github.com/zesun33/hw-verification-suite), [mcp-cocotb](https://github.com/zesun33/mcp-cocotb), [rust-systems-track](https://github.com/zesun33/personal-projects/tree/main/rust-systems-track).

[Choose another project](https://github.com/zesun33/personal-projects/blob/main/GETTING_STARTED.md).
<!-- END GENERATED PROJECT GUIDE -->

## 1. The event-delivery experiment

Can a 2x2 neuromorphic mesh preserve each event under congestion? The historical sender repeated one event in 49 directed pair cases and lost a second firing in three repeated-neuron cases. The updated packetizer stores a separate mask for each accepted firing timestep. It passes all 544 cases. A 32-event fan-in to one tile drained in 37 clocks in the directed mesh test.

At the single-node boundary, four mask slots finished the stalled 128-event workload in **195 clocks** versus **314 clocks** for one slot. The deeper queue also increased mean firing-to-delivery latency. The [comparison](results/node-comparison/README.md) shows the raw counts, setup and hold estimates, area and measurement limits.

- Start with the [event and timestep contract](ARCHITECTURE.md).
- Read the [regression matrix](VERIFICATION.md) for the independent model, negative controls and coverage limits.
- Follow the [verification commands](#3-reproduce-the-experiments) to repeat the tests and compare architectures.

The top-level `lif_mesh_2x2` now exposes ready/valid injection, configuration and timestep admission, a completion pulse and a sticky protocol error. Wire the new injection inputs even when unused. Hold requests until accepted. A held tick may represent multiple accepted steps. The comparison uses the single node, while the complete mesh waits for each global step to drain.

## 2. Physical Design Results (Nangate45)

The tables and layout images below predate the queue and barrier changes. The historical scripts run global routing with placement-based parasitic estimates. The saved DEFs contain no detailed signal routing records despite their filenames. Rerun implementation for the updated design before using any physical metrics.

The old frequency estimates use the reported setup slack at a 10 ns constraint. The raw historical timing reports and tool manifests are unavailable. A higher clock target would require a new implementation run.

OpenROAD flow scripts and Nangate45 implementation artifacts are provided for the modules below:

| Reported implementation metric | 8x8 LIF Tile (`lif_tile_8x8`) | 5-Port AER Router (`lif_router_2d`) | Notes / Standard Cell Library |
| :--- | :---: | :---: | :--- |
| **PDK Library** | `Nangate45` | `Nangate45` | FreePDK45 open standard cells |
| **Standard Cell Count** | **8,951 cells** | **1,862 cells** | Standard combinational + DFFR_X1 cells |
| **Sequential Elements** | 778 DFFs (29.1%) | 367 DFFs (50.7%) | Edge-triggered flip-flops |
| **Die Dimensions** | **197.7 × 197.7 µm** | **112.5 × 112.5 µm** | Snapped to placement tracks |
| **Core Cell Utilization** | **45.40%** | **45.82%** | Recorded target or utilization |
| **Target Clock** | 100.0 MHz (10.0 ns) | 100.0 MHz (10.0 ns) | SDC clock constraints |
| **Worst Negative Slack (WNS)** | **0.00 ns** | **0.00 ns** | Zero timing violations |
| **Total Negative Slack (TNS)** | **0.00 ns** | **0.00 ns** | Historical timing estimate |
| **Worst Setup Slack** | **+5.27 ns** | **+7.85 ns** | Positive setup timing margin |
| **Max Frequency (Fmax)** | **≈ 211.4 MHz** | **≈ 465.1 MHz** | Timing-derived estimate; not a silicon measurement |
| **Historical DEF** | [`lif_tile_8x8.routed.def`](./lif_tile_8x8.routed.def) | [`lif_router_2d.routed.def`](./lif_router_2d.routed.def) | Placement and connectivity only |

---

## 3. Reproduce the experiments

The full simulation profile expects Linux x86-64, Podman and the matching [hw-verification-suite](https://github.com/zesun33/hw-verification-suite) in a sibling checkout or at `HW_VERIFICATION_ROOT`. The verification runner uses temporary copies and downloads three hash-pinned Python wheels. Set `HW_VERIFY_WHEELS` to a local wheel directory for offline runs.

```bash
podman pull ghcr.io/zesun33/verilog:v0.2.0
./scripts/verify.sh --quick
./scripts/verify.sh
```

The quick check skips simulation. The full run uses Icarus, cocotb, PyUVM and the shared checkers. The separate architecture comparison requires the recorded baseline commit in Git history, the ASIC image and the Nangate45 typical liberty file. It writes into a new temporary directory or a new path supplied as its first argument.

```bash
podman pull ghcr.io/zesun33/asic:v0.2.0
./scripts/compare_nodes.sh
```

## 4. Historical implementation metrics (Nangate45)

Previously reported Yosys/OpenROAD results on the **Nangate45 Open Cell Library** are summarized below. The same historical limits apply here.

| Hierarchy / Design Module | Standard Cell Count | Die Dimensions (µm) | Core Area (µm²) | Utilization | Clock Target | Reported setup slack | Estimated Fmax | Historical DEF |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **`lif_tile_8x8`** (Core Tile) | 8,951 | 197.7 × 197.7 | 39,085 | 45.0% | 100 MHz (10 ns) | **+5.27 ns** | **211.4 MHz** | `lif_tile_8x8.routed.def` |
| **`lif_router_2d`** (5-Port NoC Router) | 1,862 | 112.5 × 112.5 | 12,656 | 45.0% | 100 MHz (10 ns) | **+7.85 ns** | **465.1 MHz** | `lif_router_2d.routed.def` |
| **`lif_mesh_2x2`** (4-Core SoC) | 32,351 | 756.6 × 756.6 | 483,677 | 45.1% | 100 MHz (10 ns) | **+7.12 ns** | **347.2 MHz** | `lif_mesh_2x2.routed.def` |


# How much does a firing-mask queue help?

For one node under the burst workload, the four-mask design delivered all 128 events in 195 clocks. The one-mask design took 314 clocks. Four slots improved accepted-event throughput by 61% and added 33 flip-flops. The trade-off was longer time spent waiting after a neuron fired.

[Recorded CSV](summary.csv) · [Staged input hashes](inputs.sha256) · [Image IDs and digests](images.txt) · [Historical revision](baseline.txt)

## Reproduction

Run `./scripts/compare_nodes.sh` from the repository root. It stages the historical RTL from Git revision `da00cc99038efab0cabdd1fdd2f76e7413da2125` and the current RTL with `MASK_DEPTH` set to 1 and 4. The default liberty path is `../mcp-openroad/platforms/nangate45/NangateOpenCellLibrary_typical.lib`. Override with `NANGATE45_LIB`. The runner requires the local Verilog and ASIC v0.2.0 images, in that order for simulation and synthesis. The recorded image list shows ASIC first and Verilog second. The output directory contains the test logs, mapped netlists, static timing reports, input hashes and CSV.

The [same testbench](../../tests/node_load_tb.sv) requests 16 row events and 48 ticks. Each firing produces a full mask routed east to axons 0 through 7. The driver preserves transaction order and waits for each implementation to become ready. Accepted input times therefore vary. The historical design has no tick-ready port.

| Architecture | Burst deliveries | Clocks | Events/clock | Mean / maximum latency in clocks | Peak masks | Stalled tick cycles | Sampled I/O transitions |
|---|---:|---:|---:|---:|---:|---:|---:|
| Historical | 34/128 | — | — | — | 1 | 0 | 326 |
| Blocking | 128/128 | 314 | 0.408 | 8.41 / 41 | 1 | 221 | 576 |
| Buffered | 128/128 | 195 | 0.656 | 33.63 / 54 | 4 | 74 | 486 |

In the burst case the receiver stalls for the first 36 cycles and every fifth cycle thereafter. The blocking design delays admission more often, so events spend less time queued after firing. In the paced case the receiver stays ready and the driver spaces row events by at least 20 clocks. All three delivered 128/128 in 313 clocks at a mean latency of 5.5 clocks.

- Completion runs from the initial offered row event through the final packet transfer, inclusive. Latency runs from the sampled firing to its east-port handshake. Failed runs omit performance results.
- Occupancy counts committed nonempty masks. The historical count indicates an active pending bitset. A stalled tick cycle is a cycle with a pending request and no admission.
- Activity counts bit changes on the eight observed spikes, east valid and east payload sampled each clock, with invalid payloads set to zero. The bench includes a 16-cycle drain guard. Internal switching, physical capacitance and energy are outside this measurement.
- The separate [fixed-spacing test](../../tests/packet_regression_tb.sv) must reproduce the old 49 duplicate cases and three dropped events, then pass all 544 for the default buffered design. The one-mask design needs backpressure, so it uses the handshake-aware workloads.

## Synthesis and static timing

| Architecture | Mapped cells | Flip-flops | Library area (µm²) | Setup slack (ns) | Hold slack (ns) |
|---|---:|---:|---:|---:|---:|
| Historical | 9,599 | 1,136 | 16,208.178 | +4.4243 | +0.0871 |
| Blocking | 9,582 | 1,132 | 16,132.368 | +4.6456 | +0.0871 |
| Buffered | 9,485 | 1,165 | 16,196.474 | +4.9106 | +0.0871 |

These are pre-placement results for the (0,0) node under one common 10 ns ideal clock, 1 ns I/O delays and 5 fF output loads. The tools were Yosys 0.38+92 with ABC, the Nangate45 typical library and OpenSTA 2.5.0. Cell counts exclude Yosys scope metadata. Small area differences reflect the whole implementation, including synthesized router changes. The mapped design has no interconnect or clock-tree parasitics.

OpenSTA lists 37 outputs as unconstrained. The comparison checks all 37 against the mapped JSON for constant bits. At (0,0), the north and west valid and packet buses cannot carry traffic. The south packet's destination X bits must be zero. Any unexpected endpoint or missing min/max path aborts extraction. The results support a comparison at this mapping stage only. The RTL regressions exercise functional behavior. Gate-level equivalence, physical closure, fabricated performance and power remain unverified.

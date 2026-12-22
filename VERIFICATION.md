# Verification of the buffered node and mesh

The recorded run used Icarus Verilog 12.0, cocotb 2.1.0, seed 294 and the pinned shared verification profile. Run `./scripts/verify.sh` to repeat it. A fresh simulation directory and XML file are required for every module. Missing, skipped, empty and failed results fail the suite.

| Suite | Result | What it checks |
|---|---:|---|
| Original neuron, tile, router and mesh tests | 4 + 8 + 5 + 5 passed | Arithmetic, recovery, configuration, basic links and tile pipeline |
| Shared PyUVM tile environment | 1 passed | 752 monitored cycles, 436 firing events, zero golden mismatches |
| [Mesh contract](tests/test_mesh_contract.py) | 4 passed | External injection, 32-event fan-in, signed workloads, configuration, invalid requests and reset |
| [Router flow](tests/test_router_flow.py) | 2 passed | Late contenders during a stall and 160 packets per seed at an interior router with all five ports |
| [Fixed timing](tests/packet_regression_tb.sv) | 504 + 40 passed | Each ordered distinct pair at 2–10 clocks and each repeated neuron at 6–10 clocks |
| [Node workloads](tests/node_load_tb.sv) | 4 passed | One and four masks, paced and burst workloads, occupancy, stable local offers and ordered deliveries |

The first four rows total 29 cocotb tests. The remaining rows are separate Icarus testbenches. The [architecture comparison](results/node-comparison/README.md) additionally requires the historical RTL to fail its directed controls. Its placement and timing limits are described there.

## Observability and negative controls

The original mesh smoke tests include internal state deposits. The new mesh tests drive only public ports. Each node has its own [software model](tests/golden_lif_model.py). Predictions follow the delivered local packet order and independently determine the expected outgoing packet multiset. Duplicate, missing and corrupted packets fail the ledger. The tests compare every neuron's membrane, spike and refractory state, including during drain. Routing tables remain fixed while active.

With four full firing masks aimed at (1,1), the mesh completed in 37 clocks after accepting the tick. The test bound is 256 clocks with valid destinations, no new external inputs during the step and local sinks ready. It is a regression limit for that workload. Randomized router stalls use seeds 73, 294 and 911, fill every input queue and exercise simultaneous enqueue/dequeue and wraparound. The checker bounds wait in successful contested transfers. Permanent receiver stalls preclude a general latency bound.

The shared scoreboard uses the actual tile inputs and settled post-edge outputs. A temporary one-count error in subtractive reset first failed on monitored cycle 69. All eight membranes read 164 where the model expected 163, although the spike and refractory masks still matched. Run [the negative control](scripts/check_mutation.sh) to require this failure on a disposable copy. The shared package also has explicit negative tests for missing, duplicated, stalled and numerically corrupted observations.

The updated PyUVM sequence resets the tile, programs a threshold-valued diagonal matrix and fires distinct groups on adjacent ticks. It exercises all 12 reachable pairs in the 20-bin firing/refractory cross, increasing the raw cross coverage from 25% to 60%. With the default two-tick refractory period, every firing neuron is already refractory in that post-edge sample. The other eight pairs require more firing than refractory neurons. This covers the selected bins only.

## Historical tile report

This document preserves recorded simulation outcomes and coverage values. It is not a fresh regression result or physical signoff certificate. Assertion examples below describe monitored properties; they do not establish formal proof coverage. See the README for implementation evidence limits.

## 1. Verification Strategy & Methodologies

The verification plan for `lif_tile_8x8` covers the following RTL behaviors:
1. **Mathematical Accuracy**: Cycle-accurate bit-level equivalence against a Python golden reference model (`tests/golden_lif_model.py`).
2. **Constrained-Random Verification (CRV)**: Random stimulus generation under varying Poisson arrival processes; this is simulation, not a formal proof.
3. **Protocol Invariants & SVA Assertions**: Temporal checking of safety properties across clock boundaries.
4. **Functional Cross-Coverage Closure**: Quantitative tracking of multi-dimensional corner states.

---

## 2. Test Execution Matrix

| Test Identifier | Category | Scenarios Exercised | Cycles / Steps | Result |
| :--- | :---: | :--- | :---: | :---: |
| `test_tile_config_programming_and_readback` | Unit / Protocol | 64-synapse SRAM writes, deterministic signed patterns, readback data latency | 131.5 ns | **PASS** |
| `test_tile_column_ingress_and_pipeline_sum` | Microarchitecture | Option 1C parallel column tree, signed addition, Option 2B 1-cycle pipeline register | 13.5 ns | **PASS** |
| `test_tile_parallel_firing_and_subtractive_reset` | Functional | Simultaneous 8-neuron threshold breach, subtractive reset voltage preservation | 69.5 ns | **PASS** |
| `test_tile_refractory_recovery` | Functional | Dead-time countdown, spike suppression during refractory, post-refractory reactivation | 57.5 ns | **PASS** |
| `test_tile_crv_poisson_profile_c_500_timesteps` | CRV / System | 500 algorithmic timesteps, Poisson spike generation (10% $\to$ 90% sparsity sweep), 210 output spikes | 1,067.5 ns | **PASS** |
| `test_tile_corner_case_positive_saturation_clamp` | Corner Case | Massive excitatory current pulse driving $V_{\text{mem}} > +32767$, positive saturation clamping | 108.5 ns | **PASS** |
| `test_tile_corner_case_negative_hyperpolarization_clamp` | Corner Case | Massive inhibitory current pulse driving $V_{\text{mem}} < V_{\text{rest}}$, resting potential floor clamping | 98.5 ns | **PASS** |
| `test_tile_concurrent_config_write_hazard` | Hazard / Stress | Simultaneous SRAM weight programming during active streaming axon spike integration | 69.5 ns | **PASS** |
| `run_uvm_verification_suite` | UVM System | PyUVM phased testbench, BFM driver, passive monitor, TLM scoreboard, SVA refractory assertions, CRV stimulus | 640.5 ns | **PASS** |

**Total Regression Status**: **9/9 PASS (100% Passing, 0 Mismatches, 0 Protocol Violations)**.

---

## 3. Protocol Assertions & Invariant Formalization

### A. Refractory Temporal Invariant
A biological neuron cannot emit an action potential while in its absolute refractory period. In SystemVerilog Assertions:
```systemverilog
property p_no_spike_while_refractory;
    @(posedge clk) disable iff (!rst_n)
    in_refractory_bus[i] |=> !neuron_spikes_out[i];
endproperty
```
- **Monitored Cycles**: 638 transactions
- **Violations Detected**: **0**

### B. Membrane Saturation Bounds
Membrane voltage must never wrap around or overflow:
```systemverilog
property p_membrane_bounds;
    @(posedge clk) disable iff (!rst_n)
    (v_mem >= v_rest) && (v_mem <= 16'sh7FFF);
endproperty
```
- **Violations Detected**: **0**

---

## 4. Functional Coverage Report

Extracted via `cocotb-coverage` across 638 stimulus and egress cycles:

```text
======================================================================
Functional Coverage Breakdown:
  - lif_cov.axon_density          : 100.0%  (Bins: 0, 1, 2, 4, 8 active axons)
  - lif_cov.timestep_tick         : 100.0%  (Bins: 0, 1 sync pulses)
  - lif_cov.cross_stimulus_sync   : 100.0%  (Cross: density x tick)
  - lif_cov.spike_count           :  60.0%  (Parallel firing count)
  - lif_cov.refractory_count      :  75.0%  (Refractory neuron count)
  - lif_cov.cross_output_state    :  25.0%  (Cross: firing x refractory)
======================================================================
```

**Recorded simulation conclusion**: The listed 9 tests passed in the recorded run. The listed stimulus bins reached 100%, while output-state coverage remains partial (25% for the reported cross). These results cover the exercised RTL behaviors; they do not establish complete verification, timing closure, or manufacturing readiness.

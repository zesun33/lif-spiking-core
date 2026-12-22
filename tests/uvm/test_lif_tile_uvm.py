"""test_lif_tile_uvm.py — Top-level PyUVM Test for LIF 8x8 Neuromorphic Core Tile."""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge
from pyuvm import (
    uvm_env,
    uvm_test,
    uvm_sequence,
    uvm_sequencer,
    uvm_root,
)
from tests.golden_lif_model import GoldenLifTile
from hw_verification.vip.lif import (
    AxonSpikeSeqItem,
    LifTileDriver,
    LifTileMonitor,
    LifTileScoreboard,
    TileConfigSequence,
    PoissonCRVSequence,
    DirectedCornerCoverageSequence,
)


# A just-fired neuron immediately enters refractory. For this two-tick
# configuration every count pair with spikes > refractory is impossible.
REACHABLE = {(s, r) for s in (0, 1, 2, 4, 8) for r in (0, 1, 4, 8) if s <= r}


class OutputPairs(uvm_sequence):
    """Use disjoint sets of previous and current spikes. Each fires at threshold."""

    async def body(self):
        for spikes, refractory in sorted(REACHABLE):
            current = (1 << spikes) - 1
            previous = ((1 << refractory) - 1) ^ current
            for mask in (previous, current, 0, 0):
                item = AxonSpikeSeqItem(spike_vector=mask, timestep_tick=1)
                await self.start_item(item)
                await self.finish_item(item)


class LifTileEnv(uvm_env):
    """Encapsulates Sequencer, Driver, Monitor, and Scoreboard into a unified UVM verification environment."""

    def build_phase(self):
        super().build_phase()
        self.seqr = uvm_sequencer("seqr", self)
        self.driver = LifTileDriver("driver", self)
        self.monitor = LifTileMonitor("monitor", self)
        self.scoreboard = LifTileScoreboard("scoreboard", self)

    def connect_phase(self):
        super().connect_phase()
        self.scoreboard.reference = GoldenLifTile()
        self.driver.seq_item_port.connect(self.seqr.seq_item_export)
        self.monitor.ap.connect(self.scoreboard.fifo_mon.analysis_export)


class LifTileUvmTest(uvm_test):
    """Top-level UVM Test running multi-sequence verification with CRV and coverage closure."""

    def build_phase(self):
        super().build_phase()
        self.env = LifTileEnv("env", self)

    async def run_phase(self):
        self.raise_objection()
        dut = cocotb.top

        # ----------------------------------------------------------------------
        # Phase 1: Synaptic Weight Crossbar Configuration
        # ----------------------------------------------------------------------
        self.logger.info("Executing UVM Sequence: TileConfigSequence (64 Synapses)...")
        cfg_seq = TileConfigSequence("cfg_seq")
        await cfg_seq.start(self.env.seqr)

        # ----------------------------------------------------------------------
        # Phase 2: Constrained-Random Verification (CRV) Poisson Stimulus
        # ----------------------------------------------------------------------
        self.logger.info("Executing UVM Sequence: PoissonCRVSequence (60 Timesteps)...")
        crv_seq = PoissonCRVSequence("crv_seq", num_timesteps=60, cycles_per_step=4)
        await crv_seq.start(self.env.seqr)

        # ----------------------------------------------------------------------
        # Phase 3: Coverage-Driven Feedback Loop (Targeted Corner Cases)
        # ----------------------------------------------------------------------
        self.logger.info("Executing UVM Sequence: DirectedCornerCoverageSequence...")
        corner_seq = DirectedCornerCoverageSequence("corner_seq")
        await corner_seq.start(self.env.seqr)

        # Start a known zero-state experiment through the public reset pin.
        await FallingEdge(dut.clk)
        dut.rst_n.value = 0
        await FallingEdge(dut.clk)
        dut.rst_n.value = 1
        diagonal = [[100 if r == c else 0 for c in range(8)] for r in range(8)]
        await TileConfigSequence("diagonal", weight_matrix=diagonal).start(self.env.seqr)
        await OutputPairs("reachable").start(self.env.seqr)

        # Allow pipeline to drain and final spikes to be captured
        for _ in range(12):
            await FallingEdge(dut.clk)
        observed = self.env.scoreboard.output_pairs
        missing = REACHABLE - observed
        assert not missing, f"missing firing/refractory bins {missing}"
        assert all(s <= r for s, r in observed), "firing count exceeds refractory count"
        self.logger.info("Observed all %d reachable output pairs", len(REACHABLE))

        self.drop_objection()


@cocotb.test()
async def run_uvm_verification_suite(dut):
    """Cocotb entrypoint instantiating the PyUVM hierarchy and running the test."""
    # 1. Start Free-Running Clock (100 MHz, 10 ns period)
    clock = Clock(dut.clk, 10, unit="ns")
    cocotb.start_soon(clock.start())

    # 2. Apply Asynchronous Deterministic Hardware Reset
    await FallingEdge(dut.clk)
    dut.rst_n.value = 0
    dut.timestep_tick.value = 0
    dut.spike_in_valid.value = 0
    dut.axon_spikes_in.value = 0
    dut.cfg_we.value = 0
    dut.cfg_addr.value = 0
    dut.cfg_wdata.value = 0
    dut.v_threshold.value = 100
    dut.v_rest.value = 0

    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    await FallingEdge(dut.clk)

    # 3. Launch PyUVM Standard Test Hierarchy
    await uvm_root().run_test("LifTileUvmTest")

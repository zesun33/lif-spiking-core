"""End-to-end mesh checks. Only the external ports drive the DUT."""
import random

import cocotb
from cocotb.triggers import FallingEdge, Timer
from hw_verification.vip.aer import EventLedger
from tests.golden_lif_model import GoldenLifTile
from tests.test_lif_mesh_2x2 import pack_routing_table, reset_mesh_soc
from tests.test_lif_router_2d import encode_packet

NODES = ("00", "10", "01", "11")


class MeshModel:
    """Independent cycle model for each tile, fed in observed delivery order."""

    def __init__(self, dut, routes):
        self.dut = dut
        self.routes = routes
        self.tiles = [GoldenLifTile(v_threshold=100) for _ in NODES]
        self.nodes = [getattr(dut, f"u_node_{name}") for name in NODES]
        self.events = EventLedger()
        self.active = False
        self.count = 0
        self.fired = 0
        for name, table in zip(NODES, routes):
            getattr(dut, f"routing_table_{name}").value = pack_routing_table(table)

    async def cycle(self, *, tick=False, packet=None, cfg=None):
        dut = self.dut
        dut.timestep_tick.value = int(tick)
        dut.inject_valid.value = int(packet is not None)
        dut.inject_packet.value = packet or 0
        dut.cfg_we.value = int(cfg is not None)
        if cfg is not None:
            dut.cfg_node_sel.value, dut.cfg_addr.value, dut.cfg_wdata.value = cfg
        await Timer(1, unit="ns")
        assert not int(dut.protocol_error.value)
        injected = self.events.handshake("inject", packet is not None,
                                         int(dut.inject_ready.value), packet)
        accepted = self.events.handshake("tick", tick, int(dut.timestep_ready.value), 1)
        done = int(dut.timestep_done.value)
        if self.active:
            assert not int(dut.inject_ready.value) and not int(dut.timestep_ready.value)
            assert not int(dut.cfg_ready.value)
            self.count += 1
            assert self.count <= 256, "mesh did not drain in 256 clocks"
        if done:
            assert self.active
            # External requests may legally be held for the next interval.
            assert not self.events.pending
            assert not any(tile.col_valid_pipe or tile.timestep_tick_pipe for tile in self.tiles)
            self.active = False
        if accepted:
            assert not self.active and not self.events.pending
            assert not any(tile.col_valid_pipe or tile.timestep_tick_pipe for tile in self.tiles)
            self.active = True
            self.count = 0
        if injected:
            self.events.expect(packet)

        predicted = []
        for i, (node, tile) in enumerate(zip(self.nodes, self.tiles)):
            # The ledger predicts each packet from the software firing masks.
            # Do not infer a delivery from the DUT's own neuron response.
            has_event = bool(node.router_local_out_valid.value)
            axons = 0
            if has_event:
                assert int(node.router_local_out_ready.value)
                delivered = int(node.router_local_out_packet.value)
                self.events.receive(delivered)
                assert (delivered >> 12 & 7, delivered >> 9 & 7) == (i % 2, i // 2)
                axons = 1 << (delivered >> 6 & 7)
            if cfg is not None:
                assert int(dut.cfg_ready.value)
            write = cfg is not None and i == cfg[0]
            spikes, potentials, refractory = tile.step(
                axons, has_event, accepted, cfg_we=write,
                cfg_addr=cfg[1] if write else 0, cfg_wdata=cfg[2] if write else 0,
            )
            predicted.append((spikes, potentials, refractory))
            for n, bit in enumerate(spikes):
                if bit:
                    self.events.expect(encode_packet(*self.routes[i][n], i % 2, i // 2))
                    self.fired += 1

        await FallingEdge(dut.clk)
        for i, (spikes, potentials, refractory) in enumerate(predicted):
            node = self.nodes[i]
            assert int(node.tile_spikes_out.value) == sum(x << n for n, x in enumerate(spikes))
            assert int(node.tile_refractory_bus.value) == sum(x << n for n, x in enumerate(refractory))
            actual = [node.u_tile.gen_lif_neurons[n].u_neuron.v_mem.value.to_signed()
                      for n in range(8)]
            assert actual == potentials, (NODES[i], actual, potentials)
        return accepted, injected, done

    async def send(self, packet):
        for _ in range(256):
            if (await self.cycle(packet=packet))[1]:
                return
        raise AssertionError("external packet not accepted")

    async def step(self):
        for _ in range(256):
            if (await self.cycle(tick=True))[0]:
                break
        else:
            raise AssertionError("step was never granted")
        while not (await self.cycle())[2]:
            pass
        self.events.check_drained()


@cocotb.test()
async def test_32_spikes_full_fanin_and_barrier(dut):
    await reset_mesh_soc(dut)
    model = MeshModel(dut, [[(1, 1, n) for n in range(8)] for _ in NODES])
    for node in range(4):
        for n in range(8):
            await model.cycle(cfg=(node, n, 120))
    for node in range(4):
        await model.send(encode_packet(node % 2, node // 2, 0, 7, 7))
    await model.step()
    assert model.fired == 32 and model.events.received == 36
    dut._log.info("32 generated events delivered in %d clocks from accepted tick", model.count)
    # Refractory exit, then full traffic again. Hold both the next tick and
    # an injection. Tick wins and injection cannot sneak into that timestep.
    await model.step()
    await model.step()
    for node in range(4):
        await model.send(encode_packet(node % 2, node // 2, 0, 7, 7))
    for _ in range(256):
        if (await model.cycle(tick=True))[0]:
            break
    assert model.active
    packet = encode_packet(1, 0, 1, 7, 7)
    for _ in range(256):
        accepted, injected, _ = await model.cycle(tick=True, packet=packet)
        assert not injected
        if accepted:
            break
    else:
        raise AssertionError("held step failed to resume")
    await model.send(packet)
    await model.step()
    assert model.fired == 64 and model.events.received == 73


@cocotb.test()
async def test_signed_weights_and_independent_step_model(dut):
    await reset_mesh_soc(dut)
    rng = random.Random(294)
    routes = [[(rng.randrange(2), rng.randrange(2), rng.randrange(8)) for _ in range(8)]
              for _ in NODES]
    model = MeshModel(dut, routes)
    for i in range(4):
        for address in range(64):
            await model.cycle(cfg=(i, address, rng.randrange(-90, 128)))
    for _ in range(18):
        for _ in range(rng.randrange(1, 24)):
            await model.send(encode_packet(rng.randrange(2), rng.randrange(2), rng.randrange(8), 7, 7))
        await model.step()
    assert model.fired > 0
    assert model.events.received == model.events.sent


@cocotb.test()
async def test_invalid_destinations_and_reset_recovery(dut):
    await reset_mesh_soc(dut)
    for bad in (0, encode_packet(2, 0, 1), encode_packet(0, 2, 1), None):
        if bad is None:
            dut.routing_table_11.value = pack_routing_table([(1, 1, 0)] * 7 + [(1, 2, 0)])
            dut.timestep_tick.value = 1
        else:
            dut.inject_valid.value = 1
            dut.inject_packet.value = bad
        await Timer(1, unit="ns")
        assert not int(dut.inject_ready.value)
        if bad is None:
            assert not int(dut.timestep_ready.value)
        await FallingEdge(dut.clk)
        assert int(dut.protocol_error.value)
        dut.inject_valid.value = 0
        dut.timestep_tick.value = 0
        dut.routing_table_11.value = 0
        await FallingEdge(dut.clk)
        assert not int(dut.timestep_ready.value) and not int(dut.inject_ready.value)
        dut.rst_n.value = 0
        await FallingEdge(dut.clk)
        dut.rst_n.value = 1
        await FallingEdge(dut.clk)
        assert not int(dut.protocol_error.value) and int(dut.timestep_ready.value)


@cocotb.test()
async def test_reset_cancels_active_step_and_queued_packets(dut):
    await reset_mesh_soc(dut)
    model = MeshModel(dut, [[(1, 1, 0)] * 8 for _ in NODES])
    for n in range(8):
        await model.cycle(cfg=(0, n, 120))
    await model.send(encode_packet(0, 0, 0))
    for _ in range(20):
        if (await model.cycle(tick=True))[0]:
            break
    assert model.active
    for _ in range(4):
        await model.cycle()
    assert model.events.pending
    dut.rst_n.value = 0
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    model = MeshModel(dut, model.routes)
    for _ in range(24):
        assert not (await model.cycle())[2]
    await model.step()
    assert model.fired == 0 and model.events.received == 0

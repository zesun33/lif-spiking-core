"""Five-direction flow tests on an interior router with coordinates (1,1)."""
from collections import deque
import random

import cocotb
from cocotb.triggers import FallingEdge, Timer
from hw_verification.vip.aer import EventLedger
from tests.test_lif_router_2d import encode_packet, reset_router

PORTS = ("local", "north", "south", "east", "west")
DESTS = ((1, 1), (1, 0), (1, 2), (2, 1), (0, 1))


@cocotb.test()
async def test_stalled_offer_protected_from_later_request(dut):
    await reset_router(dut)
    first = encode_packet(2, 1, 4)
    later = encode_packet(2, 1, 5)
    dut.east_out_ready.value = 0
    dut.west_in_valid.value = 1
    dut.west_in_packet.value = first
    await FallingEdge(dut.clk)
    dut.west_in_valid.value = 0
    # No transfer yet. The subsequent local request has higher initial priority.
    assert int(dut.east_out_packet.value) == first
    dut.local_in_valid.value = 1
    dut.local_in_packet.value = later
    await FallingEdge(dut.clk)
    dut.local_in_valid.value = 0
    for _ in range(8):
        assert int(dut.east_out_valid.value) and int(dut.east_out_packet.value) == first
        await FallingEdge(dut.clk)
    dut.east_out_ready.value = 1
    await FallingEdge(dut.clk)
    assert int(dut.east_out_valid.value) and int(dut.east_out_packet.value) == later
    await FallingEdge(dut.clk)
    assert int(dut.idle.value)


@cocotb.test()
async def test_randomized_five_way_stalls_and_fifo_wrap(dut):
    await reset_router(dut)
    for seed in (73, 294, 911):
        rng = random.Random(seed)
        events = EventLedger()
        queues = [deque() for _ in PORTS]
        # Pack input ID into the source to verify the exact head of each FIFO.
        streams = [
            deque(encode_packet(*DESTS[3 if i < 8 else rng.randrange(5)], i % 8, src_x=p)
                  for i in range(32)) for p in range(5)
        ]
        misses = [0] * 5
        full, stalls, simultaneous, served = set(), set(), set(), set()
        for cycle in range(2000):
            for p, name in enumerate(PORTS):
                getattr(dut, name + "_in_valid").value = int(bool(streams[p]))
                getattr(dut, name + "_in_packet").value = streams[p][0] if streams[p] else 0
                getattr(dut, name + "_out_ready").value = int(
                    cycle >= 12 and (cycle > 500 or rng.random() < 0.65)
                )
            await Timer(1, unit="ns")
            popped = set()
            for p, name in enumerate(PORTS):
                valid = int(getattr(dut, name + "_out_valid").value)
                ready = int(getattr(dut, name + "_out_ready").value)
                data = int(getattr(dut, name + "_out_packet").value) if valid else 0
                if valid and not ready:
                    stalls.add(p)
                if not events.handshake(name, valid, ready, data):
                    continue
                served.add(p)
                assert (data >> 12 & 7, data >> 9 & 7) == DESTS[p]
                src = data >> 3 & 7
                assert src not in popped and queues[src] and queues[src][0] == data
                popped.add(src)
                events.receive(data)
                # Fairness is measured in successful services on a contested
                # output. An externally stalled sink need not make progress.
                for i, queue in enumerate(queues):
                    if queue and ((queue[0] >> 12 & 7, queue[0] >> 9 & 7) == DESTS[p]):
                        misses[i] = 0 if src == i else misses[i] + 1
                        assert misses[i] < 5, f"starved input {i} at service {cycle}"
            for p, name in enumerate(PORTS):
                ready = int(getattr(dut, name + "_in_ready").value)
                assert ready == (len(queues[p]) < 4)
                if not ready:
                    full.add(p)
                if p in popped:
                    queues[p].popleft()
                if streams[p] and ready:
                    data = streams[p].popleft()
                    queues[p].append(data)
                    events.expect(data)
                    if p in popped:
                        simultaneous.add(p)
            await FallingEdge(dut.clk)
            if not any(streams) and not any(queues):
                break
        else:
            raise AssertionError(f"did not drain seed {seed}")
        assert int(dut.idle.value)
        assert full == served == simultaneous == set(range(5))
        assert 3 in stalls and events.received == 160
        events.check_drained()

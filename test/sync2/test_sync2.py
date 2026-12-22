import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

@cocotb.test()
async def test_sync2(dut):
    dut._log.info("Start")

    # Set the clock period to 10 us (100 KHz)
    clock = Clock(dut.clk, 10, unit="us")
    cocotb.start_soon(clock.start())

    # Reset
    dut._log.info("Reset")
    dut.d_a.value = 1
    dut.d_b.value = 0b011
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    assert dut.q_a.value == 1
    assert dut.q_b.value == 0b011
    dut.rst_n.value = 0
    await Timer(1, unit="ns")
    assert dut.q_a.value == 0
    assert dut.q_b.value == 0b100
    dut.rst_n.value = 1

    dut._log.info("Test sync2 behavior")
    await ClockCycles(dut.clk, 1)
    await FallingEdge(dut.clk)
    assert dut.q_a.value == 0
    assert dut.q_b.value == 0b100
    await ClockCycles(dut.clk, 1)
    await FallingEdge(dut.clk)
    assert dut.q_a.value == 1
    assert dut.q_b.value == 0b011
    
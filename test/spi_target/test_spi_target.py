import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, FallingEdge, Timer

async def driver(dut, data):
    # Set the SPI clock period to 40 us (25 KHz)
    dut.spi_csn.value = 0
    sck = Clock(dut.spi_sck, 40, unit="us")
    sck_task = cocotb.start_soon(sck.start(start_high=False))
    for byte in data:
        for i in range(7, -1, -1):
            dut.spi_mosi.value = (byte >> i) & 1
            await FallingEdge(dut.spi_sck)
    sck_task.cancel()
    dut.spi_csn.value = 1

async def monitor(dut, expected):
    for byte in expected:
        await RisingEdge(dut.rx_valid)
        await FallingEdge(dut.clk)
        assert dut.rx_byte.value == byte
        assert dut.rx_valid.value == 0b1
        await FallingEdge(dut.clk)
        assert dut.rx_valid.value == 0b0

@cocotb.test()
async def test_spi_target(dut):
    dut._log.info("Start")

    # Set the host clock period to 10 us (100 KHz)
    clk = Clock(dut.clk, 10, unit="us")
    cocotb.start_soon(clk.start())

    # Reset
    dut._log.info("Reset")
    dut.rst_n.value = 0
    dut.spi_sck.value = 0
    dut.spi_csn.value = 1
    await Timer(1, unit="ns")
    assert dut.rx_byte.value == 0x00
    dut.rst_n.value = 1

    dut._log.info("Test SPI target RX behavior")
    # Test MOSI = 0x49 (0100-1001), 0x36 (0011-0110)
    monitor_task = cocotb.start_soon(monitor(dut, [0x49, 0x36]))
    await driver(dut, [0x49, 0x36])
    await monitor_task

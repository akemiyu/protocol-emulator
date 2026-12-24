import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, FallingEdge, Timer, with_timeout

SCK_PERIOD_US = 40

async def driver(dut, data, sck_period_us, select):
    if select:
        dut.spi_csn.value = 0
    # set the SPI clock period to 40 us (25 KHz)
    sck = Clock(dut.spi_sck, sck_period_us, unit="us")
    sck_task = cocotb.start_soon(sck.start(start_high=False))
    for byte in data:
        for i in range(7, -1, -1):
            dut.spi_mosi.value = (byte >> i) & 1
            await FallingEdge(dut.spi_sck)
    sck_task.cancel()
    if select:
        dut.spi_csn.value = 1

async def monitor(dut, expected, sck_period_us):
    for byte in expected:
        await with_timeout(RisingEdge(dut.rx_valid), sck_period_us*16, "us")
        await FallingEdge(dut.clk)
        assert dut.rx_byte.value == byte
        assert dut.rx_valid.value == 0b1
        await FallingEdge(dut.clk)
        assert dut.rx_valid.value == 0b0

async def watcher(dut, count: list[int]):
    while True:
        await RisingEdge(dut.rx_valid)
        count[0] += 1

@cocotb.test()
async def test_spi_target(dut):
    dut._log.info("Start")

    # set the host clock period to 10 us (100 KHz)
    clk = Clock(dut.clk, 10, unit="us")
    cocotb.start_soon(clk.start())

    # reset
    dut._log.info("Reset")
    dut.rst_n.value = 0
    dut.spi_sck.value = 0
    dut.spi_csn.value = 1
    await Timer(1, unit="ns")
    assert dut.rx_byte.value == 0x00
    assert dut.rx_valid.value == 0
    
    # rx valid pulse count
    count = [0]
    cocotb.start_soon(watcher(dut, count))
    dut.rst_n.value = 1

    dut._log.info("Test SPI target RX behavior")
    # test MOSI = 0xB9 (1011-1001), 0x46 (0100-0110)
    await driver(dut, [0xB9], SCK_PERIOD_US, False)
    monitor_task = cocotb.start_soon(monitor(dut, [0x46], SCK_PERIOD_US))
    await driver(dut, [0x46], SCK_PERIOD_US, True)
    await monitor_task
    await ClockCycles(dut.clk, 6)
    assert count[0] == 1

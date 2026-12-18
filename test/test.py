# SPDX-FileCopyrightText: © 2024 Tiny Tapeout
# SPDX-License-Identifier: Apache-2.0
"""Week 1 tests: host port (SPI) + register bus + SYS registers."""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

from spi_host import SpiHost

CHIP_ID = 0x5045_4D55  # "PEMU"

# SYS register addresses (spec §5.1, src/sys_regs.v)
SYS_ID       = 0x4000
SYS_VERSION  = 0x4004
SYS_CTRL     = 0x4008
SYS_STATUS   = 0x400C
SYS_SCRATCH0 = 0x4010
SYS_SCRATCH1 = 0x4014

CLK_NS = 16  # ~62.5 MHz, close to the 60 MHz target


async def setup(dut, half=5):
    """Start the clock, reset the chip, return an SPI host in host mode."""
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    host = SpiHost(dut, half=half)
    dut.ena.value = 1
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 10)
    return host


@cocotb.test()
async def test_id(dut):
    """9F returns the chip ID without touching the bus."""
    host = await setup(dut)
    assert await host.read_id() == CHIP_ID


@cocotb.test()
async def test_sys_read_only(dut):
    """ID and VERSION read correctly; writes to them are ignored."""
    host = await setup(dut)
    assert await host.read(SYS_ID) == CHIP_ID
    assert await host.read(SYS_VERSION) == 0x0000_0001
    await host.write(SYS_ID, 0x1234_5678)
    assert await host.read(SYS_ID) == CHIP_ID


@cocotb.test()
async def test_scratch_write_read(dut):
    """A written register reads back the same value."""
    host = await setup(dut)
    assert await host.read(SYS_SCRATCH0) == 0  # reset value
    for value in (0x1234_5678, 0xFFFF_FFFF, 0x8000_0001, 0):
        await host.write(SYS_SCRATCH0, value)
        assert await host.read(SYS_SCRATCH0) == value


@cocotb.test()
async def test_auto_increment(dut):
    """Multi-word write and read step the address by 4."""
    host = await setup(dut)
    await host.write(SYS_SCRATCH0, [0xAAAA_0001, 0xBBBB_0002])
    assert await host.read(SYS_SCRATCH0) == 0xAAAA_0001
    assert await host.read(SYS_SCRATCH1) == 0xBBBB_0002
    # One READ streaming 4 words: ID, VERSION, CTRL, STATUS
    assert await host.read(SYS_ID, 4) == [CHIP_ID, 0x0000_0001, 0, 1]


@cocotb.test()
async def test_ctrl_bits(dut):
    """CTRL keeps only its 2 defined bits; STATUS shows MODE."""
    host = await setup(dut)
    await host.write(SYS_CTRL, 0xFFFF_FFFF)
    assert await host.read(SYS_CTRL) == 0x3
    await host.write(SYS_CTRL, 0x1)
    assert await host.read(SYS_CTRL) == 0x1
    assert await host.read(SYS_STATUS) == 0x1  # MODE = 1 (host mode)


@cocotb.test()
async def test_unmapped(dut):
    """Unmapped addresses read 0xDEADBEEF; unused SYS offsets read 0."""
    host = await setup(dut)
    assert await host.read(0x1234) == 0xDEAD_BEEF
    assert await host.read(0x4100) == 0xDEAD_BEEF
    assert await host.read(0x40FC) == 0


@cocotb.test()
async def test_run_mode_ignores_host(dut):
    """With MODE = 0 the host port is off: no response, no writes."""
    host = await setup(dut)
    await host.write(SYS_SCRATCH0, 0x5555_AAAA)
    host.set_mode(False)
    await ClockCycles(dut.clk, 10)
    assert await host.read_id() == 0
    await host.write(SYS_SCRATCH0, 0x1111_1111)  # must be ignored
    host.set_mode(True)
    await ClockCycles(dut.clk, 10)
    assert await host.read(SYS_SCRATCH0) == 0x5555_AAAA  # state kept, write ignored


@cocotb.test()
async def test_bad_command_then_recover(dut):
    """An unknown command is ignored, and the next transaction works."""
    host = await setup(dut)
    await host.transfer([0x55, 0x40, 0x10, 0x12, 0x34, 0x56, 0x78])
    assert await host.read(SYS_SCRATCH0) == 0
    assert await host.read_id() == CHIP_ID


SRAM_BASE = 0x0000
SRAM_SIZE = 0x1000  # 4 KB: 1024 x 32 IHP macro


@cocotb.test()
async def test_sram_write_read(dut):
    """Single words at the first, middle and last SRAM addresses."""
    host = await setup(dut)
    cases = {SRAM_BASE: 0x1234_5678, 0x0800: 0xA5A5_5A5A, SRAM_SIZE - 4: 0xFFFF_FFFF}
    for addr, value in cases.items():
        await host.write(addr, value)
    for addr, value in cases.items():
        assert await host.read(addr) == value, f"SRAM @ {addr:#06x}"


@cocotb.test()
async def test_sram_burst(dut):
    """A multi-word write and read stream through consecutive SRAM words."""
    host = await setup(dut)
    data = [(0x0101_0101 * i) ^ 0xDEAD_0000 for i in range(16)]
    await host.write(0x0100, data)
    assert await host.read(0x0100, len(data)) == data


@cocotb.test()
async def test_sram_no_aliasing(dut):
    """Writing one word does not change its neighbours."""
    host = await setup(dut)
    await host.write(0x0200, [0x1111_1111, 0x2222_2222, 0x3333_3333])
    await host.write(0x0204, 0xCAFE_BABE)
    assert await host.read(0x0200, 3) == [0x1111_1111, 0xCAFE_BABE, 0x3333_3333]


@cocotb.test()
async def test_sram_bounds(dut):
    """Past the 4 KB macro (0x1000-0x3FFF) reads 0xDEADBEEF and writes are ignored."""
    host = await setup(dut)
    await host.write(0x0000, 0x0BAD_F00D)
    await host.write(SRAM_SIZE, 0x1234_5678)  # must not wrap around to 0x0000
    assert await host.read(SRAM_SIZE) == 0xDEAD_BEEF
    assert await host.read(0x3FFC) == 0xDEAD_BEEF
    assert await host.read(0x0000) == 0x0BAD_F00D


async def _speed_check(dut, half):
    host = await setup(dut, half=half)
    assert await host.read_id() == CHIP_ID
    await host.write(SYS_SCRATCH0, [0xCAFE_F00D, 0x0BAD_BEEF])
    assert await host.read(SYS_SCRATCH0, 2) == [0xCAFE_F00D, 0x0BAD_BEEF]


@cocotb.test()
async def test_speed_clk_div10(dut):
    """SCK = clk/10 (~6 MHz at 60 MHz)."""
    await _speed_check(dut, half=5)


@cocotb.test()
async def test_speed_clk_div8(dut):
    """SCK = clk/8 (~7.5 MHz), the limit currently in spec §7."""
    await _speed_check(dut, half=4)


@cocotb.test(expect_fail=True)
async def test_speed_clk_div6(dut):
    """SCK = clk/6 is too fast: MISO arrives one SCK edge late (documents the limit)."""
    await _speed_check(dut, half=3)

# SPDX-License-Identifier: Apache-2.0
"""Shared testbench helpers: clock/reset setup and bit-engine loading."""

import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

from spi_host import SpiHost

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
from asm import assemble  # noqa: E402

CLK_NS = 16  # ~62.5 MHz, close to the 60 MHz target

# Bit engine addresses (docs/isa.md section 4)
ENG_BASE = 0x5000
ENG_STRIDE = 0x40
IMEM_BASE = 0x5800

ENG_CTRL, ENG_EXECCTRL, ENG_PINCTRL, ENG_ORIGIN = 0x00, 0x08, 0x10, 0x14
ENG_STATUS, ENG_X, ENG_Y = 0x2C, 0x30, 0x34

CTRL_EN, CTRL_RESTART = 1 << 0, 1 << 1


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


def eng_addr(engine, offset):
    return ENG_BASE + engine * ENG_STRIDE + offset


async def load_engine(host, source, engine=0, origin=0, set_base=0, set_count=1, jmp_pin=0):
    """Assemble `source`, load it at `origin`, configure the engine and start it.

    The engine only runs once the host leaves host mode (MODE = 0).
    Returns the assembled Program.
    """
    prog = assemble(source, origin=origin)
    await host.write(IMEM_BASE + 4 * origin, prog.words)
    execctrl = (jmp_pin << 16) | (prog.wrap_top << 8) | prog.wrap_bottom
    await host.write(eng_addr(engine, ENG_EXECCTRL), execctrl)
    await host.write(eng_addr(engine, ENG_PINCTRL), (set_count << 20) | (set_base << 16))
    await host.write(eng_addr(engine, ENG_ORIGIN), origin)
    await host.write(eng_addr(engine, ENG_CTRL), CTRL_EN | CTRL_RESTART)
    return prog


async def record(dut, cycles, signal="uo_out", mask=0xFF):
    """Sample a signal once per clock for `cycles` clocks; return the list of values."""
    values = []
    for _ in range(cycles):
        await ClockCycles(dut.clk, 1)
        values.append(int(getattr(dut, signal).value) & mask)
    return values


def run_lengths(values):
    """[1,1,0,0,0,1] -> [(1, 2), (0, 3), (1, 1)]: (value, number of samples)."""
    runs = []
    for v in values:
        if runs and runs[-1][0] == v:
            runs[-1] = (v, runs[-1][1] + 1)
        else:
            runs.append((v, 1))
    return runs

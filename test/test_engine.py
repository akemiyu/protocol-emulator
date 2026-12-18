# SPDX-License-Identifier: Apache-2.0
"""Bit engine, step 1: PC, SET, delay, JMP, wrap, halt (docs/isa.md)."""

import cocotb
from cocotb.triggers import ClockCycles

from tb_util import (
    CTRL_EN, ENG_CTRL, ENG_EXECCTRL, ENG_ORIGIN, ENG_PINCTRL, ENG_STATUS, ENG_X, ENG_Y,
    IMEM_BASE, eng_addr, load_engine, record, run_lengths, setup,
)

BIT0 = 0x01
BIT1 = 0x02


async def start(host, dut):
    """Leave host mode so the engine runs; wait for MODE to pass its synchronizer."""
    host.set_mode(False)
    await ClockCycles(dut.clk, 4)


async def halt(host, dut):
    host.set_mode(True)
    await ClockCycles(dut.clk, 4)


def steady_runs(values):
    """Run lengths without the first and last run (they may be cut off by the window)."""
    return run_lengths(values)[1:-1]


@cocotb.test()
async def test_eng_toggle(dut):
    """Two SETs in a wrap loop: the pin changes every clock (1 cycle per instruction)."""
    host = await setup(dut)
    await load_engine(host, """
        .wrap_target
            set pins, 1
            set pins, 0
        .wrap
    """)
    await start(host, dut)
    runs = steady_runs(await record(dut, 40, mask=BIT0))
    assert runs and all(length == 1 for _, length in runs), runs


@cocotb.test()
async def test_eng_delay(dut):
    """[n] adds n cycles: high for 1+3 = 4 clocks, low for 1+5 = 6 clocks."""
    host = await setup(dut)
    await load_engine(host, """
        .wrap_target
            set pins, 1  [3]
            set pins, 0  [5]
        .wrap
    """)
    await start(host, dut)
    runs = steady_runs(await record(dut, 80, mask=BIT0))
    assert len(runs) >= 6, runs
    for value, length in runs:
        assert length == (4 if value else 6), runs


@cocotb.test()
async def test_eng_x_loop(dut):
    """jmp x-- loops X+1 times and leaves X = 0xFFFFFFFF (it decrements past 0)."""
    host = await setup(dut)
    await load_engine(host, """
            set pins, 1
            set pins, 0          ; low from here ...
            set x, 4
        loop:
            jmp x--, loop        ; 5 times: x = 4, 3, 2, 1, 0
            set pins, 1          ; ... to here: 1 + 1 + 5 = 7 clocks
        end:
            jmp end
    """)
    await start(host, dut)
    runs = run_lengths(await record(dut, 40, mask=BIT0))
    lows = [length for value, length in runs if value == 0]
    assert 7 in lows, runs
    assert runs[-1][0] == 1, "pin should end high"
    await halt(host, dut)
    assert await host.read(eng_addr(0, ENG_X)) == 0xFFFF_FFFF


@cocotb.test()
async def test_eng_jmp_pin(dut):
    """jmp pin follows engine input I3 (= ui_in[3] for now)."""
    host = await setup(dut)
    await load_engine(host, """
        .wrap_target
        top:
            jmp pin, high
            set pins, 0
            jmp top
        high:
            set pins, 1
        .wrap
    """, jmp_pin=3)
    await start(host, dut)
    for level in (1, 0, 1, 0):
        host.set_pin(3, level)
        await ClockCycles(dut.clk, 10)  # 2-3 clocks synchronizer + up to 3 instructions
        assert int(dut.uo_out.value) & BIT0 == level


@cocotb.test()
async def test_eng_halt_resume(dut):
    """MODE = 1 freezes the engine (outputs, PC, delay); MODE = 0 continues."""
    host = await setup(dut)
    await load_engine(host, """
        .wrap_target
            set pins, 1  [7]
            set pins, 0  [7]
        .wrap
    """, set_base=1)  # drive O1 = uo_out[1]; uo_out[0] is MISO in host mode
    await start(host, dut)
    await ClockCycles(dut.clk, 37)
    await halt(host, dut)
    frozen = await record(dut, 30, mask=BIT1)
    assert len(set(frozen)) == 1, "output must hold while halted"
    s1 = await host.read(eng_addr(0, ENG_STATUS))
    s2 = await host.read(eng_addr(0, ENG_STATUS))
    assert s1 == s2, "PC / delay must not move while halted"
    assert (s1 & 0x3F) in (0, 1)
    await start(host, dut)
    runs = steady_runs(await record(dut, 80, mask=BIT1))
    assert runs and all(length == 8 for _, length in runs), runs


@cocotb.test()
async def test_eng_origin_restart(dut):
    """A program loaded at ORIGIN 20 runs there; STATUS shows PC in 20..21."""
    host = await setup(dut)
    prog = await load_engine(host, """
        .wrap_target
            set pins, 1  [1]
            set pins, 0  [1]
        .wrap
    """, origin=20)
    assert (prog.wrap_bottom, prog.wrap_top) == (20, 21)
    await start(host, dut)
    runs = steady_runs(await record(dut, 40, mask=BIT0))
    assert runs and all(length == 2 for _, length in runs), runs
    await halt(host, dut)
    pc = await host.read(eng_addr(0, ENG_STATUS)) & 0x3F
    assert pc in (20, 21)


@cocotb.test()
async def test_eng_set_multi(dut):
    """SET_BASE = 2, SET_COUNT = 3: 'set pins, 5' drives O4..O2 = 101."""
    host = await setup(dut)
    await load_engine(host, """
            set pins, 5
        end:
            jmp end
    """, set_base=2, set_count=3)
    await start(host, dut)
    await ClockCycles(dut.clk, 5)
    assert int(dut.uo_out.value) == 0b0001_0100


@cocotb.test()
async def test_eng_registers(dut):
    """Config registers read back; X/Y are writable only while the engine is disabled."""
    host = await setup(dut)
    await host.write(eng_addr(0, ENG_EXECCTRL), 0x000A_2B05)  # jmp_pin 10, top 0x2B, bottom 5
    assert await host.read(eng_addr(0, ENG_EXECCTRL)) == 0x000A_2B05
    await host.write(eng_addr(0, ENG_PINCTRL), 0x0077_0000)   # set_count 7 -> clamped to 5
    assert await host.read(eng_addr(0, ENG_PINCTRL)) == 0x0057_0000
    await host.write(eng_addr(0, ENG_ORIGIN), 0xFFFF_FFFF)
    assert await host.read(eng_addr(0, ENG_ORIGIN)) == 0x3F

    await host.write(eng_addr(0, ENG_X), 0x1234_5678)
    await host.write(eng_addr(0, ENG_Y), 0x9ABC_DEF0)
    assert await host.read(eng_addr(0, ENG_X)) == 0x1234_5678
    assert await host.read(eng_addr(0, ENG_Y)) == 0x9ABC_DEF0
    await host.write(eng_addr(0, ENG_CTRL), CTRL_EN)          # enabled (but halted: MODE = 1)
    await host.write(eng_addr(0, ENG_X), 0)                   # ignored
    assert await host.read(eng_addr(0, ENG_X)) == 0x1234_5678
    assert await host.read(eng_addr(0, ENG_CTRL)) == 1

    await host.write(IMEM_BASE + 4 * 63, [0xFFFF_ABCD])
    assert await host.read(IMEM_BASE + 4 * 63) == 0x0000_ABCD  # 16 bits per instruction

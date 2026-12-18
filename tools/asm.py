# SPDX-License-Identifier: Apache-2.0
"""Bit-engine assembler (docs/isa.md section 3 encoding, section 6 syntax).

    from asm import assemble
    prog = assemble('''
        set pins, 1  [3]
        set pins, 0  [3]
    ''')
    prog.words      # list of 16-bit instructions
    prog.wrap_bottom, prog.wrap_top, prog.labels

Syntax: `label:`, `; comment`, `[n]` delay, `side v` side-set,
`.wrap_target` / `.wrap`, `.side_set <count> [opt]`.
Programs are position independent: pass `origin` to relocate jump targets
and wrap addresses to where the program is loaded.

Command line: python tools/asm.py prog.pio  -> prints hex words.
"""

import re
import sys
from dataclasses import dataclass, field

OP = {"jmp": 0, "wait": 1, "in": 2, "out": 3, "pushpull": 4, "mov": 5, "irq": 6, "set": 7}

JMP_COND = {"": 0, "!x": 1, "x--": 2, "!y": 3, "y--": 4, "x!=y": 5, "pin": 6, "!osre": 7}
WAIT_SRC = {"in": 0, "irq": 1, "tick": 2}
IN_SRC = {"pins": 0, "x": 1, "y": 2, "null": 3, "stream": 4, "isr": 5, "osr": 6}
OUT_DST = {"pins": 0, "x": 1, "y": 2, "null": 3, "stream": 4, "oe": 5, "pc": 6, "isr": 7}
MOV_SRC = {"pins": 0, "x": 1, "y": 2, "null": 3, "isr": 5, "osr": 6}
MOV_DST = {"pins": 0, "x": 1, "y": 2, "oe": 3, "pc": 5, "isr": 6, "osr": 7}
SET_DST = {"pins": 0, "x": 1, "y": 2, "oe": 3}

MEM_DEPTH = 64


class AsmError(Exception):
    pass


@dataclass
class Program:
    words: list
    wrap_bottom: int
    wrap_top: int
    labels: dict = field(default_factory=dict)
    side_count: int = 0
    side_opt: bool = False


def _num(tok, line):
    try:
        return int(tok, 0)
    except ValueError:
        raise AsmError(f"line {line}: expected a number, got {tok!r}")


def _lookup(table, tok, what, line):
    if tok not in table:
        raise AsmError(f"line {line}: unknown {what} {tok!r} (expected one of {sorted(table)})")
    return table[tok]


def assemble(text, origin=0):
    # ---- pass 1: strip comments, collect labels, directives and instruction lines
    lines = []          # (line_no, text)
    labels = {}
    wrap_target = wrap = None
    side_count, side_opt = 0, False
    for n, raw in enumerate(text.splitlines(), 1):
        s = raw.split(";", 1)[0].strip()
        if not s:
            continue
        while True:  # labels, possibly followed by an instruction on the same line
            m = re.match(r"^([A-Za-z_]\w*)\s*:\s*(.*)$", s)
            if not m:
                break
            labels[m.group(1)] = len(lines)
            s = m.group(2).strip()
        if not s:
            continue
        if s.startswith("."):
            parts = s.split()
            if parts[0] == ".wrap_target":
                wrap_target = len(lines)
            elif parts[0] == ".wrap":
                wrap = len(lines) - 1
            elif parts[0] == ".side_set":
                side_count = _num(parts[1], n)
                side_opt = len(parts) > 2 and parts[2] == "opt"
                if side_count > 2:
                    raise AsmError(f"line {n}: side-set count is 0-2")
            else:
                raise AsmError(f"line {n}: unknown directive {parts[0]}")
            continue
        lines.append((n, s))

    if len(lines) + origin > MEM_DEPTH:
        raise AsmError(f"program ({len(lines)} instructions at {origin}) exceeds {MEM_DEPTH}")

    # bits [12:9]: side-set enable (opt), side-set value(s), then delay
    side_bits = side_count + (1 if side_opt else 0)
    delay_bits = 4 - side_bits
    max_delay = (1 << delay_bits) - 1

    # ---- pass 2: encode
    words = []
    for n, s in lines:
        # trailing [delay] and `side v`
        delay = 0
        m = re.search(r"\[\s*(\w+)\s*\]\s*$", s)
        if m:
            delay = _num(m.group(1), n)
            s = s[: m.start()].strip()
        side = None
        m = re.search(r"\bside\s+(\w+)\s*$", s)
        if m:
            side = _num(m.group(1), n)
            s = s[: m.start()].strip()
        if delay > max_delay:
            raise AsmError(f"line {n}: delay {delay} > {max_delay} with this side-set config")
        if side is not None and side_count == 0:
            raise AsmError(f"line {n}: 'side' used without .side_set")
        if side is None and side_count and not side_opt:
            raise AsmError(f"line {n}: every instruction needs 'side' (side-set is not opt)")

        field_ds = delay
        if side is not None:
            if side >= (1 << side_count):
                raise AsmError(f"line {n}: side value {side} does not fit {side_count} bit(s)")
            field_ds |= side << delay_bits
            if side_opt:
                field_ds |= 1 << 3

        mnem, _, rest = s.partition(" ")
        mnem = mnem.lower()
        args = [a.strip() for a in rest.split(",")] if rest.strip() else []

        if mnem == "nop":
            op, a = OP["mov"], (MOV_DST["y"] << 6) | MOV_SRC["y"]
        elif mnem == "jmp":
            cond = "" if len(args) == 1 else args[0]
            tgt = args[-1]
            addr = labels[tgt] if tgt in labels else _num(tgt, n)
            op, a = OP["jmp"], (_lookup(JMP_COND, cond, "jmp condition", n) << 6) | ((addr + origin) & 0x3F)
        elif mnem == "wait":
            toks = rest.split()
            if len(toks) != 3:
                raise AsmError(f"line {n}: wait <pol> <in|irq|tick> <idx>")
            pol, src, idx = _num(toks[0], n), _lookup(WAIT_SRC, toks[1], "wait source", n), _num(toks[2], n)
            op, a = OP["wait"], (pol << 8) | (src << 6) | (idx & 0x3F)
        elif mnem in ("in", "out"):
            table = IN_SRC if mnem == "in" else OUT_DST
            cnt = _num(args[1], n)
            if not 1 <= cnt <= 32:
                raise AsmError(f"line {n}: bit count 1-32")
            op, a = OP[mnem], (_lookup(table, args[0], mnem + " operand", n) << 6) | (cnt & 0x1F)
        elif mnem in ("push", "pull"):
            toks = rest.split()
            cond_kw = "iffull" if mnem == "push" else "ifempty"
            block = 0 if "noblock" in toks else 1
            op, a = OP["pushpull"], ((mnem == "pull") << 8) | ((cond_kw in toks) << 7) | (block << 6)
        elif mnem == "mov":
            dst, src = args
            mop = 0
            if src.startswith(("~", "!")):
                mop, src = 1, src[1:].strip()
            elif src.startswith("::"):
                mop, src = 2, src[2:].strip()
            op, a = OP["mov"], (_lookup(MOV_DST, dst, "mov destination", n) << 6) | (mop << 4) | _lookup(MOV_SRC, src, "mov source", n)
        elif mnem == "irq":
            toks = rest.split()
            kind = toks[0] if len(toks) == 2 else "set"
            idx = _num(toks[-1], n)
            if kind not in ("set", "wait", "clear"):
                raise AsmError(f"line {n}: irq [set|wait|clear] <idx>")
            op, a = OP["irq"], ((kind == "clear") << 7) | ((kind == "wait") << 6) | (idx & 7)
        elif mnem == "set":
            val = _num(args[1], n)
            if not 0 <= val <= 31:
                raise AsmError(f"line {n}: set value 0-31")
            op, a = OP["set"], (_lookup(SET_DST, args[0], "set destination", n) << 6) | val
        else:
            raise AsmError(f"line {n}: unknown instruction {mnem!r}")

        words.append((op << 13) | (field_ds << 9) | a)

    bottom = (wrap_target if wrap_target is not None else 0) + origin
    top = (wrap if wrap is not None else len(words) - 1) + origin
    return Program(words, bottom, top, {k: v + origin for k, v in labels.items()}, side_count, side_opt)


if __name__ == "__main__":
    prog = assemble(open(sys.argv[1]).read())
    for i, w in enumerate(prog.words):
        print(f"{i:2d}: {w:04x}")
    print(f"wrap {prog.wrap_bottom}..{prog.wrap_top}")

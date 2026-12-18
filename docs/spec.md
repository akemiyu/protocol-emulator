# Architecture Specification

Status: draft v0.1. Requirements come from `protocol_survey.md` (§6 = focus set).
Bit-engine instruction set: `isa.md` (next document).

Focus set: **core** UART, SPI target, I2C target · **stretch** USB low speed, 10BASE-T ·
**ready** CAN 2.0 (no new hardware).

---

## 1. Overview

```
                ┌──────────────────────────── register bus (32-bit) ───────────────────────────┐
 host port ─────┤ master 0 (priority)                                         master 1: CPU    │
 (SPI, MODE=1)  │                                                                              │
                │  SYS   PINS/XBAR   NCO   CLKREC   CRC   [CODEC STUFF PAT TIMER]   ENGINES     │
                │  SRAM (CPU code + data + buffers + trace)          [LUT SLOT: reserved]       │
                └──────────────────────────────────────────────────────────────────────────────┘

 pins ⇄ L0 pin layer ⇄ L1 timing/coding ⇄ L2 bit layer ⇄ FIFOs ⇄ L3 CPU + SRAM
          sync, filter,    NCO, clock        bit engines,
          OE, crossbar     recovery, codec   CRC, stuffer, pattern
```

| Layer | Blocks | Acts | Programmed by |
|---|---|---|---|
| L0 | synchronizer, glitch filter, output control, signal crossbar, SE0 detect* | every clock | registers |
| L1 | NCO tick generator, clock recovery, line codec*, timer* | every clock | registers |
| L2 | bit engines, CRC/LFSR, bit stuffer*, pattern matcher*, LUT slot† | per bit | engine programs + registers |
| L3 | RV32E CPU, SRAM | per byte | C |

\* stretch · † deferred, interface reserved

---

## 2. Global rules

1. **One clock** (`clk`, target 60 MHz). No generated or gated clocks; slow logic uses clock enables.
2. **Every flip-flop is reset** by `rst_n` (ASIC flops power up random). Async assert, sync deassert.
3. **No latches** in v0.1.
4. **All configuration is a register on the bus**, readable back. No write-only state.
5. **Every new block has a bypass or disable bit.** A broken block must not take others down.
6. **Two interfaces only** between blocks: the **stream** interface (§4) for data, the **register
   bus** (§5) for configuration. Pin-level signals go through the **signal crossbar** (§6.2).
7. Block sizes are **parameters** (number of engines, instruction memory depth, CRC count) so the
   design can be shrunk or grown after a hardening run.

---

## 3. Pins and modes

| Pin | MODE = 1 (host) | MODE = 0 (run) |
|---|---|---|
| `ui_in[7]` | MODE | MODE |
| `ui_in[0]` | host SCK | crossbar input 0 |
| `ui_in[1]` | host MOSI | crossbar input 1 |
| `ui_in[2]` | host CS_n | crossbar input 2 |
| `uo_out[0]` | host MISO | crossbar output 0 |
| `ui_in[6:3]` | crossbar inputs 6–3 (frozen) | crossbar inputs 6–3 |
| `uo_out[7:1]` | frozen | crossbar outputs 7–1 |
| `uio[7:0]` | frozen | crossbar bidirectional 0–7 |

**Run mode** gives protocols **23 pins**: 7 inputs, 8 outputs, 8 bidirectional.

**MODE = 1 halts, it does not reset.** CPU, engines, NCOs and timers stop (clock enable low);
all state is kept, so the host can inspect registers, FIFOs and the trace buffer, then set
MODE = 0 to resume. `SYS.CTRL.HALT_PINS` chooses whether outputs hold their value or release
(release avoids holding an I2C bus low while halted).

---

## 4. Stream interface (all data between blocks)

```
 source ──valid──►  sink
        ──data[W]─►
        ──last───►      (end of frame / packet)
        ◄──ready──
```
- A transfer happens on a clock edge where `valid && ready`.
- `valid` must not depend on `ready` (no combinational loop).
- `data` and `last` are stable while `valid && !ready`.
- Bit streams have `W = 1`; byte/word streams to the CPU have `W = 8` or `32`.
- Optional sideband `flag` bit for in-band events (e.g. stuff error, code violation).

**Stream routing:** every stream sink has a `SRC` register selecting its source from a small
list (pin-side recovered bits, another helper's output, an engine's output). Helpers can be
chained in any order or bypassed, without a fixed pipeline.

---

## 5. Register bus

| Signal | Width | Notes |
|---|---|---|
| `valid` | 1 | request |
| `we` | 1 | write enable |
| `addr` | 16 | byte address |
| `wdata` | 32 | |
| `wstrb` | 4 | byte enables (CPU `sb`/`sh`) |
| `ready` | 1 | completes the request; `rdata` valid in the same cycle |
| `rdata` | 32 | |

- One outstanding request per master. Fixed priority: **host port > CPU**.
- Unmapped addresses read `0xDEAD_BEEF` and ignore writes.
- Register access is single-cycle; SRAM may take 2+ cycles (`ready` delayed).
- **Byte lanes:** `wdata`/`rdata` are whole 32-bit words. The byte at address `word + k` travels in
  bits `[8k+7:8k]` with strobe `wstrb[k]` (little-endian, as RISC-V). Byte and halfword stores put
  their data in the matching lane(s) and set only those strobes.
- **Word decoding:** every register is 32 bits wide and occupies 4 byte addresses. Blocks select a
  register with `addr[7:2]` (register number = byte offset / 4) and ignore `addr[1:0]`; which
  bytes are written comes only from `wstrb`. Blocks that store fewer than 32 bits check only the
  strobes of the lanes their bits live in.

### 5.1 Memory map (byte addresses)

| Range | Block | Contents |
|---|---|---|
| `0x0000–0x0FFF` | SRAM | 4 KB (IHP `RM_IHPSG13_1P_1024x32_c2_bm_bist`): CPU code, data, packet buffers, trace buffer |
| `0x1000–0x3FFF` | reserved | for a larger SRAM; reads `0xDEAD_BEEF` |
| `0x4000` | SYS | ID, version, control, status, IRQ, performance counters |
| `0x4100` | PINS | per-pin mode (push-pull / open-drain / input), glitch filter, crossbar selects |
| `0x4200` | NCO ×N | increment, enable, phase |
| `0x4300` | CLKREC ×N | mode, bit period, sample point, segment lengths, resync width |
| `0x4400` | CRC ×N | width, polynomial, init, reflect in/out, xorout, value, match flag |
| `0x4500` | CODEC* | mode (NRZ / NRZI / Manchester), direction, invert |
| `0x4600` | STUFF* | run length, count-ones / either-value, inserted bit, enable, error |
| `0x4700` | PAT* | value, mask, length |
| `0x4800` | TIMER* | mode, compare, prescaler |
| `0x4900` | TRACE | signal selects, trigger, sample enable, write pointer |
| `0x5000` | ENGINES | per engine (stride `0x40`): control, PC, X, Y, FIFOs, event vectors, pin base |
| `0x5800` | ENGINE IMEM | shared instruction memory (16-bit instructions in 32-bit words) |
| `0x6000` | LUT SLOT† | reserved |

Register-level detail for each block lives in that block's section of this document as it is
designed.

---

## 6. Layer details

### 6.1 L0: pin layer
- Each input: 2-flop synchronizer → optional 3-sample majority glitch filter.
- Each output / bidirectional pin: value and output-enable from the crossbar; mode register:
  **push-pull**, **open-drain** (drive 0 = enable low, drive 1 = release), **input**.
- Loopback: any output signal can be selected as an input source inside the crossbar (no pin).
- SE0 / differential detect*: a pin-pair mode producing `se0` and `diff` signals.

### 6.2 Signal crossbar
- **Sources** (1-bit level signals): synchronized pins, engine pin outputs, helper outputs,
  NCO ticks, constant 0/1, LUT-slot outputs† (reserved).
- **Destinations**: pin value + output-enable, engine pin inputs, helper inputs, trace inputs,
  LUT-slot inputs† (reserved).
- One mux + select register per destination. The source list size is the main area knob.

### 6.3 L1: timing and coding
| Block | Function | Key registers |
|---|---|---|
| **NCO** | Phase accumulator; emits a 1-clock tick when it wraps. Any rate from `clk` | 24-bit increment |
| **Clock recovery** | Start-edge mode (align on first edge, then free-run) and continuous mode (re-align on each edge, limited by resync width). Outputs a bit stream | bit period, sample point, sync/phase segments, resync width |
| **Line codec*** | Encode/decode NRZI and Manchester between bit stream and pin | mode, invert |
| **Timer*** | Timeout, periodic and one-shot modes, ≥ 22-bit range | compare, prescaler, mode |

### 6.4 L2: bit layer
| Block | Function | Key registers |
|---|---|---|
| **Bit engines** | Cycle-exact state machines (ISA in `isa.md`): shift, count, wait, jump, read-after-drive, **event vectors** | per engine: clock divider, pin base, wrap, vectors |
| **CRC / LFSR** | Bit-serial CRC, width 1–32 | width, poly, init, refin/refout, xorout |
| **Bit stuffer*** | Insert (TX) / remove (RX) after N equal bits | N, count mode, inserted bit, enable |
| **Pattern matcher*** | Flag when last 32 bits match value under mask | value, mask |

**Event vectors.** Each engine has 2 vector slots. A slot fires on a qualified condition, either
(a) an edge on crossbar signal A while signal B is at a level, or (b) a helper flag, and
loads the engine PC with the slot's vector address, clearing its shift counters. Used for I2C
START/STOP, SPI CS rise, USB SE0, Ethernet carrier loss and CAN error frames.

### 6.5 L3: CPU and memory
- **RV32E**, multicycle, own design; GCC `-march=rv32e -mabi=ilp32e`.
- Fetches from SRAM over the bus. One interrupt line with a mask/pending register in SYS
  (sources: engine FIFO thresholds, IRQ flags, timer).
- Engine FIFOs appear as registers: write to TX FIFO, read from RX FIFO, status shows levels.
- Fallback: if the CPU is broken, the host port can drive engine FIFOs directly.

---

## 7. Host port

SPI mode 0, CS active low, MSB first. Host SCK ≤ `clk / 10` (6 MHz at 60 MHz) recommended.
Simulation (zero pad delay) passes at `clk / 8` and fails at `clk / 6`: MISO is ~4 clocks behind
the SCK falling edge (2 sync + 1 edge detect + 1 output flop), and real pads/board add more.

| Command | Bytes | Function |
|---|---|---|
| `0x02` WRITE | `02 AH AL` then N × 4 data bytes | write words, address auto-increments by 4 |
| `0x03` READ | `03 AH AL` + 1 dummy byte, then N × 4 bytes out | read words, auto-increment |
| `0x9F` ID | `9F` then 4 bytes out | returns `SYS.ID` (works even if the bus is stuck) |

Data words are big-endian on the wire. The dummy byte covers synchronizer + bus latency.

**Boot sequence**
1. `rst_n` low → everything idle, CPU held in reset, engines disabled.
2. Host sets MODE = 1, reads ID, writes SRAM (CPU code) and engine instruction memory.
3. Host writes block configuration, reads it back to verify.
4. Host sets `SYS.CTRL.CPU_RUN` and engine enables, then MODE = 0.

The demo-board loader (MicroPython on the RP2350) implements this sequence.

---

## 8. Debug and observability
- **Trace buffer**: samples up to 8 crossbar signals per tick (any NCO or every clock) into a
  circular SRAM region; trigger on a crossbar condition; read through the host port.
- **Performance counters** in SYS: CRC errors, stuff errors, FIFO overflow/underflow, frames.
- **Loopback** at crossbar level (§6.1).
- **SYS.ID** / version register.

---

## 9. Parameters (initial values, to be tuned by hardening)

| Parameter | Initial | Range |
|---|---|---|
| Core clock | 60 MHz | 40–60 MHz |
| Bit engines | 2 | 2–4 |
| Engine instruction memory | 64 × 16 bit (shared) | 64 |
| Engine FIFO depth | 4 | 2–8 |
| NCOs | 1 per engine | |
| Clock recovery units | 1 | 1–2 |
| CRC units | 2 (RX + TX) | 1–2 |
| Crossbar sources | ~48 | 32–64 |
| SRAM | 4 KB (1 × 1024×32 macro, ~14 % of 8x4) | 1–4 KB (256×32, 512×32, 1024×32) |
| Trace width | 8 signals | 4–16 |

---

## 10. Open items
1. ~~SRAM macro~~ **Decided:** one `RM_IHPSG13_1P_1024x32_c2_bm_bist` (4 KB, 416.6 × 336.5 µm),
   integrated as in TinyTapeout `ttihp-cmos5l-sram-example`. Bus access = 3 cycles (all macro inputs
   registered). Clock-to-output ≈ 7.5 ns at the slow corner. Power scheme not yet proven in silicon:
   the host-port fallback to the engine FIFOs (§6.5) stays.
2. Pad toggle rate (decides USB full speed, 10BASE-T edge quality).
3. Achievable clock after hardening.
4. Exact crossbar source list (finalize after `isa.md`).
5. CPU interrupt model: single line + polling is v0.1; revisit if USB turnaround needs faster response.

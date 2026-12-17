# Protocol Survey

Purpose: break real protocols into a small set of shared **primitives**, then decide which
layer implements each primitive — **hard helper**, **bit-engine instruction**, **LUT slot**, or
**CPU software**. Every architecture decision should trace back to this document.

Status: draft v0.1. Rates and numbers are from the public specs as remembered; verify each
against the spec before it drives a hardware parameter.

Assumed core clock for cycle counts: **60 MHz** (to be confirmed by hardening).

## 0. Current focus

| Tier | Protocols |
|---|---|
| **Core** | UART (#12), SPI target (#1), I2C target (#3) |
| **Stretch** | USB low speed (#22), 10BASE-T (#24) |
| **Ready to add** | CAN 2.0 (#20) — no new hardware needed, see §6.4 |
| Later | everything else in this document |

Requirements for the focus set are in **§6**. Helpers are still designed with the full survey's
parameter ranges (e.g. CRC width 1–32) so later protocols are configuration, not redesign.

---

## 1. Primitive vocabulary

| Code | Primitive | Meaning |
|---|---|---|
| `SH` | Shift | Serialize/deserialize bits (1 or N pins wide) |
| `CNT` | Count | Count bits/bytes/slots |
| `XCLK` | External clock | Sample/drive on edges of a clock supplied by the other side |
| `NCO` | Internal bit timing | Generate bit/tick timing from the core clock (fractional) |
| `REC` | Clock recovery | Align sampling to data edges (start-edge sync or continuous resync) |
| `NRZI` | NRZI coding | Transition / no-transition encodes the bit |
| `MAN` | Manchester | Mid-bit transition encodes the bit (IEEE or Thomas convention) |
| `BMC` | Biphase mark | Transition every bit, extra mid-bit transition for 1 |
| `PW` | Pulse width | Bit or value encoded in a pulse's width/period |
| `PD` | Pulse distance | Bit encoded in the gap between fixed pulses |
| `CAR` | Carrier | Modulate/demodulate a carrier (e.g. 38 kHz IR) |
| `STF` | Bit stuffing | Insert/remove a bit after a run of N equal bits |
| `CRC` | CRC / parity | Polynomial check (parity = 1-bit CRC) |
| `SUM` | Arithmetic check | Checksum by addition/XOR of words |
| `PAT` | Pattern detect | Recognize sync words, preambles, flags, addresses |
| `TMO` | Duration / timeout | Detect or generate a long level, break, idle gap, reset pulse |
| `COND` | Bus condition | Edge on one wire while another wire is at a level (I2C START/STOP) |
| `OD` | Open-drain / turnaround | Drive-low-or-release, or switch pin direction mid-transfer |
| `ARB` | Arbitration / readback | Compare own transmitted bit with the bus value in the same bit |
| `DIFF` | Differential pair | Two-wire signaling with special states (e.g. USB SE0) |
| `RESP` | Tight response | Reply must start within a few bit times of the request ending |

---

## 2. Protocol table

Roles are from the chip's point of view: **T** = target/device, **C** = controller/host.

### 2.1 Clocked (external clock) protocols

| # | Protocol | Role | Rate | Pins | Framing | Check | Primitives | Hard part |
|---|---|---|---|---|---|---|---|---|
| 1 | SPI (modes 0–3) | T | ≤ ~15 MHz SCK at 60 MHz core | 4 | CS low | — | `XCLK SH CNT` | SCK must be ≤ core/4 after synchronizers; MISO must be valid before the next edge |
| 2 | QSPI | T | ≤ ~15 MHz | 6 | CS low | — | `XCLK SH CNT` (4-wide) | Multi-pin shift, direction switch mid-transfer |
| 3 | I2C | T | 100k / 400k / 1M | 2 | START/STOP | ACK bit | `XCLK SH CNT OD COND RESP` | START/STOP detection; clock stretching; ACK on the very next SCL low |
| 4 | SMBus | T | 10–100k | 2 (+ALERT) | as I2C | CRC-8 (0x07) PEC | `XCLK SH CNT OD COND CRC TMO` | 25–35 ms clock-low timeout |
| 5 | I3C SDR | T | ≤ 12.5 MHz | 2 | START/STOP | T-bit parity | `XCLK SH CNT OD COND CRC` | Switches open-drain ↔ push-pull; dynamic addressing (partial support only) |
| 6 | MDIO | T (PHY) | ≤ 2.5 MHz | 2 | 32× `1` preamble, ST=01 | — | `XCLK SH CNT PAT OD` | Turnaround: target drives data in read cycles |
| 7 | SWD | T | ≤ ~15 MHz | 2 | Start bit | Parity | `XCLK SH CNT CRC OD` | Turnaround cycles, 3-bit ACK |
| 8 | JTAG | T | ≤ ~15 MHz | 4–5 | TAP state machine | — | `XCLK SH CNT` + 16-state FSM | TAP FSM driven by TMS each TCK |
| 9 | I2S | T | BCLK ~3 MHz | 3 | WS edge (1-bit delay) | — | `XCLK SH CNT` | Word boundary from WS edge |
| 10 | SD card (SPI mode) | T | ≤ ~15 MHz | 4 | Start token | CRC-7 (0x09) cmd, CRC-16 (0x1021) data | `XCLK SH CNT CRC PAT` | Two CRCs in one protocol |
| 11 | PS/2 | T (device) | 10–16.7 kHz, device makes clock | 2 | Start bit | Odd parity | `NCO SH CNT CRC OD` | Device generates clock; host can request-to-send by pulling clock low |

### 2.2 Asynchronous / self-timed protocols

| # | Protocol | Role | Rate | Pins | Framing | Check | Primitives | Hard part |
|---|---|---|---|---|---|---|---|---|
| 12 | UART | T/C | 300 b/s – 3 Mb/s | 2 | Start/stop bits | Opt. parity | `NCO REC SH CNT CRC` | Start-edge resync, fractional baud |
| 13 | MIDI | T | 31.25 kb/s | 1 | UART 8N1 | — | `NCO REC SH CNT` | Running status (software) |
| 14 | DMX512 | T | 250 kb/s 8N2 | 1–2 (RS-485) | Break ≥ 88 µs, MAB ≥ 8 µs | — | `NCO REC SH CNT TMO` | Break detection; 513-slot counting |
| 15 | LIN | T | ≤ 20 kb/s | 1 | Break ≥ 13 bits, sync 0x55 | PID parity, sum-with-carry checksum | `NCO REC SH CNT TMO PAT CRC SUM` | Auto-baud from the 0x55 sync byte |
| 16 | Modbus RTU | T | 9.6k–115k | 2 | 3.5-char silence | CRC-16 (0x8005 refl.) | `NCO REC SH CNT TMO CRC` | Silence-based framing |
| 17 | DALI | T | 1200 b/s | 1 | Start bit + stop idle | — | `NCO REC MAN TMO` | Manchester at very low rate |
| 18 | 1-Wire | T | ~15.4 kb/s (std) | 1 | Reset ≥ 480 µs | CRC-8 (0x31 refl.) | `PW TMO OD CRC ARB RESP` | Presence pulse timing; search ROM uses wired-AND readback |
| 19 | Wiegand | T | ~50 µs pulses | 2 | Pulse train + gap | Even/odd parity | `PW SH CNT TMO CRC` | Bit = which wire pulsed |
| 20 | CAN 2.0 | T | ≤ 1 Mb/s | 2 (via transceiver) | SOF … EOF | CRC-15 (0x4599) | `NCO REC STF CRC PAT ARB RESP TMO` | Continuous resync; arbitration; ACK in the same bit; stuffing after 5 equal bits of **either** value |
| 21 | HDLC / AX.25 | T | ≤ ~10 Mb/s | 1–2 | Flag 0x7E | CRC-16-CCITT (0x1021 refl.) | `NCO REC NRZI STF PAT CRC` | Stuff `0` after five `1`s; flag must bypass the stuffer |
| 22 | USB 1.1 low speed | T | 1.5 Mb/s (40 clk/bit) | 2 + pull-up | SYNC, EOP (SE0) | CRC-5 (0x05), CRC-16 (0x8005 refl.) | `NCO REC NRZI STF CRC PAT DIFF RESP TMO` | Stuff after six `1`s; reply within ~7.5 bit times; SE0 detection; enumeration in software |
| 23 | USB 1.1 full speed | T | 12 Mb/s (5 clk/bit) | 2 + pull-up | as LS | as LS | as LS | **Stretch**: 5 clocks/bit is tight for recovery; pad speed unknown |
| 24 | 10BASE-T | T | 10 Mb/s (6 clk/bit) | 2 TX + 1–2 RX (Pmod) | 7×0x55 + SFD 0xD5 | CRC-32 (0x04C11DB7 refl.) | `NCO REC MAN PAT CRC DIFF TMO` | 3 clocks per half-bit; link pulses every 16 ± 8 ms; external receive comparator |
| 25 | S/PDIF RX | T | 3.072 Mb/s @ 48 kHz | 1 | Preambles (BMC violations) | Parity | `REC BMC PAT CRC` | Preambles deliberately break the BMC rule |
| 26 | SENT | T | Tick 3–90 µs | 1 | Sync pulse (56 ticks) | CRC-4 (0x0D) | `PW REC CNT CRC` | Calibrate tick from sync pulse; value = pulse period |

### 2.3 Pulse-coded / one-way protocols

| # | Protocol | Role | Rate | Pins | Framing | Check | Primitives | Hard part |
|---|---|---|---|---|---|---|---|---|
| 27 | WS2812 LEDs | C (TX) | 800 kb/s | 1 | Reset low > 50–280 µs | — | `NCO PW SH CNT TMO` | Bit → short/long high pulse |
| 28 | DShot (150–1200) | C (TX) | ≤ 1.2 Mb/s | 1 | 16-bit frame | 4-bit XOR of nibbles | `NCO PW SH CNT SUM` | Duty-cycle bits (37.5 % / 75 %) |
| 29 | Servo PWM | C | 50 Hz, 1–2 ms | 1 | Period | — | `PW` | Trivial; timer only |
| 30 | IR NEC | T (RX) / C (TX) | 562.5 µs units | 1 | 9 ms leader + 4.5 ms space | Inverted address/command bytes | `CAR PD PAT CNT SUM` | 38 kHz carrier on TX; pulse-distance decode |
| 31 | IR RC-5 | T / C | 1.778 ms/bit | 1 | 2 start bits | — | `CAR MAN CNT` | 36 kHz carrier; Manchester |

### 2.4 Non-protocol interfaces worth supporting (good flexibility demos)

| # | Interface | Primitives | Note |
|---|---|---|---|
| 32 | Quadrature encoder | `COND CNT` | Pure combinational decode + up/down counter — ideal LUT-slot demo |
| 33 | PDM microphone | `NCO XCLK SH` + filtering | Capture is easy; the decimation filter is arithmetic → CPU, or out of scope |

### 2.5 Out of scope (and why)

| Protocol | Reason |
|---|---|
| USB 2.0 high speed (480 Mb/s), PCIe, HDMI/TMDS, SATA | Far beyond core clock and pad speed |
| 100BASE-TX | 125 MBd with 3-level MLT-3 analog signaling |
| MIPI D-PHY, LVDS | Low-voltage differential receivers needed |
| 4–20 mA, HART | Analog |

---

## 3. Primitive tally → implementation decision

Count = number of protocols in §2.1–2.4 that need the primitive.

| Primitive | Count | Who needs it most | Decision |
|---|---|---|---|
| `SH`, `CNT` | ~30 | everyone | **Bit-engine core** (`IN`/`OUT` with N-pin width, X/Y counters, auto push/pull) |
| `NCO` | 19 | all async + TX-only | **Hard helper**: fractional tick generator, one per bit engine |
| `REC` | 15 | UART family, CAN, USB, Ethernet, S/PDIF, SENT | **Hard helper**: edge-resync bit-timing (start-edge mode + continuous mode) |
| `CRC` (incl. parity) | 18 | USB, Ethernet, CAN, HDLC, SD, SMBus, 1-Wire, … | **Hard helper**: width 1–32, poly, init, reflect in/out, xorout. Parity = width-1 CRC |
| `XCLK` | 12 | SPI, I2C, SWD, JTAG, I2S, … | **Bit-engine instruction**: `WAIT` on pin edge; limits external clock to ≈ core/4 |
| `TMO` | 13 | breaks, resets, silences, link pulses | **Hard helper**: timers with ≥ 22-bit range (35 ms @ 60 MHz ≈ 2.1 M cycles) or a prescaler |
| `OD` | 10 | I2C family, MDIO, SWD, PS/2, 1-Wire | **Pin layer**: per-pin output-enable driven by engines; open-drain mode bit |
| `PAT` | 10 | sync words, preambles, flags | **Hard helper**: 32-bit value + mask matcher on a bit stream |
| `PW` / `PD` | 9 | WS2812, DShot, 1-Wire, SENT, servo, IR | **Hard helper**: edge-timestamp capture + scheduled-edge compare (timestamped I/O) |
| `STF` | 4 | USB, CAN, HDLC | **Hard helper**: run length N, count `1`s-only or either value, insert fixed bit or complement. Few protocols, but all are the high-rate ones — software is too slow |
| `NRZI` / `MAN` / `BMC` | 3 / 4 / 1 | USB, HDLC, Ethernet, DALI, RC-5, S/PDIF | **Hard helper**: one line codec with mode select. BMC preamble violations → pattern matcher on raw cells, or LUT slot |
| `RESP` | 5 | USB, CAN ACK, I2C ACK, 1-Wire | Bit-level: bit engine. Packet-level (USB): reply prepared ahead in FIFO, triggered by hardware |
| `COND` | 4 | I2C, SMBus, I3C, quadrature | **LUT slot**: a few LUTs produce `start`/`stop`/`step` events for the bit engine |
| `DIFF` | 3 | USB, Ethernet | Pin layer + **LUT slot** (SE0 = both lines low → 1 LUT) |
| `ARB` | 2 | CAN, 1-Wire search | Bit-engine: sample the pin in the same bit it drives (read-after-drive) |
| `CAR` | 2 | IR NEC, RC-5 | **LUT slot**: AND data with an NCO tick output |
| `SUM` | 3 | LIN, DShot, NEC | **CPU** (byte-rate; no hardware needed) |
| FSM above bit level | many | JTAG TAP, USB enumeration, register maps | **CPU**, or bit-engine program for small FSMs (JTAG TAP) |

---

## 4. Derived requirements

### Hard helpers (confirmed by the survey)
1. **NCO tick generator** — fractional, ≥ 24-bit accumulator.
2. **Clock recovery** — start-edge and continuous-resync modes, programmable bit period and sample point.
3. **Line codec** — NRZ / NRZI / Manchester (both polarities) / BMC, encode + decode.
4. **Bit stuffer/unstuffer** — N ∈ {1..8}, count-ones-only or either-value, insert `0`/`1`/complement, stuff-error flag, bypass for flags/SYNC.
5. **CRC/LFSR** — width 1–32, any polynomial, init, reflect in/out, xorout; `match` flag for receive.
6. **Pattern matcher** — 32-bit value + mask over the last 32 bits.
7. **Timer / timestamp unit** — ≥ 22-bit range; modes: timeout, period, edge-capture, scheduled edge.

### Bit-engine ISA must include
- `WAIT` on pin level/edge, tick, helper flag, IRQ.
- `IN`/`OUT` of 1–N pins (QSPI needs 4), to/from helper streams.
- Per-pin direction control mid-program (turnaround, open-drain).
- `JMP` on pin, counter, helper flag (CRC ok, pattern match, stuff error, timeout).
- Read-after-drive in the same bit (CAN arbitration, 1-Wire search).

### LUT slot — sized by its uses
I2C/I3C START/STOP, USB SE0, IR carrier gating, quadrature decode, S/PDIF preamble detect,
plus "protocols nobody listed." Each needs 1–8 LUTs → **16–32 LUT4 + FF cells is sufficient**.
A larger fabric is not justified by this survey.

### CPU handles
Checksums by addition, enumeration/descriptor logic, register maps, address matching above the
bit level, PDM filtering (if attempted), and anything at byte rate or slower.

### Key numbers
| Parameter | Value | Driven by |
|---|---|---|
| Max serial bit rate | 10 Mb/s (12 Mb/s stretch) | 10BASE-T, USB FS |
| Max external clock in | ≈ core / 10 ≈ 6 MHz when the target must drive data back (SPI MISO); ≈ core / 4 receive-only | synchronizer + engine response time (see isa.md §6.3) |
| CRC width | 1–32 | parity … Ethernet |
| Stuff run length | 5, 6 | CAN, HDLC, USB |
| Timer range | 100 ns – 35 ms | NLP pulse … SMBus timeout |
| Max pins per protocol | 6 | QSPI |
| Concurrent engines for a bridge demo | 3–4 | e.g. USB ↔ UART/I2C |

---

## 5. Open questions
1. **Pad toggle rate** on the IHP CMOS5L Tiny Tapeout I/O — decides USB FS and clean 10BASE-T edges.
2. **Achievable core clock** — 60 MHz assumed; Ethernet needs it, everything else has margin.
3. **External parts**: USB D- 1.5 kΩ pull-up (switchable via a GPIO), 10BASE-T magnetics + RX comparator Pmod, CAN transceiver, I2C pull-ups.
4. Is **I3C** worth partial support, or listed as out of scope?
5. Does the CPU need to **reconfigure helpers mid-packet** (e.g. CAN FD rate switch)? If yes, config writes must be glitch-free.

---

## 6. Focus-set requirements (UART, SPI, I2C → USB LS, 10BASE-T; CAN ready)

### 6.1 Primitive matrix

| Primitive | UART | SPI | I2C | USB LS | 10BASE-T | CAN (later) | Tier |
|---|---|---|---|---|---|---|---|
| `SH` `CNT` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | core |
| `NCO` | ✓ | | | ✓ | ✓ | ✓ | core |
| `REC` start-edge | ✓ | | | | | SOF hard sync | core |
| `REC` continuous resync | | | | ✓ | ✓ | ✓ | core (needed by stretch; build once) |
| `XCLK` | | ✓ | ✓ | | | | core |
| `OD` | | | ✓ | (output-enable for half duplex) | | (if no transceiver) | core |
| `COND` START/STOP | | | ✓ | | | | core |
| `RESP` | | MISO before next edge | ACK on next SCL low; clock stretching | reply ≤ ~7.5 bit times | | ACK in same frame | core / stretch |
| `CRC` | parity | | | CRC-5, CRC-16 | CRC-32 | CRC-15 | core (width 1–32 from day one) |
| `STF` | | | | 6 ones, insert 0 | | 5 either value, complement | stretch (both modes in one unit) |
| `NRZI` | | | | ✓ | | | stretch |
| `MAN` | | | | | ✓ | | stretch |
| `PAT` | | | | SYNC | preamble + SFD | | stretch |
| `DIFF` / SE0 | | | | ✓ | ✓ | | stretch |
| `TMO` | break (opt.) | | bus timeout (opt.) | reset/suspend (SE0) | link pulses 16 ± 8 ms | bus idle | stretch |
| `ARB` read-after-drive | | | (multi-controller only) | | | ✓ | core (free if pins are readable while driven) |

### 6.2 Cross-cutting requirement: event vectors

I2C START/STOP can arrive at **any** point in a transfer and must restart the target's program.
USB (EOP/SE0), Ethernet (carrier loss) and CAN (error frame) have the same shape.
→ Each bit engine gets a configurable **event → forced jump** mechanism: a qualified condition
(edge on pin A while pin B is at a level, or a helper flag) reloads the PC with a vector address.
This handles `COND` in hardware without the LUT slot, and is the single mechanism all five
focus protocols (plus CAN) use for abort/restart.

### 6.3 What gets built, in order

**Core (UART, SPI, I2C)**
1. Pin layer: synchronizer, glitch filter, per-pin output-enable with open-drain mode.
2. Bit engine: `WAIT` pin/edge/tick/flag, `IN`/`OUT`, `JMP` on pin/counter/flag, pin-direction
   control, read-after-drive, **event vectors** (§6.2).
3. NCO tick generator.
4. Clock recovery: start-edge mode (UART) and continuous-resync mode with programmable bit
   period, sample point and resync width (needed by USB/Ethernet, and by CAN later).
5. CRC/LFSR unit: width 1–32, poly, init, reflect, xorout, match flag (UART parity uses width 1).

I2C clock stretching: the engine holds SCL low (output-enable) while it waits on a FIFO, and
releases it when data arrives. Needs no extra hardware beyond (1) and (2).

**Stretch (USB LS, 10BASE-T)** — adds only:
6. Bit stuffer/unstuffer — built with **both** USB mode (6 ones, insert 0) and CAN mode
   (5 of either value, insert complement), per-bit enable, stuff-error flag.
7. Line codec: NRZI and Manchester (encode + decode).
8. Pattern matcher: USB SYNC, Ethernet preamble/SFD.
9. Differential / SE0 detection in the pin layer.
10. Timer unit with ≥ 22-bit range (Ethernet link pulses, USB reset detect).
11. Pre-loaded reply FIFO triggered by hardware (USB turnaround).

### 6.4 Keeping CAN easy to add
CAN needs nothing new if these are respected:
| CAN need | Provided by |
|---|---|
| Continuous resync with sync/phase segments | Clock recovery continuous mode (core #4) — expose segment lengths as registers, not just a sample point |
| Hard sync on SOF | Clock recovery start-edge mode (core #4) |
| 5-bit either-value stuffing, enabled only SOF…CRC | Stuffer CAN mode + per-bit enable (stretch #6) |
| CRC-15 | CRC unit (core #5) |
| Arbitration (compare driven vs. sampled bit) | Read-after-drive (core #2) |
| Error frame / bus-off abort | Event vectors (§6.2) |
| Bus idle (11 recessive) | Engine bit counting, or timer (stretch #10) |
Only addition: a CAN transceiver Pmod for real buses.

### 6.5 Deferred
- **LUT slot**: no focus protocol requires it (START/STOP handled by event vectors, SE0 in the
  pin layer). Reserve crossbar ports so it can be added without interface changes.
- Timestamp / pulse-width unit (pulse-coded protocols only).

### 6.6 Software (CPU) responsibilities in the focus set
- UART: buffering.
- SPI: register map / command decode.
- I2C: address match beyond the first byte, register map, read/write pointer.
- USB: enumeration, descriptors, endpoint logic.
- 10BASE-T: ARP / ICMP echo reply (minimal demo stack).
- CAN (later): ID filtering, error counters (TEC/REC), error-passive / bus-off, retransmission.

### 6.7 External hardware for testing
| Protocol | Needed |
|---|---|
| UART | USB-UART adapter (or the demo-board RP2350) |
| SPI | RP2350 as SPI controller |
| I2C | Pull-up resistors (~4.7 kΩ) + RP2350 as I2C controller |
| USB LS | USB connector + 1.5 kΩ D- pull-up (GPIO-switchable) |
| 10BASE-T | Magnetics/RJ45 + receive comparator Pmod |
| CAN (later) | 3.3 V CAN transceiver Pmod + a second CAN node |

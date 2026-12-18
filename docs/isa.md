# Bit-Engine Instruction Set

Status: draft v0.1. Context: `spec.md` §6.4 (L2 bit layer). Requirements: `protocol_survey.md` §6.

A bit engine is a small state machine that executes **one 16-bit instruction per engine
cycle**, with exactly predictable timing. Engines share one instruction memory.
Protocol behavior lives entirely in the program and the engine's configuration registers.

---

## 1. Programmer's model

| State | Width | Description |
|---|---|---|
| `PC` | 6 | Program counter into shared instruction memory (64 instructions) |
| `X`, `Y` | 32 | Scratch registers; loop counters |
| `OSR` | 32 | Output shift register, filled from the TX FIFO (CPU → engine) |
| `ISR` | 32 | Input shift register, emptied into the RX FIFO (engine → CPU) |
| TX FIFO, RX FIFO | 4 × 32 | Queues to/from the CPU (depth is a parameter) |
| Inputs `I0–I15` | 16 × 1 | Each selected from the signal crossbar: pins, helper flags, other engines' outputs |
| Outputs `O0–O7` | 8 × 1 | Value and output-enable (`OE`) for each; routed to pins through the crossbar |
| RX stream in | 1-bit stream | From a helper (clock recovery, line codec, stuffer…), source set by `STREAM_SRC` |
| TX stream out | 1-bit stream | To a helper; helpers select it as their source |
| IRQ flags | 8 (shared) | Set/wait/clear by any engine; flags 0–3 also interrupt the CPU |

**Engine cycle.** Either every `clk` or every tick of a chosen NCO (`CLKSEL`). Running from an
NCO tick is how an engine is paced to a bit rate (e.g. 8 cycles per UART bit).

**Inputs are synchronized.** An input change is visible to the engine 2 `clk` after it happens on
the pin (3 with the glitch filter).

---

## 2. Timing rules

1. Every instruction takes **1 engine cycle**, plus its **delay** field (0–15).
2. An instruction can **stall**: `WAIT` until its condition holds, `PUSH`/`PULL` with block on a
   full/empty FIFO, `IN`/`OUT` on a stream that is not ready. The delay starts after the stall ends.
3. **Side-set** outputs change at the start of the instruction and hold during a stall.
4. **Wrap**: when `PC` reaches `WRAP_TOP` it continues at `WRAP_BOTTOM` with no cycle cost, so
   loops need no `JMP`.
5. **Event vectors** (§5) can interrupt any instruction, including a stall or a delay.

---

## 3. Encoding

```
 15  13 12        9 8                        0
┌──────┬───────────┬──────────────────────────┐
│  op  │ delay/side │        arguments         │
└──────┴───────────┴──────────────────────────┘
```

**Delay/side field `[12:9]`.** Split by `EXECCTRL`:
- `SIDE_COUNT` (0–2) most-significant bits are side-set values for `O[SIDE_BASE…]`.
- If `SIDE_OPT` = 1, the top bit is a side-set **enable** (side-set only on instructions that ask).
- Remaining low bits are the delay.

| Configuration | Bits `[12:9]` | Max delay |
|---|---|---|
| No side-set | `dddd` | 15 |
| 1 side pin | `s ddd` | 7 |
| 1 side pin, optional | `e s dd` | 3 |
| 2 side pins | `ss dd` | 3 |

### 3.1 Opcodes

| op | Mnemonic | `[8:6]` | `[5]` | `[4:0]` |
|---|---|---|---|---|
| `000` | `JMP cond, addr` | cond | addr[5] | addr[4:0] |
| `001` | `WAIT pol, src, idx` | `[8]` pol, `[7:6]` src | idx[5] | idx[4:0] |
| `010` | `IN src, n` | src | 0 | n (0 = 32) |
| `011` | `OUT dst, n` | dst | 0 | n (0 = 32) |
| `100` | `PUSH` / `PULL` | `[8]` 0 = PUSH, 1 = PULL; `[7]` if-full / if-empty; `[6]` block | 0 | 0 |
| `101` | `MOV dst, op, src` | dst | `[5:4]` op | `[3]` 0, `[2:0]` src |
| `110` | `IRQ` | `[8]` 0, `[7]` clear, `[6]` wait | 0 | `[2:0]` index |
| `111` | `SET dst, value` | dst | 0 | value (5 bits) |

### 3.2 Operand tables

**JMP conditions**
| cond | Syntax | Jumps when |
|---|---|---|
| 0 | *(none)* | always |
| 1 | `!x` | X == 0 |
| 2 | `x--` | X != 0, then X decrements (either way) |
| 3 | `!y` | Y == 0 |
| 4 | `y--` | Y != 0, then Y decrements |
| 5 | `x!=y` | X != Y |
| 6 | `pin` | input `I[JMP_PIN]` is 1 |
| 7 | `!osre` | OSR not empty (shift count < pull threshold) |

**WAIT sources** (`pol` = level waited for)
| src | Syntax | Waits until |
|---|---|---|
| 0 | `wait pol in idx` | input `I[idx]` == pol (absolute index, 0–15) |
| 1 | `wait pol irq idx` | IRQ flag idx == pol; if pol = 1 the flag is cleared on completion |
| 2 | `wait 1 tick idx` | next tick of NCO idx (for engines running every clk) |
| 3 | — | reserved |

**IN sources / OUT destinations / MOV / SET**
| code | IN src | OUT dst | MOV src | MOV dst | SET dst |
|---|---|---|---|---|---|
| 0 | `pins` (I[IN_BASE…]) | `pins` (O[OUT_BASE…]) | `pins` | `pins` | `pins` (O[SET_BASE…]) |
| 1 | `x` | `x` | `x` | `x` | `x` |
| 2 | `y` | `y` | `y` | `y` | `y` |
| 3 | `null` (zeros) | `null` (discard) | `null` | `oe` | `oe` |
| 4 | `stream` (RX stream) | `stream` (TX stream) | — | — | — |
| 5 | `isr` | `oe` | `isr` | `pc` | — |
| 6 | `osr` | `pc` | `osr` | `isr` | — |
| 7 | — | `isr` | — | `osr` | — |

MOV op: `00` copy, `01` invert (`~`), `10` bit-reverse (`::`), `11` reserved.
`nop` assembles to `mov y, y`.

### 3.3 Shift behavior
- `IN src, n` shifts n bits into ISR (direction from `SHIFTCTRL.IN_RIGHT`).
  `OUT dst, n` shifts n bits out of OSR (`SHIFTCTRL.OUT_RIGHT`; right = LSB first).
- **Pushed words are right-aligned**: a push of k bits delivers them in bits `[k-1:0]`.
- **Autopush** (`SHIFTCTRL.AUTOPUSH`): ISR is pushed when its count reaches `PUSH_THRESH`.
  **Autopull** (`AUTOPULL`): OSR is refilled when its count reaches `PULL_THRESH`.
  With `PULL_ZERO` set, an autopull from an empty FIFO loads zeros instead of stalling
  (SPI target transmit, where the controller never waits).
- `MOV isr, …` resets the ISR count to 0. `MOV osr, …` sets the OSR count to 0 (full).
- **Streams**: `IN stream, n` / `OUT stream, n` move one bit per `clk` while the stream is ready,
  and stall otherwise. The instruction completes when all n bits have moved. Pacing therefore
  comes from the helper chain (e.g. a codec that accepts a bit only on its NCO tick).

---

## 4. Configuration registers (per engine, base `0x5000 + n·0x40`)

| Offset | Register | Fields |
|---|---|---|
| `0x00` | `CTRL` | `EN`, `RESTART` (PC ← ORIGIN, clear ISR/OSR counts; self-clearing), `CLR_FIFOS` |
| `0x04` | `CLKSEL` | 0 = every clk, k = tick of NCO k−1 |
| `0x08` | `EXECCTRL` | `WRAP_BOTTOM`, `WRAP_TOP`, `JMP_PIN`, `SIDE_COUNT`, `SIDE_OPT`, `SIDE_BASE` |
| `0x0C` | `SHIFTCTRL` | `IN_RIGHT`, `OUT_RIGHT`, `AUTOPUSH`, `AUTOPULL`, `PULL_ZERO`, `PUSH_THRESH`, `PULL_THRESH` |
| `0x10` | `PINCTRL` | `IN_BASE`, `OUT_BASE`, `OUT_COUNT`, `SET_BASE`, `SET_COUNT` |
| `0x14` | `ORIGIN` | program start address |
| `0x18` | `EV0` | event vector slot 0 (§5) |
| `0x1C` | `EV1` | event vector slot 1 |
| `0x20` | `TXF` | write: push word to TX FIFO |
| `0x24` | `RXF` | read: pop word from RX FIFO |
| `0x28` | `FSTAT` | FIFO levels, full/empty flags |
| `0x2C` | `STATUS` | PC, stalled, current instruction (read-only) |
| `0x30` | `X` | readable; writable while disabled |
| `0x34` | `Y` | readable; writable while disabled |
| `0x38` | `STREAM_SRC` | RX stream source select |

Shared: `0x5300` `IRQ` — 8 flags, read, write-1-to-clear; `0x5304` `IRQ_CPU_EN` — which of
flags 0–3 interrupt the CPU. Input selects for `I0–I15` are crossbar registers (`0x4100`).
Instruction memory: `0x5800`, one instruction per 32-bit word (bits `[15:0]`).

Programs are assembled position-independent; the loader relocates jump targets and sets
`ORIGIN`, `WRAP_*` for the address where it places each program.

---

## 5. Event vectors

Each engine has two slots, `EV0` (higher priority) and `EV1`.

| Field | Meaning |
|---|---|
| `EN` | slot enabled |
| `TYPE` | `00` A rises, `01` A falls, `10` A changes, `11` A is high (flag) |
| `A` | input index 0–15 |
| `QUAL` | if set, only fire while input `B` == `BLEVEL` |
| `B`, `BLEVEL` | qualifier input and level |
| `VECTOR` | address loaded into PC |

Detection runs every `clk`, even when the engine runs from an NCO tick; a fired event is latched
until the engine's next cycle. On firing: PC ← `VECTOR`; any stall or delay is abandoned;
ISR and OSR counts reset to 0. X, Y, FIFOs and outputs are unchanged.

| Protocol | Slot setup |
|---|---|
| I2C | EV0: SDA falls, qualified SCL = 1 → `start`; EV1: SDA rises, qualified SCL = 1 → `stop` |
| SPI | EV0: CS rises → `idle` |
| USB (stretch) | EV0: SE0 flag high → `eop` |
| CAN (later) | EV0: error flag high → `error` |

---

## 6. Example programs

Assembler syntax: `label:`, `[n]` = delay, `side v` = side-set, `.wrap_target` / `.wrap`.

### 6.1 UART transmit
Engine clocked by an NCO at **8 × baud**. `O0` = TX. `OUT_RIGHT` = 1 (LSB first).
`SET_BASE` = `OUT_BASE` = O0, counts 1. No side-set.

```
    set oe, 1               ; drive TX
    set pins, 1             ; idle high
.wrap_target
    pull block              ; wait for a byte from the CPU
    set x, 7                ; 8 data bits
    set pins, 0      [7]    ; start bit: 8 cycles
bit:
    out pins, 1      [6]    ; data bit: 7 cycles ...
    jmp x--, bit            ; ... + 1 = 8 cycles per bit
    set pins, 1      [5]    ; stop bit: 6 + pull 1 + set x 1 = 8 cycles
.wrap
```
8 instructions. If the FIFO is empty, `pull` stalls with the line high (idle), as UART requires.

### 6.2 UART receive
Engine clocked by an NCO at **8 × baud**. `I0` = RX, `IN_BASE` = I0, `JMP_PIN` = I0.
`IN_RIGHT` = 1, `PUSH_THRESH` = 8 (byte arrives right-aligned).

```
.wrap_target
start:
    wait 0 in 0             ; start bit begins
    set x, 7         [10]   ; 11 cycles: next instruction lands 1.5 bits after the edge
bit:
    in pins, 1              ; sample mid-bit
    jmp x--, bit     [6]    ; 8 cycles per bit
    jmp pin, good           ; stop bit (9.5 bits after the edge) must be high
    irq set 1               ; framing error -> CPU
    mov isr, null           ; discard the bad byte
    wait 1 in 0             ; wait for the line to go idle
    jmp start
good:
    push noblock            ; byte to CPU (dropped if FIFO full; counted in SYS)
.wrap
```
10 instructions. Sampling error ≤ 1/8 bit from the 8× clock plus 2–3 `clk` of synchronizer delay.

### 6.3 SPI target, mode 0
Engine runs **every clk**. `I0` = SCK, `I1` = MOSI, `I2` = CS_n; `O0` = MISO.
`IN_BASE` = I1, `OUT_BASE` = `SET_BASE` = O0. Shift left (MSB first), `AUTOPUSH` and `AUTOPULL`
at 8, `PULL_ZERO` = 1. **EV0**: I2 rises → `idle`.

```
idle:
    set oe, 0               ; release MISO
    wait 0 in 2             ; CS asserted
    set oe, 1               ; drive MISO
.wrap_target
    out pins, 1             ; present next bit (SCK is low)
    wait 1 in 0             ; SCK rises
    in pins, 1              ; sample MOSI
    wait 0 in 0             ; SCK falls
.wrap
```
7 instructions. CS rising mid-byte jumps to `idle` and discards the partial byte.
**Speed limit:** MISO changes about 4 `clk` after SCK falls (2 sync + wait + out) and must be
valid before SCK rises, so SCK ≤ about `clk / 10` (≈ 6 MHz at 60 MHz).

### 6.4 I2C target
Engine runs **every clk**. `I0` = SCL, `I1` = SDA. `O0` = SDA, `O1` = SCL, both pins in
**open-drain** mode (value 0 pulls low, 1 releases). `IN_BASE` = I1, `OUT_BASE` = `SET_BASE` = O0
(count 1). Side-set: 1 pin, optional, `SIDE_BASE` = O1 (SCL, for clock stretching).
Shift: ISR left (MSB first), OSR right. **EV0**: I1 falls while I0 = 1 → `start`.
**EV1**: I1 rises while I0 = 1 → `stop`.

CPU reply word after each received byte: bit 0 = ACK value (0 = ACK), bit 1 = controller reads
next, bits 9:2 = data to send, bit-reversed (sent LSB-of-field first = data MSB first).

```
stop:
    set pins, 1      side 1 ; release SDA and SCL
    irq set 2               ; tell CPU: STOP
idle:
    jmp idle                ; wait for START (EV0)
start:
    set pins, 1      side 1 ; both released
rxbyte:
    set x, 7
rxbit:
    wait 0 in 0             ; SCL low
    wait 1 in 0             ; SCL high: SDA is valid
    in pins, 1              ; sample SDA
    jmp x--, rxbit
    wait 0 in 0             ; end of 8th clock
    nop              side 0 ; stretch: hold SCL low
    push block              ; byte to CPU
    pull block              ; CPU reply word
    out pins, 1             ; drive ACK / NACK on SDA
    out x, 1                ; x = 1 if controller reads next
    nop              side 1 ; release SCL: controller clocks the ACK
    wait 1 in 0
    wait 0 in 0
    set pins, 1             ; release SDA
    jmp !x, rxbyte          ; controller writes next
txbyte:
    set x, 7
txbit:
    out pins, 1             ; data bit while SCL low
    wait 1 in 0
    wait 0 in 0
    jmp x--, txbit
    set pins, 1             ; release SDA for the controller's ACK
    wait 1 in 0
    in pins, 1              ; controller ACK (0) or NACK (1)
    wait 0 in 0
    nop              side 0 ; stretch while the CPU prepares the next byte
    push block              ; ACK bit to CPU
    pull block              ; next reply word
    out null, 2             ; skip ACK/direction bits
    nop              side 1 ; release SCL
    jmp txbyte              ; after a NACK the controller sends STOP (EV1)
```
33 instructions. Address matching and register maps are CPU software: the CPU NACKs bytes not
meant for this target. START and STOP are handled anywhere in the program by the event vectors.

---

## 7. Program sizes and memory

| Program | Instructions |
|---|---|
| UART TX | 8 |
| UART RX | 10 |
| SPI target | 7 |
| I2C target | 33 |
| UART TX + RX + SPI together | 25 |

64 shared instructions fit any two focus-set protocols at once. USB and 10BASE-T programs are
shorter than I2C because stuffing, CRC and line coding run in the helpers (`OUT stream` /
`IN stream`); they are specified when the stretch helpers are designed.

---

## 8. Design decisions

| Decision | Reason |
|---|---|
| 16-bit fixed instructions, 8 opcodes | Small decoder; covers every focus-set program above |
| 64 shared instructions (6-bit addresses) | I2C alone needs 33; two engines share one memory |
| Inputs and flags both come from the crossbar | One mechanism: a pin, a CRC-match flag or a pattern-match flag look the same to `WAIT` and `JMP pin` |
| Event vectors instead of interrupts | Cycle-exact restart on bus conditions without polling; covers I2C, SPI, USB, Ethernet, CAN |
| Stream IN/OUT paced by the helper | Engine programs stay short; timing comes from the configured hardware |
| Right-aligned pushes | CPU reads bytes without shifting |
| Side-set with optional enable | Clock stretching and clock outputs without extra instructions |

## 9. Open items
1. Exact bit positions of every configuration field. Fixed so far (step 1, `src/bit_engine.v`):
   `CTRL` [0] EN, [1] RESTART · `EXECCTRL` [5:0] WRAP_BOTTOM, [13:8] WRAP_TOP, [19:16] JMP_PIN ·
   `PINCTRL` [18:16] SET_BASE, [22:20] SET_COUNT · `ORIGIN` [5:0] ·
   `STATUS` [5:0] PC, [11:8] delay left, [31:16] current instruction. The rest follow with later steps.
2. USB and 10BASE-T programs (with the stretch helpers).
3. Assembler: `tools/asm.py`, emitting relocatable programs plus configuration.

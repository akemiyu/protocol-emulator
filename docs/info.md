<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

A programmable protocol emulator. Small programmable bit engines, fixed helper blocks (timing, CRC)
and a CPU are configured at power-up so the chip can act as a UART, SPI or I2C device, or a
protocol it was not designed for. The full architecture is in `docs/spec.md`, and the bit-engine
instruction set is in `docs/isa.md`.

The chip has two modes, selected by `ui[7]` (MODE):

- **Host mode (MODE = 1):** the chip is halted and an SPI host port on `ui[0..2]` / `uo[0]` reads and
  writes every internal register (the register bus). This is how programs and settings are loaded.
- **Run mode (MODE = 0):** the loaded configuration runs on the remaining pins.

Current status: host port, register bus and SYS registers.

## How to test

1. Hold MODE (`ui[7]`) high and reset the chip.
2. Use SPI mode 0, MSB first, with SCK at no more than clk/10. Pins: SCK = `ui[0]`, MOSI = `ui[1]`,
   CS_n = `ui[2]`, MISO = `uo[0]`.
3. Send `9F` followed by 4 dummy bytes. The chip answers `50 45 4D 55` ("PEMU").
4. Write a word: `02 40 10 12 34 56 78` stores `0x12345678` in SCRATCH0 (address `0x4010`).
5. Read it back: `03 40 10 00` followed by 4 dummy bytes returns `12 34 56 78`.

## External hardware

None for the host port: the demo board's RP2350 acts as the SPI host.

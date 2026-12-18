# SPDX-License-Identifier: Apache-2.0
"""SPI master model for the host port (plays the role of the RP2350 loader).

Mode 0, MSB first. SCK is generated in units of the design clock: `half` clk
cycles low, then `half` cycles high, so SCK = clk / (2 * half).
"""

from cocotb.triggers import ClockCycles

# Pin positions (spec §3)
SCK, MOSI, CSN, MODE = 0, 1, 2, 7

CMD_WRITE, CMD_READ, CMD_ID = 0x02, 0x03, 0x9F


class SpiHost:
    def __init__(self, dut, half=5):
        self.dut = dut
        self.half = half
        self.ui = 0
        self._set(CSN, 1)
        self._set(MODE, 1)

    # -- pin helpers ------------------------------------------------------
    def _set(self, bit, val):
        if val:
            self.ui |= 1 << bit
        else:
            self.ui &= ~(1 << bit)
        self.dut.ui_in.value = self.ui

    def set_mode(self, host):
        self._set(MODE, 1 if host else 0)

    def set_pin(self, bit, val):
        """Drive one ui_in pin (for run-mode inputs such as engine I3-I6)."""
        self._set(bit, val)

    def _miso(self):
        return int(self.dut.uo_out.value) & 1

    # -- raw transfer -----------------------------------------------------
    async def transfer(self, tx_bytes):
        """Send bytes with CS low for the whole transfer; return bytes read."""
        clk = self.dut.clk
        rx = []
        self._set(CSN, 0)
        await ClockCycles(clk, self.half)
        for byte in tx_bytes:
            value = 0
            for i in range(7, -1, -1):
                self._set(MOSI, (byte >> i) & 1)   # change data while SCK is low
                await ClockCycles(clk, self.half)
                value = (value << 1) | self._miso()  # sample just before the rising edge
                self._set(SCK, 1)
                await ClockCycles(clk, self.half)
                self._set(SCK, 0)
            rx.append(value)
        await ClockCycles(clk, self.half)
        self._set(CSN, 1)
        self._set(MOSI, 0)
        await ClockCycles(clk, 4 * self.half)  # gap between transactions
        return rx

    # -- commands (spec §7) -----------------------------------------------
    async def read_id(self):
        rx = await self.transfer([CMD_ID, 0, 0, 0, 0])
        return int.from_bytes(bytes(rx[1:5]), "big")

    async def write(self, addr, words):
        if isinstance(words, int):
            words = [words]
        data = [CMD_WRITE, addr >> 8, addr & 0xFF]
        for w in words:
            data += list(w.to_bytes(4, "big"))
        await self.transfer(data)

    async def read(self, addr, count=1):
        rx = await self.transfer([CMD_READ, addr >> 8, addr & 0xFF, 0] + [0] * (4 * count))
        payload = bytes(rx[4:])
        words = [int.from_bytes(payload[i:i + 4], "big") for i in range(0, len(payload), 4)]
        return words[0] if count == 1 else words

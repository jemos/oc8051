# UART

**Source:** `rtl/verilog/oc8051_uart.v`  
**Enabled by:** `OC8051_UART`

---

## Overview

`oc8051_uart` implements the standard 8051 serial port. It supports four modes (shift register, 8-bit UART, 9-bit UART with fixed baud, 9-bit UART with variable baud) and can source baud rate from Timer 1 overflow, Timer 2, or a fixed oscillator divider.

---

## SFR registers

### SCON — Serial Control (`0x98`, bit-addressable)

| Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 |
|---|---|---|---|---|---|---|---|
| SM0 | SM1 | SM2 | REN | TB8 | RB8 | TI | RI |

| Field | Description |
|---|---|
| SM1:SM0 | Mode select (see table below) |
| SM2 | Multiprocessor communication enable |
| REN | Receive enable. Must be 1 to allow incoming data |
| TB8 | Transmit bit 8 (the 9th bit in modes 2 & 3) |
| RB8 | Received bit 8 (the 9th bit in modes 2 & 3) |
| TI | Transmit interrupt flag. Set when a byte finishes transmitting |
| RI | Receive interrupt flag. Set when a byte is received |

TI and RI must be cleared by software; they are not auto-cleared by the hardware.

### PCON — Power Control (`0x87`)

| Bit 7 | Bits 6:0 |
|---|---|
| SMOD | (other power-control bits, not relevant to UART) |

**SMOD = 1** doubles the baud rate for modes 1, 2, and 3.

---

## Operating modes

| SM1:SM0 | Mode | Frame | Baud rate source |
|---|---|---|---|
| `00` | 0 — Synchronous shift register | 8-bit, no start/stop | `fosc/12` via `pres_ow` |
| `01` | 1 — 8-bit UART | 10-bit (start + 8 data + stop) | Timer 1 or Timer 2 overflow |
| `10` | 2 — 9-bit UART fixed | 11-bit (start + 8 data + TB8 + stop) | `fosc/32` or `fosc/64` (SMOD) |
| `11` | 3 — 9-bit UART variable | 11-bit | Timer 1 or Timer 2 overflow |

---

## Baud rate generation

### Mode 0

Baud rate = fosc ÷ 12. Driven directly by `pres_ow` (the ÷12 prescaler overflow in `oc8051_sfr`).

### Mode 2

Baud rate = fosc ÷ 32 (SMOD=0) or fosc ÷ 16 (SMOD=1). The mode-2 clock source is a fixed divider; no timer configuration needed.

### Modes 1 and 3

Baud rate is derived from Timer 1 or Timer 2 overflow:

- **Timer 1** (most common): Configure Timer 1 in Mode 2 (8-bit auto-reload) with the correct reload value in TH1. Each T1 overflow (`t1_ow` pulse) clocks the baud rate generator.
- **Timer 2** (`tclk`/`rclk` bits in T2CON): Timer 2 can supply independent baud clocks for the transmitter (`tclk`) and receiver (`rclk`).

**SMOD** halves the divider (doubles the rate) for Timer 1-sourced baud in modes 1 & 3.

The internal `shift_tr` / `shift_re` registers implement the SMOD ÷2 or ÷1 from the baud source:

```verilog
// With SMOD=0: shift every other baud-source edge (÷2)
// With SMOD=1: shift every baud-source edge (÷1)
```

### Timer 1 baud rate formula

```
Baud = fosc / (12 × (256 − TH1) × (SMOD ? 1 : 2))
```

Common values at fosc = 11.0592 MHz:

| Baud | TH1 (Mode 2 reload) | SMOD |
|---|---|---|
| 9600 | `0xFD` | 0 |
| 19200 | `0xFD` | 1 |
| 57600 | `0xFF` | 1 |

---

## Transmit path

Writing to SBUF (`0x99`) starts a transmission:

1. The byte is packed into `sbuf_txd` with a start bit (0) appended at the LSB and a stop bit (1) at the MSB.
2. `trans` flag is set; `shift_tr` clocks the shift register at the baud rate.
3. Bits shift out LSB-first through `txd`.
4. When the shift register empties, `tx_done` pulses for one cycle → sets TI (`scon[1]`).

---

## Receive path

The receiver detects a start bit (1→0 transition on `rxd`):

1. When `REN=1` and a falling edge is detected on `rxd`, `receive` is set.
2. Three-sample majority voting at bits 7, 8, and 9 of each bit period (`rx_sam[0]`, `rx_sam[1]`, majority of 3 samples) provides noise immunity in modes 1–3.
3. After all bits are received, `rx_done` clears for one cycle and `sbuf_rxd` latches the received byte.
4. RI (`scon[0]`) is set (and RB8 is updated in 9-bit modes).

---

## Interrupt

The UART interrupt fires when `TI | RI`. Software must read SCON to determine which flag caused the interrupt, then clear the appropriate flag.

<script type="WaveDrom">
{
  "signal": [
    { "name": "txd",  "wave": "1.0.========.1.", "data": ["D0","D1","D2","D3","D4","D5","D6","D7"] },
    { "name": "baud", "wave": "p.............." }
  ],
  "head": { "text": "Mode 1 transmit frame: start bit, 8 data bits (LSB first), stop bit" }
}
</script>

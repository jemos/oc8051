# Interrupt Controller

**Source:** `rtl/verilog/oc8051_int.v`

---

## Overview

`oc8051_int` implements the standard 8051 two-level priority interrupt system. It monitors six interrupt sources, arbitrates between them, and outputs an 8-bit ISR vector address to the memory interface. The memory interface then injects a `LCALL <vector>` into the instruction stream.

---

## Interrupt sources

| Source | `int_src` bit | Vector address | Triggering event |
|---|---|---|---|
| External INT0 (`ie0`) | 0 | `0x0003` | Edge or level (TCON.IT0) |
| Timer 0 overflow (`tf0`) | 1 | `0x000B` | TH0:TL0 overflow |
| External INT1 (`ie1`) | 2 | `0x0013` | Edge or level (TCON.IT1) |
| Timer 1 overflow (`tf1`) | 3 | `0x001B` | TH1:TL1 overflow |
| UART (`uart_int`) | 4 | `0x0023` | TI or RI set in SCON |
| Timer 2 (`t2_int`) | 5 | `0x002B` | TF2 or EXF2 set in T2CON |

Sources are internally combined: `int_src = {t2_int, uart_int, tcon_tf1, tcon_ie1, tcon_tf0, tcon_ie0}`.

---

## Priority system

The IP register assigns each source to one of two levels:

```
ip[5:0]:  1 = high priority (level 1),  0 = low priority (level 0)
```

Bit positions in IP match the `int_src` bit order above (bit 0 = INT0, bit 1 = TF0, …).

**Arbitration rules:**

1. A high-priority interrupt can preempt a running low-priority ISR (nesting).
2. A low-priority interrupt can only be taken when no ISR is running.
3. Within the same priority level, fixed priority applies in the order listed above (INT0 > TF0 > INT1 > TF1 > UART > T2).
4. A global enable gate (`ie[7]`, the EA bit) must be set, and the individual source enable bit in IE must be set.

---

## SFR registers

### IE — Interrupt Enable (`0xA8`, bit-addressable)

| Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 |
|---|---|---|---|---|---|---|---|
| EA | — | ET2 | ES | ET1 | EX1 | ET0 | EX0 |

- **EA**: Global interrupt enable. Must be 1 for any interrupt to be accepted.
- **ET2**: Enable Timer 2 interrupt
- **ES**: Enable UART interrupt
- **ET1**: Enable Timer 1 interrupt
- **EX1**: Enable External INT1
- **ET0**: Enable Timer 0 interrupt
- **EX0**: Enable External INT0

### IP — Interrupt Priority (`0xB8`, bit-addressable)

Same bit layout as IE (bits 0–5 map to the same sources). A `1` promotes the source to high priority.

### TCON — Timer/Counter Control (`0x88`, bit-addressable)

| Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 |
|---|---|---|---|---|---|---|---|
| TF1 | TR1 | TF0 | TR0 | IE1 | IT1 | IE0 | IT0 |

- **TF1, TF0**: Timer overflow flags. Set by hardware, cleared when the ISR is acknowledged.
- **TR1, TR0**: Timer run bits (also driven by this module as outputs `tr0`, `tr1` to the TC module).
- **IE1, IE0**: External interrupt flags. Set by hardware on pin event.
- **IT1, IT0**: Interrupt type select. `0` = level triggered, `1` = falling-edge triggered.

---

## Internal nesting state machine

The controller maintains a small stack (`int_dept`, `isrc[]`, `int_lev[]`) to support one level of preemption:

```
int_dept   — current nesting depth (0 = not in ISR, 1 = in one ISR, 2 = nested)
isrc[n]    — which source is being serviced at nesting level n
int_lev[n] — priority level of the ISR at level n
int_proc   — 1 when inside any ISR
```

On interrupt acceptance: `int_dept` increments, `int_vec` is set to the vector address, and `int_ack` pulses for one cycle (used by the memory interface to inject the `LCALL`).

On `RETI`: `int_dept` decrements. When it reaches 0, `int_proc` clears.

---

## External interrupt triggering

The `tcon_ie0` and `tcon_ie1` flag logic implements both edge and level detection:

```verilog
// Edge-triggered (IT0 = 1, tcon_s[0]):
tcon_ie0 ← 1  when falling edge detected (ie0_buff=1, ie0=0)
tcon_ie0 ← 0  on acknowledgement

// Level-triggered (IT0 = 0):
tcon_ie0 ← 1  while ie0 = 0 (low level active)
tcon_ie0 ← 0  when ie0 = 1
```

A one-cycle buffer (`ie0_buff`, `ie1_buff`) synchronizes the external pin to the clock domain and detects the falling edge.

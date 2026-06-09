# Timers

---

## Timer/Counter 0 & 1

**Source:** `rtl/verilog/oc8051_tc.v`  
**Enabled by:** `OC8051_TC01`

### Overview

`oc8051_tc` implements two independent 16-bit timer/counters (Timer 0 and Timer 1). Each can count system clock pulses (timer mode) or falling edges on an external pin (counter mode). Both produce an overflow flag that triggers an interrupt.

### Clock source and prescaler

The system clock is divided by 12 via a 4-bit prescaler in `oc8051_sfr`. The prescaler counts from 0 to 11 and asserts `pres_ow` for one clock cycle on overflow. All timers use `pres_ow` as their count enable in timer mode.

In counter mode, the timer counts falling edges on the `t0` or `t1` external pin (detected by a 1-cycle buffer: `!t_pin & t_pin_buff`).

### TMOD — Timer Mode Register (`0x89`)

| Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 |
|---|---|---|---|---|---|---|---|
| GATE1 | C/T1 | M1₁ | M0₁ | GATE0 | C/T0 | M1₀ | M0₀ |

- **GATE**: When 1, the timer runs only while the corresponding `INTx` pin is high (hardware gate). When 0, the timer runs whenever `TRx=1`.
- **C/T**: `0` = timer (count `pres_ow`), `1` = counter (count falling edges on Tx pin).
- **M1:M0**: Mode select.

### Operating modes

| M1:M0 | Mode | Timer width | Behavior |
|---|---|---|---|
| `00` | 0 | 13-bit | TH[7:0] : TL[4:0] — legacy MCS-48 compatible |
| `01` | 1 | 16-bit | TH:TL count from 0 to 0xFFFF, then overflow |
| `10` | 2 | 8-bit auto-reload | TL counts; on overflow, TL ← TH (TH unchanged) |
| `11` | 3 | Split (T0 only) | TL0 and TH0 become two independent 8-bit timers; T1 is stopped |

Mode 3 is only valid for Timer 0. When Timer 0 is in Mode 3, it borrows the `TR1`/`TF1` mechanism from Timer 1 for the second 8-bit counter (TH0), so Timer 1 loses its run control.

### Run condition

```verilog
tc0_add = tr0 & (!tmod[3] | !ie0) &
          ((!tmod[2] & pres_ow) | (tmod[2] & !t0 & t0_buff));
```

This encodes: timer runs if `TR0=1` AND (GATE=0 OR INT0 pin is high) AND (timer mode with pres_ow OR counter mode with falling edge).

### Overflow flags

**TF0** and **TF1** are set on counter overflow and cleared when the corresponding ISR is acknowledged (`ack` from the interrupt controller with matching `isrc`). They can also be written directly via TCON.

---

## Timer/Counter 2

**Source:** `rtl/verilog/oc8051_tc2.v`  
**Enabled by:** `OC8051_TC2`

### Overview

Timer 2 is a 16-bit timer with three distinct operating modes selectable via T2CON. It also has a dedicated input for external events (`t2ex`) and can supply baud rate clocks to the UART.

### T2CON — Timer 2 Control (`0xC8`, bit-addressable)

| Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 |
|---|---|---|---|---|---|---|---|
| TF2 | EXF2 | RCLK | TCLK | EXEN2 | TR2 | C/T2 | CP/RL2 |

| Field | Description |
|---|---|
| TF2 | Timer 2 overflow flag. NOT auto-cleared; must be cleared in software |
| EXF2 | External flag: set on a falling edge at T2EX when EXEN2=1 |
| RCLK | Route Timer 2 overflow as UART receive baud clock |
| TCLK | Route Timer 2 overflow as UART transmit baud clock |
| EXEN2 | Enable T2EX pin events (capture or reload trigger) |
| TR2 | Timer 2 run bit |
| C/T2 | `0` = timer, `1` = counter (count T2 pin falling edges) |
| CP/RL2 | `0` = auto-reload mode, `1` = capture mode |

!!! warning "TF2 is not auto-cleared"
    Unlike TF0 and TF1, TF2 is not cleared by hardware when the interrupt is taken. The ISR must explicitly clear it with `CLR TF2`.

### Operating modes

#### Auto-reload mode (`CP/RL2 = 0`, `RCLK=0`, `TCLK=0`)

TH2:TL2 counts up. On overflow:
- TH2:TL2 ← RCAP2H:RCAP2L (the capture/reload registers)
- TF2 is set
- If EXEN2=1 and a falling edge on T2EX also occurred simultaneously: same reload, EXF2 is set

This is the mode to use for generating periodic interrupts or baud rates.

#### Capture mode (`CP/RL2 = 1`)

TH2:TL2 counts freely. On a falling edge at T2EX (when EXEN2=1):
- RCAP2H:RCAP2L ← TH2:TL2 (snapshot)
- EXF2 is set

Useful for timestamping external events.

#### Baud rate generator mode (`RCLK=1` or `TCLK=1`)

TH2:TL2 counts up from RCAP2H:RCAP2L. On overflow:
- TH2:TL2 ← RCAP2H:RCAP2L (auto-reload)
- `brate2` pulses for one clock — this is the baud source fed to the UART

TF2 is not set in this mode. `RCLK` and `TCLK` can be set independently so Timer 2 drives only the receive, only the transmit, or both baud rate clocks.

**Baud rate formula:**

```
Baud = fosc / (32 × (65536 − RCAP2H:RCAP2L))
```

RCAP2H:RCAP2L = 65536 − fosc / (32 × Baud)

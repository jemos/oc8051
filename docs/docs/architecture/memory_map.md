# Memory Map

The 8051 has three separate address spaces. They are independent: the same address value means a different physical location depending on which space is being accessed.

---

## Program memory (code space) — 16-bit, 64 KB

```
0x0000 – 0xFFFF   Program memory
         0x0000   Reset vector — execution starts here
         0x0003   External interrupt 0 (INT0) ISR
         0x000B   Timer/Counter 0 overflow ISR
         0x0013   External interrupt 1 (INT1) ISR
         0x001B   Timer/Counter 1 overflow ISR
         0x0023   UART (serial) ISR
         0x002B   Timer/Counter 2 overflow/capture ISR
```

Fetched via the `wbi_*` Wishbone bus (or from internal ROM when `OC8051_ROM` is defined and `ea_in` is high). The bus returns **32 bits per transaction**, so each fetch covers up to four consecutive bytes. The `oc8051_memory_interface` module unpacks the individual opcode bytes.

---

## Internal data memory — 8-bit address, 256 bytes

The 256-byte address space is split at 0x80:

```
0x00 – 0x7F   Lower 128 bytes — general-purpose RAM
    0x00–0x1F     Register banks (see below)
    0x20–0x2F     Bit-addressable area (bits 0x00–0x7F)
    0x30–0x7F     General-purpose stack / scratch RAM

0x80 – 0xFF   Upper 128 bytes — Special Function Registers (SFR)
              Only specific addresses are implemented;
              reads from unimplemented addresses return 0x00
```

Access to the upper half (`addr[7]=1`) goes to `oc8051_sfr`; access to the lower half goes to `oc8051_ram_top`. Indirect addressing (`@Ri`) always accesses the RAM array regardless of address, so 0x80–0xFF can be used as general-purpose RAM when accessed indirectly.

### Register banks

The 8051 has **four complete copies of R0–R7**, all stored in physical RAM at 0x00–0x1F. At any moment, only one bank is *active* — instructions that reference R0 through R7 transparently address whichever bank is currently selected.

| PSW.RS1 | PSW.RS0 | Active bank | R0–R7 physical addresses |
|---|---|---|---|
| 0 | 0 | Bank 0 (reset default) | 0x00–0x07 |
| 0 | 1 | Bank 1 | 0x08–0x0F |
| 1 | 0 | Bank 2 | 0x10–0x17 |
| 1 | 1 | Bank 3 | 0x18–0x1F |

To switch banks, write the appropriate value to PSW (or use `MOV PSW, #imm`). The previous bank's data remains in RAM untouched.

**Why this matters for interrupts:** a common ISR pattern switches to a different register bank on entry (`MOV PSW, #0x08` selects Bank 1) instead of pushing R0–R7 onto the stack. The ISR uses its own R0–R7 freely; on return, restoring PSW switches back to the main-code bank instantly. This saves 8 PUSH/POP instructions per interrupt.

---

## SFR address map (0x80 – 0xFF)

Addresses marked **B** are bit-addressable (the upper half of the SFR space at even-decade boundaries: 0x80, 0x88, 0x90, …).

| Address | Symbol | Description | Optional |
|---|---|---|---|
| `0x80` | P0 | Port 0 latch | `OC8051_PORT0` |
| `0x81` | SP | Stack Pointer | |
| `0x82` | DPL | Data Pointer low byte | |
| `0x83` | DPH | Data Pointer high byte | |
| `0x87` | PCON | Power Control (SMOD baud-rate doubler) | `OC8051_UART` |
| `0x88` **B** | TCON | Timer/Counter Control | |
| `0x89` | TMOD | Timer/Counter Mode | `OC8051_TC01` |
| `0x8A` | TL0 | Timer 0 low byte | `OC8051_TC01` |
| `0x8B` | TL1 | Timer 1 low byte | `OC8051_TC01` |
| `0x8C` | TH0 | Timer 0 high byte | `OC8051_TC01` |
| `0x8D` | TH1 | Timer 1 high byte | `OC8051_TC01` |
| `0x90` **B** | P1 | Port 1 latch | `OC8051_PORT1` |
| `0x98` **B** | SCON | Serial Control | `OC8051_UART` |
| `0x99` | SBUF | Serial Data Buffer | `OC8051_UART` |
| `0xA0` **B** | P2 | Port 2 latch | `OC8051_PORT2` |
| `0xA8` **B** | IE | Interrupt Enable | |
| `0xB0` **B** | P3 | Port 3 latch | `OC8051_PORT3` |
| `0xB8` **B** | IP | Interrupt Priority | |
| `0xC8` **B** | T2CON | Timer 2 Control | `OC8051_TC2` |
| `0xCA` | RCAP2L | Timer 2 capture/reload low | `OC8051_TC2` |
| `0xCB` | RCAP2H | Timer 2 capture/reload high | `OC8051_TC2` |
| `0xCC` | TL2 | Timer 2 low byte | `OC8051_TC2` |
| `0xCD` | TH2 | Timer 2 high byte | `OC8051_TC2` |
| `0xD0` **B** | PSW | Program Status Word | |
| `0xE0` **B** | ACC | Accumulator | |
| `0xF0` **B** | B | B register | |

### PSW bit layout

| Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 |
|---|---|---|---|---|---|---|---|
| CY | AC | F0 | RS1 | RS0 | OV | — | P |

- **CY**: Carry flag (also used as the 1-bit accumulator for bit instructions)
- **AC**: Auxiliary carry (bit 3 → 4 carry, used by `DA A`)
- **OV**: Overflow (set by ADD, ADDC, SUBB, MUL, DIV)
- **RS1:RS0**: Active register bank select
- **P**: Parity of ACC (auto-updated each cycle)

---

## External data memory — 16-bit, 64 KB

```
0x0000 – 0xFFFF   External data RAM
```

Accessed only by `MOVX` instructions via the `wbd_*` Wishbone bus. The address comes from `@DPTR` (full 16 bits) or `@Ri` (8-bit Ri value; P2 is placed on the upper address byte by external glue logic — the OC8051 itself only drives 16-bit `wbd_adr_o`).

This space is entirely separate from program memory. You cannot execute from it.

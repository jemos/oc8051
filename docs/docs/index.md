# OC8051 IP Core — Internals Reference

This document explains how the **OC8051** synthesizable microcontroller core works internally. It is written for an EECS reader who has taken a computer organization course and is comfortable reading Verilog, but has not studied 8051 architecture before.

The core is a clean-room RTL implementation of the Intel MCS-51 (8051) instruction set, originally developed by Simon Teran at OpenCores (~2000–2003). This fork focuses on study: improved formatting, added comments, and this documentation.

---

## What is the 8051?

The Intel 8051 (1980) is an 8-bit CISC microcontroller. Its instruction set has 255 opcodes; most instructions are 1–3 bytes wide and complete in 1–3 machine cycles. Key programmer-visible resources:

| Resource | Size | Notes |
|---|---|---|
| Accumulator (A/ACC) | 8-bit | Primary ALU operand |
| B register | 8-bit | Secondary operand for MUL/DIV |
| Program Counter (PC) | 16-bit | Points to next instruction byte |
| Data Pointer (DPTR) | 16-bit | Base address for external data/code accesses |
| Stack Pointer (SP) | 8-bit | Points into internal RAM; grows upward |
| Register banks R0–R7 | 8-bit each | 4 banks selectable via PSW |
| Program Status Word (PSW) | 8-bit | CY, AC, OV flags + bank select |
| Internal RAM | 256 bytes | Lower 128: GP + register banks; upper 128: SFR space |
| SFR space | 128 addresses | Peripheral registers at 0x80–0xFF |

---

## How to read this documentation

Start with **Architecture → Overview** for the block diagram and bus interfaces, then **Architecture → Pipeline** to understand how instructions move through the datapath. After that, the **Modules** section covers each RTL module in depth.

---

## Repository layout

| Path | Contents |
|---|---|
| `rtl/verilog/` | All synthesizable RTL (31 modules) |
| `bench/verilog/` | Testbench |
| `sim/rtl_sim/run/` | NC-Verilog simulation scripts |
| `asm/` | Test programs (C and assembly) |
| `doc/pdf/` | Original design specification |

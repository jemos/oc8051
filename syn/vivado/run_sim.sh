#!/bin/bash
# Functional simulation of OC8051 SEA board design using Vivado xsim
# Run from the syn/vivado/ directory:
#   cd syn/vivado && bash run_sim.sh
#
# Output: UART characters printed to console + tb_oc8051_sea.vcd waveform

set -e
VIVADO_DIR="/opt/xilinx/Vivado/2022.2"
source "$VIVADO_DIR/settings64.sh"

RTL="../../rtl/verilog"
SIM="."
WORK="xsim_work"

mkdir -p "$WORK"

echo "=== Compiling RTL sources ==="
xvlog -i "$RTL" -work work \
    "$RTL/oc8051_defines.v" \
    "$RTL/oc8051_acc.v" \
    "$RTL/oc8051_alu_src_sel.v" \
    "$RTL/oc8051_alu.v" \
    "$RTL/oc8051_b_register.v" \
    "$RTL/oc8051_cache_ram.v" \
    "$RTL/oc8051_comp.v" \
    "$RTL/oc8051_cy_select.v" \
    "$RTL/oc8051_decoder.v" \
    "$RTL/oc8051_divide.v" \
    "$RTL/oc8051_dptr.v" \
    "$RTL/oc8051_icache.v" \
    "$RTL/oc8051_indi_addr.v" \
    "$RTL/oc8051_int.v" \
    "$RTL/oc8051_memory_interface.v" \
    "$RTL/oc8051_multiply.v" \
    "$RTL/oc8051_ports.v" \
    "$RTL/oc8051_psw.v" \
    "$RTL/oc8051_ram_256x8_two_bist.v" \
    "$RTL/oc8051_ram_64x32_dual_bist.v" \
    "$RTL/oc8051_ram_top.v" \
    "$RTL/oc8051_sfr.v" \
    "$RTL/oc8051_sp.v" \
    "$RTL/oc8051_tc2.v" \
    "$RTL/oc8051_tc.v" \
    "$RTL/oc8051_top.v" \
    "$RTL/oc8051_uart.v" \
    "$RTL/oc8051_wb_iinterface.v" \
    "$SIM/generic_dpram.v" \
    "$SIM/oc8051_wb_rom.v" \
    "$SIM/oc8051_wb_ram.v" \
    "$SIM/tb_oc8051_sea.v" \
    2>&1 | tee "$WORK/xvlog.log"

echo "=== Elaborating ==="
xelab -i "$RTL" --debug typical work.tb_oc8051_sea \
    -s tb_oc8051_sea_snap \
    2>&1 | tee "$WORK/xelab.log"

echo "=== Simulating ==="
xsim tb_oc8051_sea_snap --runall \
    2>&1 | tee "$WORK/xsim.log"

echo ""
echo "=== Done ==="
echo "Waveform: $SIM/tb_oc8051_sea.vcd"
echo "Open with: gtkwave tb_oc8051_sea.vcd"

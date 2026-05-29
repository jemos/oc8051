# Constraints for OC8051 on Spartan Edge Accelerator Board
# FPGA: Xilinx Spartan-7 XC7S15-1FTGB196C

# ─── Primary clock (100 MHz oscillator) ──────────────────────────────────────
set_property PACKAGE_PIN H4          [get_ports sys_clk]
set_property IOSTANDARD  LVCMOS33    [get_ports sys_clk]
create_clock -period 10.000 -name sys_clk [get_ports sys_clk]

# Derived 50 MHz CPU clock through PLLE2 is auto-derived by Vivado from the PLL.

# ─── Reset (active-low push button) ──────────────────────────────────────────
set_property PACKAGE_PIN K4          [get_ports sys_rst_n]
set_property IOSTANDARD  LVCMOS33    [get_ports sys_rst_n]
set_false_path -from [get_ports sys_rst_n]

# ─── UART ─────────────────────────────────────────────────────────────────────
set_property PACKAGE_PIN M14         [get_ports uart_rxd]
set_property IOSTANDARD  LVCMOS33    [get_ports uart_rxd]

set_property PACKAGE_PIN N14         [get_ports uart_txd]
set_property IOSTANDARD  LVCMOS33    [get_ports uart_txd]

# UART is asynchronous – no timing relationship to sys_clk
set_false_path -from [get_ports uart_rxd]
set_false_path -to   [get_ports uart_txd]

// Top-level wrapper for OC8051 on the Spartan Edge Accelerator Board
// Target : Xilinx Spartan-7 XC7S15-1FTGB196C
// Clock  : 100 MHz in (H4) → 50 MHz CPU clock via PLLE2
// Reset  : active-low button on pin K4
// UART   : RX=M14, TX=N14

`include "oc8051_defines.v"

module oc8051_sea_top (
    input  wire sys_clk,    // 100 MHz system clock
    input  wire sys_rst_n,  // Active-low reset
    input  wire uart_rxd,   // UART receive (from host)
    output wire uart_txd    // UART transmit (to host)
);

    // ─── PLL: 100 MHz → 50 MHz ───────────────────────────────────────────
    wire clk_50, clk_fb, pll_locked;

    PLLE2_BASE #(
        .CLKIN1_PERIOD  (10.0),  // 100 MHz input
        .CLKFBOUT_MULT  (10),    // VCO = 1000 MHz
        .CLKOUT0_DIVIDE (20),    // 1000/20 = 50 MHz
        .DIVCLK_DIVIDE  (1),
        .CLKOUT0_PHASE  (0.0)
    ) pll (
        .CLKIN1   (sys_clk),
        .CLKFBIN  (clk_fb),
        .CLKFBOUT (clk_fb),
        .CLKOUT0  (clk_50),
        .LOCKED   (pll_locked),
        .PWRDWN   (1'b0),
        .RST      (1'b0)
    );

    wire cpu_clk;
    BUFG bufg_cpu (.I(clk_50), .O(cpu_clk));

    // oc8051_top expects active-high reset; hold in reset until PLL locks
    wire rst = ~sys_rst_n | ~pll_locked;

    // Instruction ROM – Wishbone (32-bit data)
    wire [15:0] wbi_adr;
    wire [31:0] wbi_dat;
    wire        wbi_stb, wbi_ack, wbi_cyc;

    // External data RAM – Wishbone (8-bit data)
    wire [15:0] wbd_adr;
    wire [7:0]  wbd_dat_o, wbd_dat_i;
    wire        wbd_we, wbd_stb, wbd_ack, wbd_cyc;

    oc8051_top cpu (
        .wb_rst_i   (rst),
        .wb_clk_i   (cpu_clk),
        // instruction ROM (Wishbone)
        .wbi_adr_o  (wbi_adr),
        .wbi_dat_i  (wbi_dat),
        .wbi_stb_o  (wbi_stb),
        .wbi_ack_i  (wbi_ack),
        .wbi_cyc_o  (wbi_cyc),
        .wbi_err_i  (1'b0),
        // external data RAM (Wishbone)
        .wbd_dat_i  (wbd_dat_i),
        .wbd_dat_o  (wbd_dat_o),
        .wbd_adr_o  (wbd_adr),
        .wbd_we_o   (wbd_we),
        .wbd_ack_i  (wbd_ack),
        .wbd_stb_o  (wbd_stb),
        .wbd_cyc_o  (wbd_cyc),
        .wbd_err_i  (1'b0),
        // interrupts (unused)
        .int0_i     (1'b0),
        .int1_i     (1'b0),
        // I/O ports (floating inputs, outputs ignored)
        .p0_i       (8'hFF),
        .p0_o       (),
        .p1_i       (8'hFF),
        .p1_o       (),
        .p2_i       (8'hFF),
        .p2_o       (),
        .p3_i       (8'hFF),
        .p3_o       (),
        // UART
        .rxd_i      (uart_rxd),
        .txd_o      (uart_txd),
        // timer/counter inputs (unused)
        .t0_i       (1'b0),
        .t1_i       (1'b0),
        .t2_i       (1'b0),
        .t2ex_i     (1'b0),
        // EA=0: always fetch from external (Wishbone) ROM
        .ea_in      (1'b0)
    );

    // 4 KB instruction ROM (Wishbone, 32-bit bus)
    oc8051_wb_rom rom (
        .clk   (cpu_clk),
        .rst   (rst),
        .adr_i (wbi_adr),
        .dat_o (wbi_dat),
        .stb_i (wbi_stb),
        .cyc_i (wbi_cyc),
        .ack_o (wbi_ack)
    );

    // 512-byte external data RAM (Wishbone, 8-bit bus, for MOVX)
    oc8051_wb_ram ram (
        .clk   (cpu_clk),
        .rst   (rst),
        .adr_i (wbd_adr),
        .dat_i (wbd_dat_o),
        .dat_o (wbd_dat_i),
        .we_i  (wbd_we),
        .stb_i (wbd_stb),
        .cyc_i (wbd_cyc),
        .ack_o (wbd_ack)
    );

endmodule

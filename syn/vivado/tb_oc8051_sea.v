// Functional simulation testbench for OC8051 SEA board design
// Instantiates oc8051_top directly (no PLL) with a 50 MHz clock.
// Loads program.hex into the ROM and monitors UART TX output.
//
// Three OC8051 IP issues have to be worked around for this to run:
//   1. Use TH1 != 0xFF (Timer 1 Mode 2 sticks tf1 high when TH1=0xFF;
//      the UART then never sees a rising edge to shift bits).
//   2. ram_64x32_dual_bist port widths must be 32-bit (the IP declares
//      them 8-bit which silently truncates the icache data path).
//   3. The instruction ROM must drive dat_o combinationally — a clocked
//      dat_o lags by one fetch and desyncs the idat_cur sliding window.
//
// Baud rate (SMOD=0, TH1=0xFE): bit period = 16 × 48 × 20 ns = 15,360 ns.

`timescale 1ns/1ps
`include "oc8051_defines.v"

module tb_oc8051_sea;

// ─── Clock & reset ────────────────────────────────────────────────────────
localparam CLK_PERIOD = 20;   // 50 MHz
localparam RST_CYCLES = 20;
localparam SIM_MS     = 10;   // stop after 10 ms

reg clk = 0;
reg rst = 1;
always #(CLK_PERIOD/2) clk = ~clk;

initial begin
    rst = 1;
    repeat(RST_CYCLES) @(posedge clk);
    rst = 0;
end

// ─── Wishbone instruction bus ─────────────────────────────────────────────
wire [15:0] wbi_adr;
wire [31:0] wbi_dat;
wire        wbi_stb, wbi_ack, wbi_cyc;

// ─── Wishbone data bus ────────────────────────────────────────────────────
wire [15:0] wbd_adr;
wire [7:0]  wbd_dat_cpu, wbd_dat_ram;
wire        wbd_we, wbd_stb, wbd_ack, wbd_cyc;

// ─── UART ─────────────────────────────────────────────────────────────────
wire uart_txd;
reg  uart_rxd = 1'b1;

// ─── DUT: OC8051 CPU core ─────────────────────────────────────────────────
oc8051_top cpu (
    .wb_rst_i  (rst),
    .wb_clk_i  (clk),
    .wbi_adr_o (wbi_adr), .wbi_dat_i (wbi_dat),
    .wbi_stb_o (wbi_stb), .wbi_ack_i (wbi_ack),
    .wbi_cyc_o (wbi_cyc), .wbi_err_i (1'b0),
    .wbd_dat_i (wbd_dat_ram), .wbd_dat_o (wbd_dat_cpu),
    .wbd_adr_o (wbd_adr),    .wbd_we_o  (wbd_we),
    .wbd_ack_i (wbd_ack),    .wbd_stb_o (wbd_stb),
    .wbd_cyc_o (wbd_cyc),    .wbd_err_i (1'b0),
    .int0_i    (1'b0), .int1_i (1'b0),
    .p0_i(8'hFF), .p0_o(), .p1_i(8'hFF), .p1_o(),
    .p2_i(8'hFF), .p2_o(), .p3_i(8'hFF), .p3_o(),
    .rxd_i     (uart_rxd), .txd_o (uart_txd),
    .t0_i(1'b0), .t1_i(1'b0), .t2_i(1'b0), .t2ex_i(1'b0),
    .ea_in     (1'b0)
);

// ─── Instruction ROM (loads program.hex) ──────────────────────────────────
oc8051_wb_rom rom (
    .clk(clk), .rst(rst),
    .adr_i(wbi_adr), .dat_o(wbi_dat),
    .stb_i(wbi_stb), .cyc_i(wbi_cyc), .ack_o(wbi_ack)
);

// ─── External data RAM ────────────────────────────────────────────────────
oc8051_wb_ram ram (
    .clk(clk), .rst(rst),
    .adr_i(wbd_adr), .dat_i(wbd_dat_cpu), .dat_o(wbd_dat_ram),
    .we_i(wbd_we), .stb_i(wbd_stb), .cyc_i(wbd_cyc), .ack_o(wbd_ack)
);

// ─── UART RX monitor ─────────────────────────────────────────────────────
// SMOD=0, TH1=0xFE → tf1 rising edge every 24 clk, shift_tr every 48 clk,
// bit period = 16 × 48 × 20 ns = 15,360 ns (~65,104 baud).
localparam BAUD_NS      = 15360;
localparam HALF_BAUD_NS = BAUD_NS / 2;

reg [7:0]  rxbyte;
integer    rxbit;
integer    char_cnt = 0;

always @(negedge uart_txd) begin : uart_monitor
    // Possible start bit — confirm after half period
    #(HALF_BAUD_NS);
    if (uart_txd == 1'b0) begin
        rxbyte = 8'h00;
        for (rxbit = 0; rxbit < 8; rxbit = rxbit + 1) begin
            #(BAUD_NS);
            rxbyte[rxbit] = uart_txd;   // LSB first
        end
        #(BAUD_NS); // stop bit
        char_cnt = char_cnt + 1;
        if (rxbyte == 8'h0A)
            $display("[UART]"); // newline — end of message
        else if (rxbyte >= 8'h20 && rxbyte < 8'h7F)
            $write("%s", rxbyte);
        else
            $write("[0x%02X]", rxbyte);
        $fflush();
    end
end

// ─── Stats: count SBUF writes, tx_done events, shift_tr edges ────────────
integer sbuf_writes = 0;
integer tx_done_events = 0;
integer shift_tr_events = 0;
wire    dbg_wr_sbuf  = tb_oc8051_sea.cpu.oc8051_sfr1.oc8051_uatr1.wr_sbuf;
wire    dbg_tx_done  = tb_oc8051_sea.cpu.oc8051_sfr1.oc8051_uatr1.tx_done;
wire    dbg_shift_tr = tb_oc8051_sea.cpu.oc8051_sfr1.oc8051_uatr1.shift_tr;
reg     dbg_tx_done_buf  = 0;
reg     dbg_shift_tr_buf = 0;
always @(posedge clk) begin
    if (dbg_wr_sbuf)                              sbuf_writes     <= sbuf_writes + 1;
    if (dbg_tx_done  && !dbg_tx_done_buf)         tx_done_events  <= tx_done_events + 1;
    if (dbg_shift_tr && !dbg_shift_tr_buf)        shift_tr_events <= shift_tr_events + 1;
    dbg_tx_done_buf  <= dbg_tx_done;
    dbg_shift_tr_buf <= dbg_shift_tr;
end

// ─── Waveform dump & timeout ──────────────────────────────────────────────
initial begin
    $dumpfile("tb_oc8051_sea.vcd");
    $dumpvars(0, tb_oc8051_sea);
    #(SIM_MS * 1_000_000);
    $display("\nSim done: %0d ms, %0d chars received.", SIM_MS, char_cnt);
    $display("[DBG] sbuf_writes=%0d tx_done_events=%0d shift_tr_events=%0d",
             sbuf_writes, tx_done_events, shift_tr_events);
    $finish;
end

endmodule

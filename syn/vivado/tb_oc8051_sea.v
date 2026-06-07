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

// ─── UART RX monitor (clk-synchronous FSM) ───────────────────────────────
// SMOD=0, TH1=0xFE → tf1 rising edge every 24 clk, shift_tr every 48 clk,
// bit shift every 16 × 48 = 768 clk → bit period 15,360 ns @ 50 MHz.
//
// The previous @(negedge uart_txd) + #delay decoder dropped/garbled bytes:
// any TXD transition that fell inside the 9.5-bit body window (either
// intra-byte 1→0 data transitions or a fast-CPU start bit) could re-trigger
// (or be lost by) the always block and clobber rxbyte/rxbit. Replacing it
// with a clk-synchronous FSM eliminates re-entrance and lets us sample
// every bit relative to the same reference edge.
localparam integer BAUD_CLKS      = 16 * 48;        // 768
localparam integer HALF_BAUD_CLKS = BAUD_CLKS / 2;  // 384

localparam UART_IDLE  = 3'd0;
localparam UART_START = 3'd1;
localparam UART_DATA  = 3'd2;
localparam UART_STOP  = 3'd3;

reg [2:0]  uart_state    = UART_IDLE;
reg [9:0]  uart_timer    = 0;
reg [2:0]  uart_bit_idx  = 0;
reg [7:0]  uart_rx_byte  = 8'h00;

integer    char_cnt        = 0;
integer    starts_detected = 0;
integer    framing_errors  = 0;

reg uart_txd_q = 1'b1;

always @(posedge clk) begin
    uart_txd_q <= uart_txd;

    case (uart_state)
        UART_IDLE: begin
            // Rising→falling on TXD: candidate start bit.
            if (uart_txd_q && !uart_txd) begin
                starts_detected <= starts_detected + 1;
                uart_state      <= UART_START;
                uart_timer      <= 10'd1;
            end
        end

        UART_START: begin
            // Sample mid-start-bit (HALF_BAUD_CLKS after the falling edge).
            if (uart_timer == HALF_BAUD_CLKS - 1) begin
                if (uart_txd == 1'b0) begin
                    uart_state   <= UART_DATA;
                    uart_timer   <= 10'd0;
                    uart_bit_idx <= 3'd0;
                end else begin
                    // Glitch — not a real start bit.
                    framing_errors <= framing_errors + 1;
                    uart_state     <= UART_IDLE;
                end
            end else uart_timer <= uart_timer + 10'd1;
        end

        UART_DATA: begin
            // Sample data bit BAUD_CLKS clocks after mid-start-bit (and
            // BAUD_CLKS apart thereafter) — i.e. mid-data-bit.
            if (uart_timer == BAUD_CLKS - 1) begin
                uart_rx_byte[uart_bit_idx] <= uart_txd;
                uart_timer <= 10'd0;
                if (uart_bit_idx == 3'd7) uart_state <= UART_STOP;
                else                      uart_bit_idx <= uart_bit_idx + 3'd1;
            end else uart_timer <= uart_timer + 10'd1;
        end

        UART_STOP: begin
            // Sample mid-stop-bit, then print and rearm.
            if (uart_timer == BAUD_CLKS - 1) begin
                char_cnt <= char_cnt + 1;
                if (uart_txd != 1'b1) framing_errors <= framing_errors + 1;
                if (uart_rx_byte == 8'h0A)
                    $display("[UART]");
                else if (uart_rx_byte >= 8'h20 && uart_rx_byte < 8'h7F)
                    $write("%s", uart_rx_byte);
                else
                    $write("[0x%02X]", uart_rx_byte);
                $fflush();
                uart_state <= UART_IDLE;
                uart_timer <= 10'd0;
            end else uart_timer <= uart_timer + 10'd1;
        end

        default: uart_state <= UART_IDLE;
    endcase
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

// ─── JNB investigation trace (PLAN.md step 1) ────────────────────────────
// Capture the signals each candidate root cause would touch, starting from
// the first JNB that reaches state=10 and continuing for JNB_TRACE_CYCLES
// posedges. The first two JNB executions are within that window — first
// should branch (TI=0 → pc_wr=1), second is the one that wrongly falls
// through. Each row tags which JNB execution it belongs to so the two are
// easy to compare side by side.
localparam JNB_OPCODE       = 8'h30;
localparam JNB_TRACE_CYCLES = 400;

reg        jnb_trace_armed   = 0;
reg        jnb_trace_active  = 0;
integer    jnb_trace_left    = 0;
integer    jnb_exec_count    = 0;     // number of state=10 cycles we've entered with op=JNB
reg [1:0]  prev_state        = 2'b11;
reg [7:0]  prev_op_cur       = 8'h00;

wire [1:0] dec_state    = tb_oc8051_sea.cpu.oc8051_decoder1.state;
wire [7:0] dec_op_cur   = tb_oc8051_sea.cpu.oc8051_decoder1.op_cur;
wire [1:0] dec_comp_sel = tb_oc8051_sea.cpu.oc8051_decoder1.comp_sel;
wire       dec_bit_addr = tb_oc8051_sea.cpu.oc8051_decoder1.bit_addr;
wire       dec_pc_wr    = tb_oc8051_sea.cpu.oc8051_decoder1.pc_wr;
wire       dec_eq       = tb_oc8051_sea.cpu.oc8051_decoder1.eq;
wire [7:0] sfr_adr0     = tb_oc8051_sea.cpu.oc8051_sfr1.adr0;
wire       sfr_bit_out  = tb_oc8051_sea.cpu.oc8051_sfr1.bit_out;
wire       sfr_compwait = tb_oc8051_sea.cpu.oc8051_sfr1.comp_wait;
wire       sfr_waitdata = tb_oc8051_sea.cpu.oc8051_sfr1.wait_data;
wire [7:0] sfr_scon     = tb_oc8051_sea.cpu.oc8051_sfr1.oc8051_uatr1.scon;
wire       mi_pc_wr_r2  = tb_oc8051_sea.cpu.oc8051_memory_interface1.pc_wr_r2;
wire [15:0] mi_pc       = tb_oc8051_sea.cpu.oc8051_memory_interface1.pc;
wire [15:0] mi_pc_buf   = tb_oc8051_sea.cpu.oc8051_memory_interface1.pc_buf;
wire [2:0]  mi_op_pos   = tb_oc8051_sea.cpu.oc8051_memory_interface1.op_pos;
wire [31:0] mi_idat_cur = tb_oc8051_sea.cpu.oc8051_memory_interface1.idat_cur;
wire [31:0] mi_idat_old = tb_oc8051_sea.cpu.oc8051_memory_interface1.idat_old;
wire        mi_iack     = tb_oc8051_sea.cpu.oc8051_memory_interface1.iack_i;
wire [15:0] tb_wbi_adr  = wbi_adr;

always @(posedge clk) begin
    // Arm on first time we see (state=10 AND op_cur=JNB) — i.e. first JNB
    // hitting its pc_wr-eval cycle.
    if (!jnb_trace_armed &&
        dec_state == 2'b10 && dec_op_cur == JNB_OPCODE) begin
        jnb_trace_armed  <= 1'b1;
        jnb_trace_active <= 1'b1;
        jnb_trace_left   <= JNB_TRACE_CYCLES;
        $display("[J] === JNB trace start ===");
        $display("[J] cols: jnb# st op  csel ba pcwr eq | adr0 bo cw wd scon | pcwr2 pc pcbuf opp adr ia idat_cur idat_old");
    end

    if (jnb_trace_active) begin
        // Count distinct JNB state=10 entries — rising edge of (state==10 & op==JNB)
        if (dec_state == 2'b10 && dec_op_cur == JNB_OPCODE &&
            !(prev_state == 2'b10 && prev_op_cur == JNB_OPCODE))
            jnb_exec_count <= jnb_exec_count + 1;

        $display("[J] %0d %b %02h  %b   %b  %b   %b  | %02h  %b  %b  %b  %02h  | %b  %04h %04h %0d %04h %b %08h %08h",
            (dec_state == 2'b10 && dec_op_cur == JNB_OPCODE &&
             !(prev_state == 2'b10 && prev_op_cur == JNB_OPCODE))
                ? jnb_exec_count + 1 : jnb_exec_count,
            dec_state, dec_op_cur, dec_comp_sel, dec_bit_addr,
            dec_pc_wr, dec_eq,
            sfr_adr0, sfr_bit_out, sfr_compwait, sfr_waitdata, sfr_scon,
            mi_pc_wr_r2, mi_pc, mi_pc_buf, mi_op_pos,
            tb_wbi_adr, mi_iack, mi_idat_cur, mi_idat_old);

        prev_state  <= dec_state;
        prev_op_cur <= dec_op_cur;

        jnb_trace_left <= jnb_trace_left - 1;
        if (jnb_trace_left <= 1) begin
            jnb_trace_active <= 1'b0;
            $display("[J] === JNB trace end (%0d JNB executions seen) ===", jnb_exec_count);
        end
    end
end

// ─── Waveform dump & timeout ──────────────────────────────────────────────
initial begin
    $dumpfile("tb_oc8051_sea.vcd");
    $dumpvars(0, tb_oc8051_sea);
    #(SIM_MS * 1_000_000);
    $display("\nSim done: %0d ms, %0d chars received.", SIM_MS, char_cnt);
    $display("[DBG] sbuf_writes=%0d tx_done_events=%0d shift_tr_events=%0d",
             sbuf_writes, tx_done_events, shift_tr_events);
    $display("[DBG] uart starts_detected=%0d framing_errors=%0d",
             starts_detected, framing_errors);
    $finish;
end

endmodule

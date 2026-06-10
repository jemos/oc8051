// Wishbone instruction ROM for OC8051
// 4 KB = 1024 x 32-bit words, byte-addressable for non-aligned fetches.
// Data layout: dat_o[7:0]  = byte at adr_i
//              dat_o[15:8] = byte at adr_i+1
//              dat_o[23:16]= byte at adr_i+2
//              dat_o[31:24]= byte at adr_i+3
//
// OC8051_WB (no icache) sends arbitrary byte addresses on adr_i — pc_buf can
// be set to any value by SJMP/JNB targets — so the ROM must return the 4 bytes
// starting at adr_i regardless of alignment. We read two adjacent 32-bit words
// and shift the right byte slice out.
//
// Pre-load a program by placing a 32-bit hex file named "program.hex"
// in the Vivado project directory (one 32-bit word per line, little-endian).
// Without that file the ROM defaults to all NOP (0x00) instructions.

module oc8051_wb_rom (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] adr_i,  // byte address
    output reg  [31:0] dat_o,
    input  wire        stb_i,
    input  wire        cyc_i,
    output reg         ack_o
);

    (* rom_style = "block" *) reg [31:0] mem [0:1023];

    integer i;
    initial begin
        for (i = 0; i < 1024; i = i + 1)
            mem[i] = 32'h00000000;  // NOP fill (safe default)
        $readmemh("program.hex", mem);
    end

    wire [9:0] base  = adr_i[11:2];
    wire [1:0] shift = adr_i[1:0];
    wire [31:0] w0   = mem[base];
    wire [31:0] w1   = mem[base + 10'd1];

    // Combinational data path: dat_o follows adr_i in the same cycle.
    // The OC8051 memory_interface samples idat_i at the same posedge it
    // schedules the new adr_o, expecting "current cycle data" — a registered
    // dat_o would lag by one fetch and cause the idat_cur sliding window to
    // skip fetches.  Ack is still registered so it lines up with idat_cur
    // update gating.
    always @(*) begin
        case (shift)
            2'b00: dat_o = w0;
            2'b01: dat_o = {w1[7:0],  w0[31:8]};
            2'b10: dat_o = {w1[15:0], w0[31:16]};
            2'b11: dat_o = {w1[23:0], w0[31:24]};
        endcase
    end

    always @(posedge clk) begin
        if (rst)
            ack_o <= #1 1'b0;
        else if (stb_i && cyc_i)
            ack_o <= #1 1'b1;
        else
            ack_o <= #1 1'b0;
    end

endmodule

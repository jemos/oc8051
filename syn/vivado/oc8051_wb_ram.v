// Wishbone external data RAM for OC8051 (MOVX target)
// 512 bytes, 8-bit data bus
// One-cycle registered Wishbone response

module oc8051_wb_ram (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] adr_i,  // byte address (lower 9 bits used)
    input  wire [7:0]  dat_i,
    output reg  [7:0]  dat_o,
    input  wire        we_i,
    input  wire        stb_i,
    input  wire        cyc_i,
    output reg         ack_o
);

    (* ram_style = "block" *) reg [7:0] mem [0:511];

    always @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
            dat_o <= 8'h0;
        end else begin
            ack_o <= 1'b0;
            if (stb_i && cyc_i && !ack_o) begin
                if (we_i)
                    mem[adr_i[8:0]] <= dat_i;
                dat_o <= mem[adr_i[8:0]];
                ack_o <= 1'b1;
            end
        end
    end

endmodule

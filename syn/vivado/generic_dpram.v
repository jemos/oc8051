// Generic dual-port synchronous RAM
// Used by oc8051_ram_256x8_two_bist and oc8051_ram_64x32_dual_bist
// Parameters: aw = address width, dw = data width
// Vivado infers this as block RAM when dimensions are large enough.

module generic_dpram (
    // Read port
    rclk, rrst, rce, oe, raddr, do,
    // Write port
    wclk, wrst, wce, we, waddr, di
);

parameter aw = 8;
parameter dw = 8;

input              rclk, rrst, rce, oe;
input  [aw-1:0]   raddr;
output reg [dw-1:0] do;

input              wclk, wrst, wce, we;
input  [aw-1:0]   waddr;
input  [dw-1:0]   di;

reg [dw-1:0] mem [(1<<aw)-1:0];

// Synchronous write
always @(posedge wclk)
    if (wce && we)
        mem[waddr] <= di;

// Synchronous read with output enable
always @(posedge rclk)
    if (rce)
        do <= oe ? mem[raddr] : {dw{1'b0}};

endmodule

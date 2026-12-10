`timescale 1ns/1ps
// =============================================================================
// Module: cim_icg_cell
// Description: Sky130A glitch-free integrated clock gate (negative-level latch
//              + AND). Maps directly to sky130_fd_sc_hd__dlclkp_4 in synthesis.
// =============================================================================
module cim_icg_cell (
    input  logic clk,
    input  logic en,
    output logic gclk
);
`ifdef SYNTHESIS
    (* keep *) sky130_fd_sc_hd__dlclkp_4 u_icg (
        .CLK  (clk),
        .GATE (en),
        .GCLK (gclk)
    );
`else
    logic en_lat;
    initial en_lat = 1'b0;
    always_latch begin
        if (!clk) en_lat = en;
    end
    assign gclk = clk & en_lat;
`endif
endmodule : cim_icg_cell

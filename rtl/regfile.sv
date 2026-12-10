`timescale 1ns/1ps
// =============================================================================
// Module: regfile
// Description: 32 x 32-bit 2R1W general-purpose register file with x0 hardwired
//              to 0 and internal WB-to-ID write-first bypass.
// =============================================================================
module regfile (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [4:0]  rs1_addr,
    input  logic [4:0]  rs2_addr,
    output logic [31:0] rs1_data,
    output logic [31:0] rs2_data,
    input  logic        wr_en,
    input  logic [4:0]  wr_addr,
    input  logic [31:0] wr_data
);

    logic [31:0] regs [1:31];
    integer i;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 1; i < 32; i = i + 1) begin
                regs[i] <= 32'd0;
            end
        end else if (wr_en && (wr_addr != 5'd0)) begin
            regs[wr_addr] <= wr_data;
        end
    end

    assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 :
                      ((wr_en && (wr_addr == rs1_addr)) ? wr_data : regs[rs1_addr]);
    assign rs2_data = (rs2_addr == 5'd0) ? 32'd0 :
                      ((wr_en && (wr_addr == rs2_addr)) ? wr_data : regs[rs2_addr]);

endmodule : regfile

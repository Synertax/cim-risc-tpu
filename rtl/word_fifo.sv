`timescale 1ns/1ps
// =============================================================================
// Module: word_fifo
// Description: Small buffer between the read side and the write side of the DMA
//              and the vector unit. The oldest word is always in word 0, so the
//              output comes straight from flip-flops. The user counts the words
//              and never pushes into a full buffer.
// =============================================================================
module word_fifo #(
    parameter int DEPTH = 4
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        push,
    input  logic [31:0] din,
    input  logic        pop,
    output logic        valid,
    output logic [31:0] dout
);
    logic [31:0]      mem  [0:DEPTH-1];
    logic [DEPTH-1:0] used;             // used[i]: word i holds data. Always filled from 0
    integer i;

    assign valid = used[0];
    assign dout  = mem[0];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            used <= '0;
            for (i = 0; i < DEPTH; i = i + 1) mem[i] <= 32'd0;
        end else begin
            if (push && !pop)      used <= {used[DEPTH-2:0], 1'b1};
            else if (pop && !push) used <= {1'b0, used[DEPTH-1:1]};
            for (i = 0; i < DEPTH; i = i + 1) begin
                if (pop) begin
                    if ((i < DEPTH-1) && used[(i+1) % DEPTH]) mem[i] <= mem[(i+1) % DEPTH];
                    else if (push && used[i])                 mem[i] <= din;
                end else if (push && !used[i] && ((i == 0) || used[(i+DEPTH-1) % DEPTH])) begin
                    mem[i] <= din;
                end
            end
        end
    end

`ifndef SYNTHESIS
    always @(posedge clk) if ((pop && !used[0]) || (push && !pop && used[DEPTH-1])) begin
        $display("ERROR: word_fifo %m: %s", used[0] ? "word lost, buffer is full" : "read while empty");
        $fatal(1);
    end
`endif
endmodule : word_fifo

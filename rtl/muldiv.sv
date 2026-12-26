`timescale 1ns/1ps
// =============================================================================
// Module: muldiv
// Description: RISC-V "M" extension. The instruction stays in EX until done.
//                MUL, MULH, MULHSU, MULHU  4 cycles: take the operands, two
//                                          33x17-bit products, result
//                DIV, DIVU, REM, REMU     35 cycles: take the operands, one
//                                          quotient bit per cycle, sign, result
//              Division by zero and -2^31 / -1 give the values of the standard.
// =============================================================================
module muldiv (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,      // Only while idle and not done
    input  logic [2:0]  funct3,
    input  logic [31:0] op_a,
    input  logic [31:0] op_b,
    input  logic        ack,        // The result was taken
    output logic        done,
    output logic [31:0] result
);
    localparam logic [2:0] ST_IDLE = 3'd0;
    localparam logic [2:0] ST_MUL0 = 3'd1;
    localparam logic [2:0] ST_MUL1 = 3'd2;
    localparam logic [2:0] ST_DIV  = 3'd3;
    localparam logic [2:0] ST_SIGN = 3'd4;

    logic [2:0]         state;
    logic [2:0]         f3;
    logic [4:0]         cnt;
    logic               neg_q, neg_r;
    logic signed [32:0] a;              // MUL: operand a. DIV: divisor
    logic [32:0]        hi;             // MUL: operand b. DIV: remainder
    logic [31:0]        lo;             // DIV: dividend, then quotient
    logic signed [49:0] acc;            // First partial product

    logic signed [16:0] mul_b;
    logic signed [49:0] mul_p;
    logic signed [49:0] mul_sum;
    assign mul_b   = (state == ST_MUL0) ? $signed({1'b0, hi[15:0]}) : $signed(hi[32:16]);
    assign mul_p   = a * mul_b;
    assign mul_sum = mul_p + (acc >>> 16);

    logic        a_neg, b_neg;
    logic [31:0] a_abs, b_abs;
    assign a_neg = op_a[31] && !funct3[0];
    assign b_neg = op_b[31] && !funct3[0];
    assign a_abs = a_neg ? -op_a : op_a;
    assign b_abs = b_neg ? -op_b : op_b;

    logic [32:0] div_rem, div_sub;
    logic        div_ge;
    assign div_rem = {hi[31:0], lo[31]};
    assign div_sub = div_rem - $unsigned(a);
    assign div_ge  = (div_rem >= $unsigned(a));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state  <= ST_IDLE;
            f3     <= 3'd0;
            cnt    <= 5'd0;
            neg_q  <= 1'b0;
            neg_r  <= 1'b0;
            a      <= 33'sd0;
            hi     <= 33'd0;
            lo     <= 32'd0;
            acc    <= 50'sd0;
            done   <= 1'b0;
            result <= 32'd0;
        end else begin
            if (ack) done <= 1'b0;
            case (state)
                ST_IDLE: if (start) begin
                    f3 <= funct3;
                    if (!funct3[2]) begin
                        a     <= $signed({op_a[31] && (funct3[1:0] != 2'b11), op_a});
                        hi    <= {op_b[31] && !funct3[1], op_b};
                        state <= ST_MUL0;
                    end else begin
                        a     <= $signed({1'b0, b_abs});
                        hi    <= 33'd0;
                        lo    <= a_abs;
                        neg_q <= (a_neg ^ b_neg) && (op_b != 32'd0);
                        neg_r <= a_neg;
                        cnt   <= 5'd31;
                        state <= ST_DIV;
                    end
                end
                ST_MUL0: begin
                    acc   <= mul_p;
                    state <= ST_MUL1;
                end
                ST_MUL1: begin
                    result <= (f3[1:0] == 2'b00) ? {mul_sum[15:0], acc[15:0]} : mul_sum[47:16];
                    done   <= 1'b1;
                    state  <= ST_IDLE;
                end
                ST_DIV: begin
                    hi  <= div_ge ? div_sub : div_rem;
                    lo  <= {lo[30:0], div_ge};
                    cnt <= cnt - 5'd1;
                    if (cnt == 5'd0) state <= ST_SIGN;
                end
                ST_SIGN: begin
                    result <= f3[1] ? (neg_r ? -hi[31:0] : hi[31:0]) : (neg_q ? -lo : lo);
                    done   <= 1'b1;
                    state  <= ST_IDLE;
                end
                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule : muldiv

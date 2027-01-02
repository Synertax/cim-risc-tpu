`timescale 1ns/1ps
// =============================================================================
// Module: cim_col_slice
// Description: One column of cim_sram_array: 128 bytes of weights (8 banks x 16 rows)
//              clocked by word clock gates, a signed adder tree over the 16 rows and
//              a 32-bit accumulator with a 2 x 16-bit carry-select adder.
// =============================================================================
module cim_col_slice (
    input  logic                              clk,
    input  logic                              rst_n,

    // Word-gated weight write clocks (8 banks x 16 rows = 128 ICG clocks) & data
    input  logic [127:0]                      w_gclk_flat,
    input  logic signed [7:0]                 wr_byte,

    // Control from cim_sram_array
    input  logic [2:0]          bank_latched,
    input  logic [2:0]          bit_idx,
    input  logic                wgt_int4,       // Use bits [3:0] of the weights only
    input  logic                do_acc_clr,
    input  logic                do_compute,
    input  logic                do_sub,         // The activation bit is the sign bit
    input  logic [15:0]         act_next,       // Activation bits of the next cycle, zero when the adder tree is not in use then

    output logic signed [31:0]  acc_out
);
    import cim_isa_pkg::*;

    // 8 independent single-driver sub-bank storage arrays (16 rows x 8-bit each)
    // Driven directly by glitch-free word clock gates (zero mux/reset feedback).
    logic signed [7:0] sb0 [0:CIM_ROWS-1];
    logic signed [7:0] sb1 [0:CIM_ROWS-1];
    logic signed [7:0] sb2 [0:CIM_ROWS-1];
    logic signed [7:0] sb3 [0:CIM_ROWS-1];
    logic signed [7:0] sb4 [0:CIM_ROWS-1];
    logic signed [7:0] sb5 [0:CIM_ROWS-1];
    logic signed [7:0] sb6 [0:CIM_ROWS-1];
    logic signed [7:0] sb7 [0:CIM_ROWS-1];

`ifndef SYNTHESIS
    // Simulation-only tb_arb_collision hierarchical alias
    logic signed [7:0] w_col [0:CIM_SUBBANKS-1][0:CIM_ROWS-1];
    genvar ra;
    generate
        for (ra = 0; ra < CIM_ROWS; ra = ra + 1) begin : gen_wcol_alias
            assign w_col[0][ra] = sb0[ra];
            assign w_col[1][ra] = sb1[ra];
            assign w_col[2][ra] = sb2[ra];
            assign w_col[3][ra] = sb3[ra];
            assign w_col[4][ra] = sb4[ra];
            assign w_col[5][ra] = sb5[ra];
            assign w_col[6][ra] = sb6[ra];
            assign w_col[7][ra] = sb7[ra];
        end
    endgenerate
`endif

    genvar gr_w;
    generate
        for (gr_w = 0; gr_w < CIM_ROWS; gr_w = gr_w + 1) begin : gen_sb_ff
            logic signed [7:0] b0, b1, b2, b3, b4, b5, b6, b7;
`ifndef SYNTHESIS
`ifndef VERILATOR
            initial begin
                b0 = 8'sd0; b1 = 8'sd0; b2 = 8'sd0; b3 = 8'sd0;
                b4 = 8'sd0; b5 = 8'sd0; b6 = 8'sd0; b7 = 8'sd0;
            end
`endif
`endif
            always_ff @(posedge w_gclk_flat[0*CIM_ROWS + gr_w]) b0 <= wr_byte;
            always_ff @(posedge w_gclk_flat[1*CIM_ROWS + gr_w]) b1 <= wr_byte;
            always_ff @(posedge w_gclk_flat[2*CIM_ROWS + gr_w]) b2 <= wr_byte;
            always_ff @(posedge w_gclk_flat[3*CIM_ROWS + gr_w]) b3 <= wr_byte;
            always_ff @(posedge w_gclk_flat[4*CIM_ROWS + gr_w]) b4 <= wr_byte;
            always_ff @(posedge w_gclk_flat[5*CIM_ROWS + gr_w]) b5 <= wr_byte;
            always_ff @(posedge w_gclk_flat[6*CIM_ROWS + gr_w]) b6 <= wr_byte;
            always_ff @(posedge w_gclk_flat[7*CIM_ROWS + gr_w]) b7 <= wr_byte;
            assign sb0[gr_w] = b0;
            assign sb1[gr_w] = b1;
            assign sb2[gr_w] = b2;
            assign sb3[gr_w] = b3;
            assign sb4[gr_w] = b4;
            assign sb5[gr_w] = b5;
            assign sb6[gr_w] = b6;
            assign sb7[gr_w] = b7;
        end
    endgenerate

    logic signed [31:0] acc_r;
    assign acc_out = acc_r;

    // Weights of the selected bank
    logic signed [7:0]  cur_w_byte [0:CIM_ROWS-1];

    genvar gr;
    generate
        for (gr = 0; gr < CIM_ROWS; gr = gr + 1) begin : gen_w_rd
            always @* begin
                case (bank_latched)
                    3'd0:    cur_w_byte[gr] = sb0[gr];
                    3'd1:    cur_w_byte[gr] = sb1[gr];
                    3'd2:    cur_w_byte[gr] = sb2[gr];
                    3'd3:    cur_w_byte[gr] = sb3[gr];
                    3'd4:    cur_w_byte[gr] = sb4[gr];
                    3'd5:    cur_w_byte[gr] = sb5[gr];
                    3'd6:    cur_w_byte[gr] = sb6[gr];
                    default: cur_w_byte[gr] = sb7[gr];
                endcase
            end
        end
    endgenerate

    // Activation bits of this cycle. Every column has its own copy: one register for all 16 columns needs 10 ns of wires on the chip
    logic [15:0] act_bit_vec;
    (* keep *) always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) act_bit_vec <= 16'd0;
        else        act_bit_vec <= act_next;

    // Balanced signed adder tree
    logic signed [12:0] t_in  [0:15];
    logic signed [12:0] t_s1  [0:7];
    logic signed [12:0] t_s2  [0:3];
    logic signed [12:0] t_s3  [0:1];
    logic signed [12:0] t_sum;
    logic signed [7:0]  eff_w;
    integer i_t;

    always @* begin
        eff_w = 8'sd0;
        for (i_t = 0; i_t < 16; i_t = i_t + 1) begin
            eff_w     = wgt_int4 ? {{4{cur_w_byte[i_t][3]}}, cur_w_byte[i_t][3:0]} : cur_w_byte[i_t];
            t_in[i_t] = act_bit_vec[i_t] ? {{5{eff_w[7]}}, eff_w} : 13'sd0;
        end
        for (i_t = 0; i_t < 8; i_t = i_t + 1) t_s1[i_t] = t_in[2*i_t] + t_in[2*i_t+1];
        for (i_t = 0; i_t < 4; i_t = i_t + 1) t_s2[i_t] = t_s1[2*i_t] + t_s1[2*i_t+1];
        for (i_t = 0; i_t < 2; i_t = i_t + 1) t_s3[i_t] = t_s2[2*i_t] + t_s2[2*i_t+1];
        t_sum = t_s3[0] + t_s3[1];
    end

    // Shift to the weight of the activation bit and add up, 2 x 16-bit carry-select
    logic [31:0] acc_term, acc_b, acc_next;
    logic [16:0] acc_lo;
    logic [15:0] acc_hi_c0, acc_hi_c1;

    always @* begin
        acc_term  = {{19{t_sum[12]}}, t_sum} << bit_idx;
        acc_b     = do_sub ? ~acc_term : acc_term;
        acc_lo    = {1'b0, acc_r[15:0]} + {1'b0, acc_b[15:0]} + {16'd0, do_sub};
        acc_hi_c0 = acc_r[31:16] + acc_b[31:16];
        acc_hi_c1 = acc_r[31:16] + acc_b[31:16] + 16'd1;
        acc_next  = {acc_lo[16] ? acc_hi_c1 : acc_hi_c0, acc_lo[15:0]};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)          acc_r <= 32'sd0;
        else if (do_acc_clr) acc_r <= 32'sd0;
        else if (do_compute) acc_r <= $signed(acc_next);
    end

endmodule : cim_col_slice

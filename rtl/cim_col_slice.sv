`timescale 1ns/1ps
// =============================================================================
// Module: cim_col_slice
// Description: Single-column datapath & 8-subbank local weight register slice
//              (128 bytes = 8 banks x 16 rows x 8-bit signed weights) for
//              cim_sram_array:
//                - 8 independent single-driver 16-byte sub-banks clocked by
//                  word-gated ICGs (w_gclk_flat -> dfxtp, zero feedback muxes,
//                  zero async reset fanout, zero idle toggle power!)
//                - WFS 16-bit column popcount, >8 compare, and bit-plane XOR
//                - Configurable INT4/INT8 bit-plane sign negation
//                - 2x16-bit carry-select 32-bit accumulator
// =============================================================================
module cim_col_slice #(
    parameter bit USE_PHYS_CIM_BANK = 1'b0
) (
    input  logic                              clk,
    input  logic                              rst_n,

    // Word-gated weight write clocks (8 banks x 16 rows = 128 ICG clocks) & data
    input  logic [127:0]                      w_gclk_flat,
    input  logic signed [7:0]                 wr_byte,

    // Compute control from cim_sram_array FSM
    input  logic [2:0]          bank_latched,
    input  logic [2:0]          bit_idx,
    input  logic [2:0]          wbit_idx,
    input  logic [2:0]          act_max_bit,
    input  logic [2:0]          wgt_max_bit,
    input  logic [8:0]          cfg_latched,
    input  logic                sar_en_latched,
    input  logic                bitsliced_latched,
    input  logic                wfs_latched,
    input  logic                use_phys_active,

    input  logic                do_acc_clr,
    input  logic                do_compute,     // The ADCs (or the digital adder) take the selected plane
    input  logic                do_capture,     // The analog wrapper captures the plane in the ADCs
    input  logic                do_adc_acc,     // Add up the ADC code

    // Selected activation plane, for the digital adder tree only. Zero when the tree is not in use
    input  logic [15:0]         act_bit_vec,

    // Bit position & activation popcount of the plane being added up
    input  logic [2:0]          acc_bit_idx,
    input  logic [2:0]          acc_wbit_idx,
    input  logic [4:0]          acc_pop,

    // Physical 4-bit SAR ADC code & behavioral 32-bit SAR fallback code
    input  logic [3:0]          phys_q_col,
    input  logic [31:0]         sar_cal_col,

    // Outputs to cim_sram_array & cim_analog_16x16_wrap
    output logic                w_col_nz,
    output logic [15:0]         phys_w_col,     // Selected weight plane, WFS-encoded
    output logic [31:0]         bl_charge_col,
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

    logic               wfs_sub_r;      // Weights are stored flipped: plane in the ADCs
    logic               wfs_capt_r;     // Same, for the captured plane (analog path)
    logic signed [31:0] acc_r;
    assign acc_out = acc_r;

    // Selected bank weights & bit-plane for this column
    logic signed [7:0]  cur_w_byte [0:CIM_ROWS-1];
    logic [15:0]        cur_w_bit;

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
                cur_w_bit[gr] = cur_w_byte[gr][wbit_idx];
            end
        end
    endgenerate

    assign w_col_nz = |cur_w_bit;

    // WFS 16-bit balanced binary popcount tree & >8 flip compare
    logic [1:0]  wp1 [0:7];
    logic [2:0]  wp2 [0:3];
    logic [3:0]  wp3 [0:1];
    logic [4:0]  w_ones;
    logic        col_flip;
    logic [15:0] w_xored;
    integer i_wfs;

    always @* begin
        for (i_wfs = 0; i_wfs < 8; i_wfs = i_wfs + 1)
            wp1[i_wfs] = {1'b0, cur_w_bit[2*i_wfs]} + {1'b0, cur_w_bit[2*i_wfs+1]};
        for (i_wfs = 0; i_wfs < 4; i_wfs = i_wfs + 1)
            wp2[i_wfs] = {1'b0, wp1[2*i_wfs]} + {1'b0, wp1[2*i_wfs+1]};
        for (i_wfs = 0; i_wfs < 2; i_wfs = i_wfs + 1)
            wp3[i_wfs] = {1'b0, wp2[2*i_wfs]} + {1'b0, wp2[2*i_wfs+1]};
        w_ones   = {1'b0, wp3[0]} + {1'b0, wp3[1]};
        col_flip = (sar_en_latched && bitsliced_latched && wfs_latched) && (w_ones > 5'd8);
        w_xored  = cur_w_bit ^ {16{col_flip}};
    end
    assign phys_w_col = w_xored;

    // Behavioral bitline charge balanced 13-bit signed adder tree (supports INT4 & INT8)
    logic signed [12:0] bl_t  [0:15];
    logic signed [12:0] bl_s1 [0:7];
    logic signed [12:0] bl_s2 [0:3];
    logic signed [12:0] bl_s3 [0:1];
    logic signed [12:0] bl_sum13;
    logic signed [31:0] bl_charge_comb;
    logic signed [31:0] bl_q_comb;
    logic signed [31:0] direct_contrib;
    logic signed [7:0]  eff_w_byte;
    integer i_bl;

    always @* begin
        eff_w_byte = 8'sd0;
        for (i_bl = 0; i_bl < 16; i_bl = i_bl + 1) begin
            if (sar_en_latched && bitsliced_latched) begin
                bl_t[i_bl] = (act_bit_vec[i_bl] && w_xored[i_bl]) ? 13'sd1 : 13'sd0;
            end else begin
                eff_w_byte = (wgt_max_bit == 3'd3)
                             ? {{4{cur_w_byte[i_bl][3]}}, cur_w_byte[i_bl][3:0]}
                             : cur_w_byte[i_bl];
                bl_t[i_bl] = act_bit_vec[i_bl] ? {{5{eff_w_byte[7]}}, eff_w_byte} : 13'sd0;
            end
        end
        for (i_bl = 0; i_bl < 8; i_bl = i_bl + 1) bl_s1[i_bl] = bl_t[2*i_bl]  + bl_t[2*i_bl+1];
        for (i_bl = 0; i_bl < 4; i_bl = i_bl + 1) bl_s2[i_bl] = bl_s1[2*i_bl] + bl_s1[2*i_bl+1];
        for (i_bl = 0; i_bl < 2; i_bl = i_bl + 1) bl_s3[i_bl] = bl_s2[2*i_bl] + bl_s2[2*i_bl+1];
        bl_sum13       = bl_s3[0] + bl_s3[1];
        bl_charge_comb = {{19{bl_sum13[12]}}, bl_sum13};
        case (cfg_latched[7:6])
            ADC_SAR10: bl_q_comb = (bl_charge_comb >>> 2) <<< 2;
            ADC_SAR8:  bl_q_comb = (bl_charge_comb >>> 4) <<< 4;
            default:   bl_q_comb = bl_charge_comb;
        endcase
        direct_contrib = bl_q_comb <<< bit_idx;
    end

    // WFS digital recovery, barrel shift, and 2x16-bit carry-select 32-bit accumulator
    logic signed [31:0] sar_val_comb;
    logic signed [31:0] rec_val_comb;
    logic [3:0]         shift_amt_comb;
    logic signed [31:0] contrib_sar_comb;
    logic               neg_term_comb;
    logic               acc_update;
    logic               acc_sub;
    logic [31:0]        acc_term;
    logic [31:0]        acc_b;
    logic [16:0]        acc_lo;
    logic [15:0]        acc_hi_c0;
    logic [15:0]        acc_hi_c1;
    logic [31:0]        acc_next;

    always @* begin
        sar_val_comb = (USE_PHYS_CIM_BANK && use_phys_active)
                       ? $signed({28'd0, phys_q_col})
                       : $signed(sar_cal_col);
        if (bitsliced_latched && wfs_latched && ((USE_PHYS_CIM_BANK && use_phys_active) ? wfs_capt_r : wfs_sub_r)) begin
            rec_val_comb = $signed({27'd0, acc_pop}) - sar_val_comb;
        end else begin
            rec_val_comb = sar_val_comb;
        end
        if (bitsliced_latched) begin
            shift_amt_comb   = {1'b0, acc_bit_idx} + {1'b0, acc_wbit_idx};
            contrib_sar_comb = rec_val_comb <<< shift_amt_comb;
            neg_term_comb    = ((acc_bit_idx == act_max_bit) && !cfg_latched[5]) ^ (acc_wbit_idx == wgt_max_bit);
        end else begin
            shift_amt_comb   = {1'b0, acc_bit_idx};
            contrib_sar_comb = rec_val_comb <<< acc_bit_idx;
            neg_term_comb    = (acc_bit_idx == act_max_bit) && !cfg_latched[5];
        end

        acc_update = (do_compute && !sar_en_latched) || do_adc_acc;
        if (do_compute && !sar_en_latched) begin
            acc_sub  = (bit_idx == act_max_bit) && !cfg_latched[5];
            acc_term = $unsigned(direct_contrib);
        end else begin
            acc_sub  = neg_term_comb;
            acc_term = $unsigned(contrib_sar_comb);
        end
        acc_b     = acc_sub ? ~acc_term : acc_term;
        acc_lo    = {1'b0, acc_r[15:0]} + {1'b0, acc_b[15:0]} + {16'd0, acc_sub};
        acc_hi_c0 = acc_r[31:16] + acc_b[31:16];
        acc_hi_c1 = acc_r[31:16] + acc_b[31:16] + 16'd1;
        acc_next  = {acc_lo[16] ? acc_hi_c1 : acc_hi_c0, acc_lo[15:0]};
    end

    // Column compute / WFS / accumulator registers
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wfs_sub_r     <= 1'b0;
            wfs_capt_r    <= 1'b0;
            bl_charge_col <= 32'd0;
            acc_r         <= 32'sd0;
        end else begin
            if (do_acc_clr) begin
                acc_r <= 32'sd0;
            end else if (acc_update) begin
                acc_r <= $signed(acc_next);
            end

            if (do_capture) wfs_capt_r <= wfs_sub_r;
            if (do_compute) begin
                wfs_sub_r <= (sar_en_latched && bitsliced_latched) ? col_flip : 1'b0;
                if (sar_en_latched && !(USE_PHYS_CIM_BANK && use_phys_active)) begin
                    bl_charge_col <= $unsigned(bl_charge_comb);
                end
            end
        end
    end

endmodule : cim_col_slice

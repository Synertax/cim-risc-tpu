`timescale 1ns/1ps
// =============================================================================
// Module: cim_sram_array
// Description: The exact digital matrix-vector path: 16x16 INT8 weights in flip-flops
//              and a bit-serial adder tree per column. It is the fallback and the
//              reference for the in-memory block (cim_bit_ctrl, cim_bit_macro).
//              - 8 weight banks (2 KB), one of them selected per product. The DMA may
//                fill the other seven while a product runs
//              - A product takes 10 cycles in every precision with 8-bit activations
//                (clear, 8 activation bits, done), 6 with 4-bit activations
//              - cim_cfg[8] leaves the adder at rest for activation bits that are all 0
// =============================================================================
module cim_sram_array (
    input  logic                 clk,
    input  logic                 rst_n,

    // Control interface from RISC core MEM stage
    input  logic                 cmd_valid,
    input  logic [2:0]           cmd_op,          // CIM_CFG / LDW / LDA / MAC / RD / SYNC
    input  logic [2:0]           cmd_bank,        // Local weight sub-bank select (0..7)
    input  logic [3:0]           cmd_row,         // Weight row (0..15)
    input  logic [1:0]           cmd_grp,         // Group of 4 int8 elements (0..3)
    input  logic [3:0]           cmd_col,         // Column select for CIM.RD (0..15)
    input  logic                 cmd_accum,       // 0 = clear accumulators, 1 = accumulate
    input  logic                 cmd_rd_quant,    // 1 = apply shift + int8 clamp on RD
    input  logic [31:0]          cmd_wdata,       // 4x packed int8 weights/activations or cfg
    input  logic [31:0]          cfg_reg,         // [4:0]=shift, [5]=unsigned_act, [8]=zero_skip_en, [10:9]=prec_mode

    // Direct DMA streaming write port
    input  logic                 dma_cmd_valid,
    input  logic [2:0]           dma_cmd_op,
    input  logic [2:0]           dma_cmd_bank,
    input  logic [3:0]           dma_cmd_row,
    input  logic [1:0]           dma_cmd_grp,
    input  logic [31:0]          dma_cmd_wdata,
    output logic                 dma_cmd_gnt,

    output logic [2:0]           cim_active_bank,
    output logic                 cim_busy,
    output logic                 cim_done,
    output logic [31:0]          rd_data,

    // Result reads of the SFU and the DMA (cim_result_window): acc[res_col] >>> cfg_reg[4:0] as it was when the product started. They share the column
    // selection with CIM.RD, which goes first, and wait while a product is running.
    input  wire                  res_req  = 1'b0,
    input  wire  [3:0]           res_col  = 4'd0,
    output logic                 res_gnt,
    output logic [31:0]          res_data
);
    import cim_isa_pkg::*;

    localparam logic [1:0] ST_IDLE    = 2'd0;
    localparam logic [1:0] ST_CLEAR   = 2'd1;
    localparam logic [1:0] ST_COMPUTE = 2'd2;
    localparam logic [1:0] ST_DONE    = 2'd3;

    logic [1:0]         state;
    logic [2:0]         bit_idx;        // Activation bit being added
    logic [2:0]         bank_latched;
    logic               accum_latched;
    logic [10:0]        cfg_latched;
    logic [2:0]         act_max_bit;
    logic               wgt_int4;

    // cfg[10:9]: 00 = INT8 x INT8, 01 = INT4 x INT4, 10 = INT8 activations x INT4 weights, 11 = INT4 activations x INT8 weights
    assign act_max_bit = cfg_latched[9] ? 3'd3 : 3'd7;
    assign wgt_int4    = cfg_latched[10] ^ cfg_latched[9];

    // 16-element activation buffer
    logic [7:0]         act_buf [0:CIM_ROWS-1];

    assign cim_active_bank = bank_latched;
    assign cim_busy        = (state != ST_IDLE);

    // Concurrent inactive-subbank DMA weight streaming:
    // Allow DMA CIM_LDW to any sub-bank != bank_latched while CIM_MAC is busy;
    // stall DMA CIM_LDW to bank_latched and all DMA CIM_LDA until ST_IDLE.
    logic        dma_bank_safe;
    logic        use_cpu_wr;
    logic        use_dma_wr;
    logic        wr_active;
    logic [2:0]  wr_op;
    logic [2:0]  wr_bank;
    logic [3:0]  wr_row;
    logic [1:0]  wr_grp;
    logic [31:0] wr_data;
    logic        wr_ldw_en;
    logic        wr_lda_en;

    assign dma_bank_safe = ((state == ST_IDLE) || ((dma_cmd_op == CIM_LDW) && (dma_cmd_bank != bank_latched)));
    assign dma_cmd_gnt   = dma_bank_safe && !cmd_valid;
    assign use_cpu_wr    = (state == ST_IDLE) && cmd_valid && (cmd_op == CIM_LDW);
    assign use_dma_wr    = dma_cmd_valid && dma_cmd_gnt && (dma_cmd_op == CIM_LDW);
    assign wr_active     = cmd_valid || (dma_cmd_valid && dma_cmd_gnt);
    assign wr_op         = cmd_valid ? cmd_op    : dma_cmd_op;
    assign wr_bank       = cmd_valid ? cmd_bank  : dma_cmd_bank;
    assign wr_row        = cmd_valid ? cmd_row   : dma_cmd_row;
    assign wr_grp        = cmd_valid ? cmd_grp   : dma_cmd_grp;
    assign wr_data       = cmd_valid ? cmd_wdata : dma_cmd_wdata;
    assign wr_ldw_en     = use_cpu_wr || use_dma_wr;
    assign wr_lda_en     = (state == ST_IDLE) && wr_active && (wr_op == CIM_LDA);

    // Operand writes are stored one cycle after they are accepted: the command comes from the far side of the chip and goes to 1,024 clock gates.
    // Nobody sees the cycle. A product accepted right after the last write reads activations one and weights two cycles after its own acceptance
    logic        ldw_q, lda_q;
    logic [2:0]  bank_q;
    logic [3:0]  row_q;
    logic [1:0]  grp_q;
    logic [31:0] data_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ldw_q <= 1'b0;  lda_q <= 1'b0;
        end else begin
            ldw_q <= wr_ldw_en;  lda_q <= wr_lda_en;
        end
    end
    always_ff @(posedge clk) if (wr_ldw_en || wr_lda_en) begin
        bank_q <= wr_bank;  row_q <= wr_row;  grp_q <= wr_grp;  data_q <= wr_data;
    end

    // Activation bit of every row that the adder trees add next, chosen one cycle ahead because the adder path needs the whole cycle.
    // Zero unless they add, so they do not switch while operands are being loaded
    logic [15:0] act_next;
    logic        add_next, do_acc_clr, do_compute, do_sub;
    logic [2:0]  bit_next;
    integer r_comb, r_ff;

    assign add_next = (state == ST_CLEAR) || ((state == ST_COMPUTE) && (bit_idx != act_max_bit));
    assign bit_next = (state == ST_CLEAR) ? 3'd0 : bit_idx + 3'd1;
    always @* for (r_comb = 0; r_comb < CIM_ROWS; r_comb = r_comb + 1) act_next[r_comb] = act_buf[r_comb][bit_next] && add_next;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            do_compute <= 1'b0;  do_sub <= 1'b0;
        end else begin
            do_compute <= add_next && !(cfg_latched[8] && !(|act_next));
            do_sub     <= (bit_next == act_max_bit) && !cfg_latched[5];
        end
    end
    assign do_acc_clr = (state == ST_CLEAR) && !accum_latched;

    // 1,024 Word-Gated ICG Cells (8 col-pairs x 8 banks x 16 rows): each cell drives 16 weight FFs (<= 26 fanout)
    logic [CIM_SUBBANKS*CIM_ROWS-1:0] w_gclk_pair [0:(CIM_COLS/2)-1];

    genvar gp, gb_icg, gr_icg;
    generate
        for (gp = 0; gp < (CIM_COLS / 2); gp = gp + 1) begin : gen_icg_p
            localparam logic [1:0] GP_GRP = gp[2:1];
            for (gb_icg = 0; gb_icg < CIM_SUBBANKS; gb_icg = gb_icg + 1) begin : gen_icg_b
                localparam logic [2:0] GB_IDX = gb_icg[2:0];
                for (gr_icg = 0; gr_icg < CIM_ROWS; gr_icg = gr_icg + 1) begin : gen_icg_r
                    localparam logic [3:0] GR_IDX = gr_icg[3:0];
                    wire icg_en = ldw_q && (grp_q == GP_GRP) && (bank_q == GB_IDX) && (row_q == GR_IDX);
                    cim_icg_cell u_w_icg (
                        .clk  (clk),
                        .en   (icg_en),
                        .gclk (w_gclk_pair[gp][gb_icg*CIM_ROWS + gr_icg])
                    );
                end
            end
        end
    endgenerate

    // 16 columns: weights, adder tree and accumulator
    logic signed [31:0] acc [0:CIM_COLS-1];

    genvar gc;
    generate
        for (gc = 0; gc < CIM_COLS; gc = gc + 1) begin : gen_col
            localparam int GP_IDX = gc / 2;
            logic signed [7:0] col_wr_byte;

            assign col_wr_byte = $signed(data_q[gc[1:0]*8 +: 8]);

            cim_col_slice u_col (
                .clk          (clk),
                .rst_n        (rst_n),
                .w_gclk_flat  (w_gclk_pair[GP_IDX]),
                .wr_byte      (col_wr_byte),
                .bank_latched (bank_latched),
                .bit_idx      (bit_idx),
                .wgt_int4     (wgt_int4),
                .do_acc_clr   (do_acc_clr),
                .do_compute   (do_compute),
                .do_sub       (do_sub),
                .act_next     (act_next),
                .acc_out      (acc[gc])
            );
        end
    endgenerate

`ifndef SYNTHESIS
    // Hierarchical simulation alias preserving tb_arb_collision.sv probe on u_cim_array.w_mem[b][r][c]
    logic signed [7:0] w_mem [0:CIM_SUBBANKS-1][0:CIM_ROWS-1][0:CIM_COLS-1];
    genvar sb_a, r_a, c_a;
    generate
        for (sb_a = 0; sb_a < CIM_SUBBANKS; sb_a = sb_a + 1) begin : gen_alias_b
            for (r_a = 0; r_a < CIM_ROWS; r_a = r_a + 1) begin : gen_alias_r
                for (c_a = 0; c_a < CIM_COLS; c_a = c_a + 1) begin : gen_alias_c
                    assign w_mem[sb_a][r_a][c_a] = gen_col[c_a].u_col.w_col[sb_a][r_a];
                end
            end
        end
    endgenerate
`endif

    // Control
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            bit_idx       <= 3'd0;
            bank_latched  <= 3'd0;
            accum_latched <= 1'b0;
            cfg_latched   <= 11'd0;
            cim_done      <= 1'b0;
            for (r_ff = 0; r_ff < CIM_ROWS; r_ff = r_ff + 1) act_buf[r_ff] <= 8'd0;
        end else begin
            cim_done <= 1'b0;
            if (lda_q) begin
                act_buf[{grp_q, 2'd0}] <= data_q[7:0];
                act_buf[{grp_q, 2'd1}] <= data_q[15:8];
                act_buf[{grp_q, 2'd2}] <= data_q[23:16];
                act_buf[{grp_q, 2'd3}] <= data_q[31:24];
            end
            case (state)
                ST_IDLE: begin
                    if (cmd_valid && (cmd_op == CIM_MAC)) begin
                        bank_latched  <= cmd_bank;
                        accum_latched <= cmd_accum;
                        cfg_latched   <= cfg_reg[10:0];
                        bit_idx       <= 3'd0;
                        state         <= ST_CLEAR;
                    end
                end
                ST_CLEAR: state <= ST_COMPUTE;
                ST_COMPUTE: begin
                    if (bit_idx == act_max_bit) state   <= ST_DONE;
                    else                        bit_idx <= bit_idx + 3'd1;
                end
                default: begin
                    cim_done <= 1'b1;
                    state    <= ST_IDLE;
                end
            endcase
        end
    end

    // Column readout path (raw int32 or shifted + int8 saturated)
    logic signed [31:0] raw_acc;
    logic signed [31:0] shifted_acc;
    logic               cpu_reads;
    assign cpu_reads = cmd_valid && (cmd_op == CIM_RD);
    assign res_gnt   = res_req && !cpu_reads && (state == ST_IDLE);
    assign raw_acc   = acc[cpu_reads ? cmd_col : res_col];      // without res_req, which comes late from the DMA
    assign res_data  = $unsigned(shifted_acc);
    always @* begin
        shifted_acc = raw_acc >>> (cpu_reads ? cfg_reg[4:0] : cfg_latched[4:0]);
        if (!cmd_rd_quant) begin
            rd_data = $unsigned(raw_acc);
        end else if (shifted_acc > 32'sd127) begin
            rd_data = 32'd127;
        end else if (shifted_acc < -32'sd128) begin
            rd_data = 32'hFFFFFF80;
        end else begin
            rd_data = $unsigned(shifted_acc);
        end
    end

endmodule : cim_sram_array

`timescale 1ns/1ps
// =============================================================================
// Module: cim_sram_array
// Description: 16x16 Charge-Domain Compute-in-Memory (CIM) SRAM Macro Controller.
//              Upgraded with Tier-1 Charge-Domain CIM features:
//              - 8 Local Weight Sub-Banks (2 KB resident weights, 1-cycle switch)
//                partitioned across 16x synthesizable cim_col_slice instances
//              - Weight-Flip-Store (WFS) Coding in 1b bit-sliced mode: bounds
//                every physical column bitline to [0..8] (<= VDD/2) for pMOS-only
//                SAR ADC readout with exact digital popcount recovery
//              - Bit-Plane Zero-Skipping (cim_cfg[8]): skips all-zero activation
//                or weight bit-planes in 1 cycle with 100% bit-exact math. On the
//                analog path, empty activation planes cost no cycle at all
//              - Real 4x cim_bank_16x4 physical analog array via
//                cim_analog_16x16_wrap when USE_PHYS_CIM_BANK = 1, with sticky
//                software-visible timeout status (MMIO 0x4000_0300)
//              - Overlapped analog planes, 3 cycles each: an INT8xINT8 MAC keeps
//                cim_busy high for 194 cycles (1 to load the first of 64 planes,
//                64 x 3, and 1 to add the last one). The activation bit changes
//                fastest, so the weights and their flip flags change only 8 times
// =============================================================================
module cim_sram_array #(
    parameter bit USE_PHYS_CIM_BANK = 1'b0
) (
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
    input  logic [31:0]          cfg_reg,         // [4:0]=shift, [5]=unsigned_act, [7:6]=adc_mode, [8]=zero_skip_en, [10:9]=prec_mode

    // Direct DMA streaming write port
    input  logic                 dma_cmd_valid,
    input  logic [2:0]           dma_cmd_op,
    input  logic [2:0]           dma_cmd_bank,
    input  logic [3:0]           dma_cmd_row,
    input  logic [1:0]           dma_cmd_grp,
    input  logic [31:0]          dma_cmd_wdata,
    output logic                 dma_cmd_gnt,

    // 16-column SAR ADC mixed-signal bank handshake
    input  logic                 sar_enable,
    input  logic                 bitsliced_1b,
    input  logic                 wfs_enable,
    input  logic                 sar_all_eoc,
    input  logic [16*32-1:0]     sar_cal_flat,
    output logic                 sar_start,
    output logic [16*32-1:0]     bl_charge_flat,

    // Physical 4x cim_bank_16x4 timeout, busy & quiet-eval
    input  logic                 phys_timeout_clr,
    input  logic [15:0]          phys_timeout_clr_mask,
    input  wire                  quiet_eval_en  = 1'b0,
    output logic [15:0]          phys_timeout_sticky,
    output logic                 phys_cim_busy,
    output logic [2:0]           cim_active_bank,
    output logic                 phys_eval_quiet,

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

    localparam logic [2:0] ST_IDLE      = 3'd0;
    localparam logic [2:0] ST_PRECHARGE = 3'd1;
    localparam logic [2:0] ST_COMPUTE   = 3'd2;
    localparam logic [2:0] ST_WAIT_ADC  = 3'd3;
    localparam logic [2:0] ST_LATCH     = 3'd4;

    logic [2:0]         state;
    logic [2:0]         bit_idx;
    logic [2:0]         wbit_idx;
    logic [2:0]         bank_latched;
    logic               accum_latched;
    logic [10:0]        cfg_latched;
    logic [2:0]         act_max_bit;
    logic [2:0]         wgt_max_bit;
    logic               sar_en_latched;
    logic               bitsliced_latched;
    logic               wfs_latched;
    logic [4:0]         act_pop_r;      // Popcount of the activation plane in the ADCs

    always @* begin
        case (cfg_latched[10:9])
            2'b01:   begin act_max_bit = 3'd3; wgt_max_bit = 3'd3; end // INT4 x INT4
            2'b10:   begin act_max_bit = 3'd7; wgt_max_bit = 3'd3; end // INT8 x INT4
            2'b11:   begin act_max_bit = 3'd3; wgt_max_bit = 3'd7; end // INT4 x INT8
            default: begin act_max_bit = 3'd7; wgt_max_bit = 3'd7; end // INT8 x INT8
        endcase
    end

    // 16-element wordline activation buffer
    logic [7:0]         act_buf [0:CIM_ROWS-1];

    // Physical 4x cim_bank_16x4 analog array interface (active when USE_PHYS_CIM_BANK=1 & WFS 1b mode)
    logic         phys_start;
    logic         phys_ready;
    logic [255:0] phys_w_plane;
    logic         phys_busy;
    logic         phys_done;
    logic [63:0]  phys_q_flat;
    logic [15:0]  phys_timeout_vec;
    logic         use_phys_active;

    assign use_phys_active = USE_PHYS_CIM_BANK && sar_en_latched && bitsliced_latched && wfs_latched;
    assign phys_cim_busy   = phys_busy;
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

    assign dma_bank_safe = !(quiet_eval_en && phys_eval_quiet) &&
                           ((state == ST_IDLE) || ((dma_cmd_op == CIM_LDW) && (dma_cmd_bank != bank_latched)));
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

    // Current activation bit-plane & popcount
    logic [15:0] act_bit_vec;
    logic        act_plane_nz;
    logic [4:0]  act_pop_comb;
    integer r_comb, r_ff;

    always @* begin
        act_pop_comb = 5'd0;
        for (r_comb = 0; r_comb < CIM_ROWS; r_comb = r_comb + 1) begin
            act_bit_vec[r_comb] = act_buf[r_comb][bit_idx];
            act_pop_comb        = act_pop_comb + {4'd0, act_buf[r_comb][bit_idx]};
        end
        act_plane_nz = |act_bit_vec;
    end

    // Hold the digital adder trees at zero unless they are adding, so they do not switch during
    // analog products or while operands are being loaded
    logic [15:0] act_tree_vec;
    assign act_tree_vec = act_bit_vec & {16{(state == ST_COMPUTE) && !use_phys_active}};

    // Activation planes an analog MAC has to convert: those within its precision, without the
    // empty ones if zero-skip is on. In ST_IDLE this looks ahead to the MAC about to start.
    logic       zero_skip_now, act_int4_now;
    logic [7:0] act_nz;         // Planes with at least one 1
    logic [7:0] act_on;         // Planes to convert
    logic [2:0] act_first;      // Lowest of them
    logic [2:0] act_next;       // Next one above bit_idx
    logic       act_end;        // There is none above bit_idx
    integer     b_on, r_on;

    assign zero_skip_now = (state == ST_IDLE) ? cfg_reg[8] : cfg_latched[8];
    assign act_int4_now  = (state == ST_IDLE) ? cfg_reg[9] : cfg_latched[9];
    always @* begin
        for (b_on = 0; b_on < 8; b_on = b_on + 1) begin
            act_nz[b_on] = 1'b0;
            for (r_on = 0; r_on < CIM_ROWS; r_on = r_on + 1)
                act_nz[b_on] = act_nz[b_on] | act_buf[r_on][b_on];
        end
        act_on = (zero_skip_now ? act_nz : 8'hFF) & (act_int4_now ? 8'h0F : 8'hFF);

        act_first = 3'd0;
        act_next  = 3'd0;
        act_end   = 1'b1;
        for (b_on = 7; b_on >= 0; b_on = b_on - 1) begin
            if (act_on[b_on]) begin
                act_first = b_on[2:0];
                if (b_on[2:0] > bit_idx) begin
                    act_next = b_on[2:0];
                    act_end  = 1'b0;
                end
            end
        end
    end

    // Per-column zero-skip detection & FSM control strobes for 16x cim_col_slice
    logic [CIM_COLS-1:0] w_col_nz_vec;
    logic                w_plane_nz;
    logic                skip_act_plane;
    logic                skip_w_plane;
    logic                do_acc_clr;
    logic                do_compute;
    logic                do_capture;
    logic                adc_ready;
    logic                do_adc_acc;

    assign w_plane_nz     = |w_col_nz_vec;
    assign skip_act_plane = cfg_latched[8] && !act_plane_nz;
    assign skip_w_plane   = cfg_latched[8] && sar_en_latched && bitsliced_latched && !w_plane_nz;

    // Analog path. Up to three planes are in flight: the one bit_idx / wbit_idx select, whose
    // weights are being encoded, the one in the ADCs (conv_*), and the one whose codes are
    // captured and get added next (capt_*). They all move on phys_ready, the last cycle of a
    // conversion, so nothing in the array switches while the ADCs evaluate. The exception is the
    // search past empty weight planes. It runs in the background, except in quiet mode.
    //
    // For each weight bit, all activation bits are visited before moving on. The 256 weight wires
    // and the 16 flip flags then stay put for up to 8 conversions.
    logic       phys_select;    // The selected plane has not been taken or skipped yet
    logic       phys_take;      // The ADCs take the selected plane on this clock edge
    logic       phys_step;      // Move on to the next plane
    logic       phys_last;      // The selected plane is the last one
    logic [2:0] conv_bit_idx, conv_wbit_idx;
    logic [2:0] capt_bit_idx, capt_wbit_idx;
    logic [4:0] capt_pop;
    assign phys_select = use_phys_active && ((state == ST_PRECHARGE) || (state == ST_COMPUTE));
    assign phys_start  = phys_select && (act_on != 8'd0) && !skip_w_plane;
    assign phys_take   = phys_start && phys_ready;
    assign phys_step   = phys_take || (phys_select && !phys_start && (phys_ready || !quiet_eval_en));
    assign phys_last   = (act_on == 8'd0) || ((wbit_idx == wgt_max_bit) && (skip_w_plane || act_end));

    assign do_acc_clr     = (state == ST_PRECHARGE) && !accum_latched;
    assign do_compute     = use_phys_active ? phys_take
                                            : ((state == ST_COMPUTE) && !skip_act_plane && !skip_w_plane);
    assign do_capture     = phys_busy && phys_ready;
    assign adc_ready      = !sar_start && sar_all_eoc; // Behavioural ADC model only
    assign do_adc_acc     = use_phys_active ? phys_done : ((state == ST_WAIT_ADC) && adc_ready);

    // Bit position and popcount of the plane being accumulated
    logic [2:0] acc_bit_idx, acc_wbit_idx;
    logic [4:0] acc_pop;
    assign acc_bit_idx  = use_phys_active ? capt_bit_idx  : bit_idx;
    assign acc_wbit_idx = use_phys_active ? capt_wbit_idx : wbit_idx;
    assign acc_pop      = use_phys_active ? capt_pop      : act_pop_r;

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
                    wire icg_en = wr_ldw_en && (wr_grp == GP_GRP) && (wr_bank == GB_IDX) && (wr_row == GR_IDX);
                    cim_icg_cell u_w_icg (
                        .clk  (clk),
                        .en   (icg_en),
                        .gclk (w_gclk_pair[gp][gb_icg*CIM_ROWS + gr_icg])
                    );
                end
            end
        end
    endgenerate

    // 16x Synthesizable Column Slices (real WFS popcount/XOR + recovery/shift/acc!)
    logic signed [31:0] acc [0:CIM_COLS-1];

    genvar gc;
    generate
        for (gc = 0; gc < CIM_COLS; gc = gc + 1) begin : gen_col
            localparam int GP_IDX = gc / 2;
            logic signed [7:0] col_wr_byte;

            assign col_wr_byte = $signed(wr_data[gc[1:0]*8 +: 8]);

            cim_col_slice #(.USE_PHYS_CIM_BANK(USE_PHYS_CIM_BANK)) u_col (
                .clk               (clk),
                .rst_n             (rst_n),
                .w_gclk_flat       (w_gclk_pair[GP_IDX]),
                .wr_byte           (col_wr_byte),
                .bank_latched      (bank_latched),
                .bit_idx           (bit_idx),
                .wbit_idx          (wbit_idx),
                .act_max_bit       (act_max_bit),
                .wgt_max_bit       (wgt_max_bit),
                .cfg_latched       (cfg_latched[8:0]),
                .sar_en_latched    (sar_en_latched),
                .bitsliced_latched (bitsliced_latched),
                .wfs_latched       (wfs_latched),
                .use_phys_active   (use_phys_active),
                .do_acc_clr        (do_acc_clr),
                .do_compute        (do_compute),
                .do_capture        (do_capture),
                .do_adc_acc        (do_adc_acc),
                .act_bit_vec       (act_tree_vec),
                .acc_bit_idx       (acc_bit_idx),
                .acc_wbit_idx      (acc_wbit_idx),
                .acc_pop           (acc_pop),
                .phys_q_col        (phys_q_flat[gc*4 +: 4]),
                .sar_cal_col       (sar_cal_flat[gc*32 +: 32]),
                .w_col_nz          (w_col_nz_vec[gc]),
                .phys_w_col        (phys_w_plane[gc*16 +: 16]),
                .bl_charge_col     (bl_charge_flat[gc*32 +: 32]),
                .acc_out           (acc[gc])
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

    // Optional physical 4x cim_bank_16x4 analog array wrapper
    generate
        if (USE_PHYS_CIM_BANK) begin : gen_phys_cim
            cim_analog_16x16_wrap u_phys_cim (
                .clk            (clk),
                .rst_n          (rst_n),
                .start          (phys_start),
                .act_in         (act_bit_vec),
                .w_in_flat      (phys_w_plane),
                .ready          (phys_ready),
                .busy           (phys_busy),
                .done           (phys_done),
                .eval_quiet     (phys_eval_quiet),
                .q_out_flat     (phys_q_flat),
                .timeout_vec    (phys_timeout_vec)
            );
        end else begin : gen_behav_cim
            assign phys_ready       = 1'b0;
            assign phys_busy        = 1'b0;
            assign phys_done        = 1'b0;
            assign phys_eval_quiet  = 1'b0;
            assign phys_q_flat      = 64'd0;
            assign phys_timeout_vec = 16'd0;
        end
    endgenerate

    // Main CIM Control FSM
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state               <= ST_IDLE;
            bit_idx             <= 3'd0;
            wbit_idx            <= 3'd0;
            bank_latched        <= 3'd0;
            accum_latched       <= 1'b0;
            cfg_latched         <= 11'd0;
            sar_en_latched      <= 1'b0;
            bitsliced_latched   <= 1'b0;
            wfs_latched         <= 1'b0;
            act_pop_r           <= 5'd0;
            conv_bit_idx        <= 3'd0;
            conv_wbit_idx       <= 3'd0;
            capt_bit_idx        <= 3'd0;
            capt_wbit_idx       <= 3'd0;
            capt_pop            <= 5'd0;
            cim_done            <= 1'b0;
            sar_start           <= 1'b0;
            phys_timeout_sticky <= 16'd0;
            for (r_ff = 0; r_ff < CIM_ROWS; r_ff = r_ff + 1) begin
                act_buf[r_ff] <= 8'd0;
            end
        end else begin
            cim_done   <= 1'b0;
            sar_start  <= 1'b0;

            // Atomic sticky timeout update: clears on new CIM.MAC, applies MMIO W1C, and
            // simultaneously latches the timeout bits of the plane being accumulated (zero lost W1C!)
            if ((state == ST_IDLE) && wr_active && cmd_valid && (wr_op == CIM_MAC)) begin
                phys_timeout_sticky <= 16'd0;
            end else begin
                phys_timeout_sticky <= (phys_timeout_sticky & ~(phys_timeout_clr ? phys_timeout_clr_mask : 16'd0))
                                       | (phys_done ? phys_timeout_vec : 16'd0);
            end

            if (do_compute) begin
                act_pop_r     <= act_pop_comb;
                conv_bit_idx  <= bit_idx;
                conv_wbit_idx <= wbit_idx;
            end
            if (do_capture) begin
                capt_pop      <= act_pop_r;
                capt_bit_idx  <= conv_bit_idx;
                capt_wbit_idx <= conv_wbit_idx;
            end

            if (phys_select) begin
                if (phys_step) begin
                    if (skip_w_plane || act_end) begin
                        bit_idx  <= act_first;
                        wbit_idx <= wbit_idx + 3'd1;
                    end else begin
                        bit_idx  <= act_next;
                    end
                end
                // After the last plane, wait for the ADCs unless they are finishing or idle
                if (!(phys_step && phys_last))      state <= ST_COMPUTE;
                else if (phys_take || !phys_ready) state <= ST_WAIT_ADC;
                else                               state <= ST_LATCH;
            end else case (state)
                ST_IDLE: begin
                    if (wr_lda_en) begin
                        act_buf[{wr_grp, 2'd0}] <= wr_data[7:0];
                        act_buf[{wr_grp, 2'd1}] <= wr_data[15:8];
                        act_buf[{wr_grp, 2'd2}] <= wr_data[23:16];
                        act_buf[{wr_grp, 2'd3}] <= wr_data[31:24];
                    end else if (wr_active && cmd_valid && (wr_op == CIM_MAC)) begin
                        bank_latched      <= cmd_bank;
                        accum_latched     <= cmd_accum;
                        cfg_latched       <= cfg_reg[10:0];
                        sar_en_latched    <= sar_enable;
                        bitsliced_latched <= bitsliced_1b;
                        wfs_latched       <= wfs_enable;
                        bit_idx           <= (USE_PHYS_CIM_BANK && sar_enable && bitsliced_1b && wfs_enable) ? act_first : 3'd0;
                        wbit_idx          <= 3'd0;
                        state             <= ST_PRECHARGE;
                    end
                end

                ST_PRECHARGE: begin
                    bit_idx  <= 3'd0;
                    wbit_idx <= 3'd0;
                    state    <= ST_COMPUTE;
                end

                ST_COMPUTE: begin
                    if (skip_act_plane) begin
                        wbit_idx <= 3'd0;
                        if (bit_idx == act_max_bit) state <= ST_LATCH;
                        else                        bit_idx <= bit_idx + 3'd1;
                    end else if (skip_w_plane) begin
                        if (wbit_idx == wgt_max_bit) begin
                            wbit_idx <= 3'd0;
                            if (bit_idx == act_max_bit) state <= ST_LATCH;
                            else                        bit_idx <= bit_idx + 3'd1;
                        end else begin
                            wbit_idx <= wbit_idx + 3'd1;
                        end
                    end else begin
                        if (sar_en_latched) begin
                            sar_start <= 1'b1;
                            state     <= ST_WAIT_ADC;
                        end else if (bit_idx == act_max_bit) begin
                            state <= ST_LATCH;
                        end else begin
                            bit_idx <= bit_idx + 3'd1;
                        end
                    end
                end

                ST_WAIT_ADC: begin
                    if (use_phys_active) begin
                        if (phys_ready) state <= ST_LATCH; // The last plane's codes are added there
                    end else if (adc_ready) begin
                        if (bitsliced_latched) begin
                            if (wbit_idx == wgt_max_bit) begin
                                wbit_idx <= 3'd0;
                                if (bit_idx == act_max_bit) begin
                                    state <= ST_LATCH;
                                end else begin
                                    bit_idx <= bit_idx + 3'd1;
                                    state   <= ST_COMPUTE;
                                end
                            end else begin
                                wbit_idx <= wbit_idx + 3'd1;
                                state    <= ST_COMPUTE;
                            end
                        end else begin
                            if (bit_idx == act_max_bit) begin
                                state <= ST_LATCH;
                            end else begin
                                bit_idx <= bit_idx + 3'd1;
                                state   <= ST_COMPUTE;
                            end
                        end
                    end
                end

                ST_LATCH: begin
                    cim_done <= 1'b1;
                    state    <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

    // Column readout path (raw int32 or shifted + int8 saturated)
    logic signed [31:0] raw_acc;
    logic signed [31:0] shifted_acc;
    logic               cpu_reads;
    assign cpu_reads = cmd_valid && (cmd_op == CIM_RD);
    assign res_gnt   = res_req && !cpu_reads && (state == ST_IDLE);
    assign raw_acc   = acc[(res_req && !cpu_reads) ? res_col : cmd_col];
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

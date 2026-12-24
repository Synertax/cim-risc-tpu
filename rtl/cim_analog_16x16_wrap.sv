`timescale 1ns/1ps
// =============================================================================
// Module: cim_analog_16x16_wrap
// Description: Synthesizable 16x16 Physical Analog CIM Controller & Timeout
//              Wrapper instantiating 4x committee-verified Sky130A Hard IP
//              macros (cim_bank_16x4 -> 16 columns x 16 rows).
//
// One plane takes 3 cycles, and a new one can start on the edge that ends the
// last. Times in ns at the 28.0 ns SoC clock:
//
//            0             28            56            84 = 0 of the next plane
//   state    |   ST_PRE    |  ST_EVAL0   |  ST_EVAL1   |
//   PRE      _______/~~~~~~\__________________________________/~~~~~~\____
//                   14                                        98
//   ACT, W   X================== held =================X
//   Q, EOC                       converting      valid X captured, then cleared after 98
//
// Silicon & Committee Signoff Rules Enforced (limits are the macro's slow corner):
//   1. PRE high for half a cycle, 14.0 ns (>= 4.50 ns min_pulse_width_high).
//   2. ACT[15:0] & W[255:0] load 28.0 ns before PRE falls (>= 1.05 ns setup) and
//      hold for 56.0 ns after it (>= 28.10 ns hold_falling), so the unlatched
//      bitcells never see them move during a conversion.
//   3. Q and EOC are captured 56.0 ns after PRE falls (> 27.60 ns worst-case ss
//      +5sigma t_EOC). A column without EOC reads 4'd15 with timeout_vec[c]=1.
//   4. Non-overlapping capture and clear: PRE rising clears Q and EOC, in as
//      little as 0.52 ns in the fast corner. It rises 14.0 ns after the edge that
//      captures them, so the clear cannot race the capture flops.
//   5. Dedicated High-Drive Buffer Trees (SYNTHESIS):
//      - PRE: and2b_4 gate -> clkbuf_8 root -> 4x per-bank clkbuf_4 (0.085 pF/bank,
//        < 0.30 ns slew << 1.00 ns PRE max_transition).
//      - ACT[15:0]: act_r[r] -> 4x per-bank buf_4 (0.055 pF/bank,
//        < 0.25 ns slew << 1.50 ns max_transition).
// =============================================================================
module cim_analog_16x16_wrap (
    input  logic         clk,
    input  logic         rst_n,

    input  logic         start,          // Convert act_in / w_in_flat. Taken when ready is high
    input  logic [15:0]  act_in,         // 16-row 1-bit activation plane
    input  logic [255:0] w_in_flat,      // 16 cols x 16 rows WFS-encoded weights (col c = [c*16 +: 16])

    output logic         ready,          // Idle, or in the last cycle of a conversion
    output logic         busy,
    output logic         done,           // 1-cycle pulse: use q_out_flat / timeout_vec now. Only while ready
    output logic         eval_quiet,     // This cycle ends on an edge that should be free of digital switching
    output logic [63:0]  q_out_flat,     // 16 cols x 4-bit quantized ADC code (col c = [c*4 +: 4])
    output logic [15:0]  timeout_vec     // 1 per column that hit EOC timeout clamp
);
    localparam logic [1:0] ST_IDLE  = 2'd0;
    localparam logic [1:0] ST_PRE   = 2'd1;
    localparam logic [1:0] ST_EVAL0 = 2'd2;
    localparam logic [1:0] ST_EVAL1 = 2'd3;

    (* fsm_encoding = "binary" *) logic [1:0] state;
    logic         pre_r;
    logic         pre_guard_r;
    logic         q_valid;
    logic [15:0]  act_r;
    logic [255:0] w_r;

    wire [3:0]  bank_pre;
    wire [63:0] bank_act_flat;
    wire [63:0] bank_q_flat;
    wire [15:0] bank_eoc;

    assign ready = (state == ST_IDLE) || (state == ST_EVAL1);
    assign busy  = (state != ST_IDLE);
    assign done  = q_valid && ready;
    // Gate digital clocks on the edge where PRE falls (ending ST_PRE) and on the
    // mid-integration edge (ending ST_EVAL0) so integration runs silently.
    assign eval_quiet = !ready;

    // -------------------------------------------------------------------------
    // PRE falls with pre_r but rises half a cycle later, when pre_guard_r lets
    // go. The two switch on opposite clock edges, so the gate cannot glitch.
    // -------------------------------------------------------------------------
    always_ff @(negedge clk or negedge rst_n) begin
        if (!rst_n) pre_guard_r <= 1'b0;
        else        pre_guard_r <= !pre_r;
    end

    // -------------------------------------------------------------------------
    // Dedicated High-Drive PRE & ACT[15:0] Buffer Trees (Zero Slew/Cap DRVs)
    // -------------------------------------------------------------------------
    (* keep *) wire pre_gated;
`ifdef SYNTHESIS
    (* keep *) wire pre_root_buf;
    (* keep *) sky130_fd_sc_hd__and2b_4 u_pre_gate (
        .A_N (pre_guard_r),
        .B   (pre_r),
        .X   (pre_gated)
    );
    (* keep *) sky130_fd_sc_hd__clkbuf_8 u_pre_root_buf (
        .A (pre_gated),
        .X (pre_root_buf)
    );
`else
    assign pre_gated = pre_r && !pre_guard_r;
`endif

    // -------------------------------------------------------------------------
    // Instantiate 4x verified Sky130A cim_bank_16x4 Hard IP Macros (16 columns)
    // -------------------------------------------------------------------------
    genvar gb;
    generate
        for (gb = 0; gb < 4; gb = gb + 1) begin : gen_cim_bank
            localparam int C0 = gb * 4 + 0;
            localparam int C1 = gb * 4 + 1;
            localparam int C2 = gb * 4 + 2;
            localparam int C3 = gb * 4 + 3;

`ifdef SYNTHESIS
            genvar gr;
            (* keep *) sky130_fd_sc_hd__clkbuf_4 u_pre_bank_buf (
                .A (pre_root_buf),
                .X (bank_pre[gb])
            );
            for (gr = 0; gr < 16; gr = gr + 1) begin : gen_act_buf
                (* keep *) sky130_fd_sc_hd__buf_4 u_act_bank_buf (
                    .A (act_r[gr]),
                    .X (bank_act_flat[gb*16 + gr])
                );
            end
`else
            assign bank_pre[gb] = pre_gated;
            assign bank_act_flat[gb*16 +: 16] = act_r;
`endif

            cim_bank_16x4 u_bank (
                .PRE(bank_pre[gb]),
                .ACT0 (bank_act_flat[gb*16+0]),  .ACT1 (bank_act_flat[gb*16+1]),
                .ACT2 (bank_act_flat[gb*16+2]),  .ACT3 (bank_act_flat[gb*16+3]),
                .ACT4 (bank_act_flat[gb*16+4]),  .ACT5 (bank_act_flat[gb*16+5]),
                .ACT6 (bank_act_flat[gb*16+6]),  .ACT7 (bank_act_flat[gb*16+7]),
                .ACT8 (bank_act_flat[gb*16+8]),  .ACT9 (bank_act_flat[gb*16+9]),
                .ACT10(bank_act_flat[gb*16+10]), .ACT11(bank_act_flat[gb*16+11]),
                .ACT12(bank_act_flat[gb*16+12]), .ACT13(bank_act_flat[gb*16+13]),
                .ACT14(bank_act_flat[gb*16+14]), .ACT15(bank_act_flat[gb*16+15]),

                .C0_W0 (w_r[C0*16+0]),  .C0_W1 (w_r[C0*16+1]),  .C0_W2 (w_r[C0*16+2]),  .C0_W3 (w_r[C0*16+3]),
                .C0_W4 (w_r[C0*16+4]),  .C0_W5 (w_r[C0*16+5]),  .C0_W6 (w_r[C0*16+6]),  .C0_W7 (w_r[C0*16+7]),
                .C0_W8 (w_r[C0*16+8]),  .C0_W9 (w_r[C0*16+9]),  .C0_W10(w_r[C0*16+10]), .C0_W11(w_r[C0*16+11]),
                .C0_W12(w_r[C0*16+12]), .C0_W13(w_r[C0*16+13]), .C0_W14(w_r[C0*16+14]), .C0_W15(w_r[C0*16+15]),

                .C1_W0 (w_r[C1*16+0]),  .C1_W1 (w_r[C1*16+1]),  .C1_W2 (w_r[C1*16+2]),  .C1_W3 (w_r[C1*16+3]),
                .C1_W4 (w_r[C1*16+4]),  .C1_W5 (w_r[C1*16+5]),  .C1_W6 (w_r[C1*16+6]),  .C1_W7 (w_r[C1*16+7]),
                .C1_W8 (w_r[C1*16+8]),  .C1_W9 (w_r[C1*16+9]),  .C1_W10(w_r[C1*16+10]), .C1_W11(w_r[C1*16+11]),
                .C1_W12(w_r[C1*16+12]), .C1_W13(w_r[C1*16+13]), .C1_W14(w_r[C1*16+14]), .C1_W15(w_r[C1*16+15]),

                .C2_W0 (w_r[C2*16+0]),  .C2_W1 (w_r[C2*16+1]),  .C2_W2 (w_r[C2*16+2]),  .C2_W3 (w_r[C2*16+3]),
                .C2_W4 (w_r[C2*16+4]),  .C2_W5 (w_r[C2*16+5]),  .C2_W6 (w_r[C2*16+6]),  .C2_W7 (w_r[C2*16+7]),
                .C2_W8 (w_r[C2*16+8]),  .C2_W9 (w_r[C2*16+9]),  .C2_W10(w_r[C2*16+10]), .C2_W11(w_r[C2*16+11]),
                .C2_W12(w_r[C2*16+12]), .C2_W13(w_r[C2*16+13]), .C2_W14(w_r[C2*16+14]), .C2_W15(w_r[C2*16+15]),

                .C3_W0 (w_r[C3*16+0]),  .C3_W1 (w_r[C3*16+1]),  .C3_W2 (w_r[C3*16+2]),  .C3_W3 (w_r[C3*16+3]),
                .C3_W4 (w_r[C3*16+4]),  .C3_W5 (w_r[C3*16+5]),  .C3_W6 (w_r[C3*16+6]),  .C3_W7 (w_r[C3*16+7]),
                .C3_W8 (w_r[C3*16+8]),  .C3_W9 (w_r[C3*16+9]),  .C3_W10(w_r[C3*16+10]), .C3_W11(w_r[C3*16+11]),
                .C3_W12(w_r[C3*16+12]), .C3_W13(w_r[C3*16+13]), .C3_W14(w_r[C3*16+14]), .C3_W15(w_r[C3*16+15]),

                .C0_Q3(bank_q_flat[C0*4+3]), .C0_Q2(bank_q_flat[C0*4+2]),
                .C0_Q1(bank_q_flat[C0*4+1]), .C0_Q0(bank_q_flat[C0*4+0]), .C0_EOC(bank_eoc[C0]),

                .C1_Q3(bank_q_flat[C1*4+3]), .C1_Q2(bank_q_flat[C1*4+2]),
                .C1_Q1(bank_q_flat[C1*4+1]), .C1_Q0(bank_q_flat[C1*4+0]), .C1_EOC(bank_eoc[C1]),

                .C2_Q3(bank_q_flat[C2*4+3]), .C2_Q2(bank_q_flat[C2*4+2]),
                .C2_Q1(bank_q_flat[C2*4+1]), .C2_Q0(bank_q_flat[C2*4+0]), .C2_EOC(bank_eoc[C2]),

                .C3_Q3(bank_q_flat[C3*4+3]), .C3_Q2(bank_q_flat[C3*4+2]),
                .C3_Q1(bank_q_flat[C3*4+1]), .C3_Q0(bank_q_flat[C3*4+0]), .C3_EOC(bank_eoc[C3])
            );
        end
    endgenerate

    logic load_en;
    assign load_en = ready && start;

    // -------------------------------------------------------------------------
    // Synchronous Precharge / 2-Cycle Eval / Capture FSM
    // -------------------------------------------------------------------------
    integer c;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= ST_IDLE;
            pre_r       <= 1'b1;
            act_r       <= 16'd0;
            w_r         <= 256'd0;
            q_valid     <= 1'b0;
            q_out_flat  <= 64'd0;
            timeout_vec <= 16'd0;
        end else begin
            if (load_en) begin
                act_r <= act_in;
                w_r   <= w_in_flat;
            end
            if (ready) q_valid <= (state == ST_EVAL1);

            case (state)
                ST_IDLE: begin
                    if (start) state <= ST_PRE;
                end

                ST_PRE: begin
                    pre_r <= 1'b0;
                    state <= ST_EVAL0;
                end

                ST_EVAL0: begin
                    state <= ST_EVAL1;
                end

                // Capture Q & EOC. PRE is still low and stays low for another half cycle.
                ST_EVAL1: begin
                    for (c = 0; c < 16; c = c + 1) begin
`ifndef SYNTHESIS
                        if (bank_eoc[c] === 1'bx || bank_eoc[c] === 1'bz) begin
                            q_out_flat[c*4 +: 4] <= 4'bxxxx;
                            timeout_vec[c]       <= 1'bx;
                        end else
`endif
                        if (bank_eoc[c]) begin
                            q_out_flat[c*4 +: 4] <= bank_q_flat[c*4 +: 4];
                            timeout_vec[c]       <= 1'b0;
                        end else begin
                            q_out_flat[c*4 +: 4] <= 4'd15;
                            timeout_vec[c]       <= 1'b1;
                        end
                    end
                    pre_r <= 1'b1;
                    state <= start ? ST_PRE : ST_IDLE;
                end
            endcase
        end
    end

endmodule : cim_analog_16x16_wrap

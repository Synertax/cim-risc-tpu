`timescale 1ns/1ps
// =============================================================================
// Module: cim_analog_16x16_wrap
// Description: Synthesizable 16x16 Physical Analog CIM Controller & Timeout
//              Wrapper instantiating 4x committee-verified Sky130A Hard IP
//              macros (cim_bank_16x4 -> 16 columns x 16 rows).
//
// Silicon & Committee Signoff Rules Enforced (28.0 ns SoC Clock):
//   1. ST_PRE   (1 cycle = 28.0 ns): PRE=1 (>= 4.50 ns min_pulse_width_high),
//      latches ACT[15:0] & W[255:0] (>= 1.05 ns setup before PRE falling edge).
//   2. ST_EVAL0 + ST_EVAL1 (2 cycles = 56.0 ns): PRE=0 (>= 28.70 ns
//      min_pulse_width_low), ACT & W held 100% frozen (84.0 ns total PRE=0
//      window >> 28.10 ns hold_falling; zero unlatched bitcell CBL corruption).
//   3. Non-Overlapping Capture + Rearm (Eliminates Same-Edge PRE^ Clear Race):
//      - On ST_EVAL1 -> ST_REARM (56.0 ns > 27.60 ns worst-case ss +5sigma t_EOC):
//        captures Q[3:0] for every column with EOC=1 (clamping EOC=0 stalled
//        columns to 4'd15 with timeout_vec[c]=1) while KEEPING PRE=0!
//      - On ST_REARM -> ST_IDLE (+28.0 ns later): drives PRE<=1'b1 and pulses
//        done<=1'b1, providing a full +28.0 ns non-overlapping guardband
//        between capture and the PRE rising async clear arc.
//   4. Dedicated High-Drive Buffer Trees (SYNTHESIS):
//      - PRE: pre_r -> clkbuf_8 root -> 4x per-bank clkbuf_4 (0.085 pF/bank,
//        < 0.30 ns slew << 1.00 ns PRE max_transition).
//      - ACT[15:0]: act_r[r] -> 4x per-bank buf_4 (0.055 pF/bank,
//        < 0.25 ns slew << 1.50 ns max_transition).
// =============================================================================
module cim_analog_16x16_wrap (
    input  logic         clk,
    input  logic         rst_n,

    input  logic         start,          // 1-cycle start pulse when !busy
    input  logic [15:0]  act_in,         // 16-row 1-bit activation plane
    input  logic [255:0] w_in_flat,      // 16 cols x 16 rows WFS-encoded weights (col c = [c*16 +: 16])
    input  wire          fast_eval_1cyc = 1'b0, // 1=capture Q/EOC after 1 eval cycle (28 ns)

    output logic         busy,
    output logic         done,           // 1-cycle completion pulse (ST_REARM -> ST_IDLE)
    output logic         eval_done,      // High during ST_REARM (Q/timeout_vec latched, PRE=0)
    output logic         eval_quiet,     // High during ST_EVAL0 / ST_EVAL1 integration window
    output logic [63:0]  q_out_flat,     // 16 cols x 4-bit quantized ADC code (col c = [c*4 +: 4])
    output logic [15:0]  timeout_vec     // 1 per column that hit EOC timeout clamp
);
    localparam logic [2:0] ST_IDLE  = 3'd0;
    localparam logic [2:0] ST_PRE   = 3'd1;
    localparam logic [2:0] ST_EVAL0 = 3'd2;
    localparam logic [2:0] ST_EVAL1 = 3'd3;
    localparam logic [2:0] ST_REARM = 3'd4;

    (* fsm_encoding = "binary" *) logic [2:0] state;
    logic         pre_r;
    logic [15:0]  act_r;
    logic [255:0] w_r;

    wire [3:0]  bank_pre;
    wire [63:0] bank_act_flat;
    wire [63:0] bank_q_flat;
    wire [15:0] bank_eoc;

    assign busy       = (state != ST_IDLE);
    assign eval_done  = (state == ST_REARM);
    // Gate digital clocks on the edge BEFORE PRE falls (ST_PRE) and, in 2-cycle mode,
    // on the mid-integration edge (ST_EVAL0) so integration runs silently.
    assign eval_quiet = (state == ST_PRE) || ((state == ST_EVAL0) && !fast_eval_1cyc);

    // -------------------------------------------------------------------------
    // Dedicated High-Drive PRE & ACT[15:0] Buffer Trees (Zero Slew/Cap DRVs)
    // -------------------------------------------------------------------------
`ifdef SYNTHESIS
    (* keep *) wire pre_root_buf;
    (* keep *) sky130_fd_sc_hd__clkbuf_8 u_pre_root_buf (
        .A (pre_r),
        .X (pre_root_buf)
    );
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
            assign bank_pre[gb] = pre_r;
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
    assign load_en = (state == ST_IDLE) && start;

    // -------------------------------------------------------------------------
    // Synchronous Precharge / 2-Cycle Eval / Non-Overlapping Capture & Rearm FSM
    // -------------------------------------------------------------------------
    integer c;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= ST_IDLE;
            pre_r       <= 1'b1;
            act_r       <= 16'd0;
            w_r         <= 256'd0;
            done        <= 1'b0;
            q_out_flat  <= 64'd0;
            timeout_vec <= 16'd0;
        end else begin
            done <= 1'b0;
            if (load_en) begin
                act_r <= act_in;
                w_r   <= w_in_flat;
            end
            case (state)
                ST_IDLE: begin
                    pre_r <= 1'b1;
                    if (start) begin
                        state <= ST_PRE;
                    end
                end

                // Hold PRE=1 for 1 full 28 ns cycle with settled ACT/W -> satisfies min_pulse_width_high & setup_falling
                ST_PRE: begin
                    pre_r <= 1'b0;
                    state <= ST_EVAL0;
                end

                // Eval cycle 1 (28 ns of PRE=0; ACT/W strictly frozen)
                ST_EVAL0: begin
                    pre_r <= 1'b0;
                    if (fast_eval_1cyc) begin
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
                        state <= ST_REARM;
                    end else begin
                        state <= ST_EVAL1;
                    end
                end

                // Eval cycle 2 end (56 ns elapsed > 27.60 ns worst-case ss +5sigma t_EOC):
                // Capture Q & EOC while KEEPING PRE=0 (zero same-edge PRE^ async clear race!)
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
                    pre_r <= 1'b0;
                    state <= ST_REARM;
                end

                // Non-overlapping PRE^ rearm (+28 ns after capture): assert PRE=1 and pulse done
                ST_REARM: begin
                    pre_r <= 1'b1;
                    done  <= 1'b1;
                    state <= ST_IDLE;
                end

                default: begin
                    pre_r <= 1'b1;
                    state <= ST_IDLE;
                end
            endcase
        end
    end

endmodule : cim_analog_16x16_wrap

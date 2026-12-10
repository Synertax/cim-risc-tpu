`timescale 1ns / 1ps
// Behavioral & Timing-Accurate Co-Simulation Model for cim_col_adc (Sky130A Hard Macro)
// Silicon-accurate rules enforced:
//   - PRE=1: precharge & async reset (Q3..Q0 = 0, EOC = 0)
//   - ACT0..15 & W0..15 are UNLATCHED combinational inputs: changing ACT or W while PRE=0
//     corrupts CBL mid-conversion -> model immediately drives Q/EOC to X and flags $error!
//   - WFS verified operating range (k=0..8): exact Q[3:0]=k, EOC rises at T_CONV_BASE_NS + k*T_CONV_STEP_NS
//   - Extended range (k=9..12): outside verified WFS RC-PEX spec -> outputs X (requires WFS encoding!)
//   - Headroom saturation (k=13..15): pMOS comparator stalls -> EOC stays 0 (requires RTL timeout!)
module cim_col_adc #(
  parameter real T_CONV_BASE_NS = 22.40,
  parameter real T_CONV_STEP_NS = 0.426,
  parameter real T_RESET_NS     = 1.20,
  parameter integer SILENCE_VIOL_MSG = 0
) (
`ifdef USE_POWER_PINS
  inout wire VDD,
  inout wire VSS,
`endif
  input  wire PRE,
  input  wire ACT0,
  input  wire ACT1,
  input  wire ACT2,
  input  wire ACT3,
  input  wire ACT4,
  input  wire ACT5,
  input  wire ACT6,
  input  wire ACT7,
  input  wire ACT8,
  input  wire ACT9,
  input  wire ACT10,
  input  wire ACT11,
  input  wire ACT12,
  input  wire ACT13,
  input  wire ACT14,
  input  wire ACT15,
  input  wire W0,
  input  wire W1,
  input  wire W2,
  input  wire W3,
  input  wire W4,
  input  wire W5,
  input  wire W6,
  input  wire W7,
  input  wire W8,
  input  wire W9,
  input  wire W10,
  input  wire W11,
  input  wire W12,
  input  wire W13,
  input  wire W14,
  input  wire W15,
  output reg  Q3,
  output reg  Q2,
  output reg  Q1,
  output reg  Q0,
  output reg  EOC
);
  wire [15:0] act_vec = {ACT15,ACT14,ACT13,ACT12,ACT11,ACT10,ACT9,ACT8,ACT7,ACT6,ACT5,ACT4,ACT3,ACT2,ACT1,ACT0};
  wire [15:0] w_vec   = {W15,W14,W13,W12,W11,W10,W9,W8,W7,W6,W5,W4,W3,W2,W1,W0};
  integer i;
  integer popcnt;
  real    t_dly;
  reg [3:0] q_latched;
  reg     conv_active;
  reg     input_corrupted;
  event   conv_abort;

  initial begin
    {Q3, Q2, Q1, Q0, EOC} = 5'b00000;
    conv_active = 1'b0;
    input_corrupted = 1'b0;
  end

  // Live mid-conversion stability monitor: ACT/W MUST stay stable while PRE=0!
  always @(act_vec or w_vec) begin
    if (PRE === 1'b0 && conv_active) begin
      input_corrupted = 1'b1;
      -> conv_abort;
      {Q3, Q2, Q1, Q0, EOC} <= 5'bxxxxx;
      if (!SILENCE_VIOL_MSG) $display("ERROR [%0t] cim_col_adc: ACT/W toggled while PRE=0 (unlatched bitcell CBL corruption!)", $time);
    end
  end

  always @(posedge PRE) begin
    conv_active = 1'b0;
    input_corrupted = 1'b0;
    -> conv_abort;
    #(T_RESET_NS);
    if (PRE === 1'b1) begin
      {Q3, Q2, Q1, Q0, EOC} <= 5'b00000;
    end
  end

  always @(negedge PRE) begin : conv_blk
    conv_active = 1'b1;
    input_corrupted = 1'b0;
    popcnt = 0;
    for (i = 0; i < 16; i = i + 1)
      popcnt = popcnt + ((act_vec[i] === 1'b1 && w_vec[i] === 1'b1) ? 1 : 0);
    if (popcnt <= 8) begin
      t_dly = T_CONV_BASE_NS + popcnt * T_CONV_STEP_NS;
      q_latched = popcnt[3:0];
      fork : wait_or_abort
        begin
          #(t_dly);
          if (PRE === 1'b0 && !input_corrupted) begin
            {Q3, Q2, Q1, Q0} <= q_latched;
            EOC <= 1'b1;
          end
          conv_active = 1'b0;
          disable wait_or_abort;
        end
        begin
          @(conv_abort);
          conv_active = 1'b0;
          disable wait_or_abort;
        end
      join
    end else if (popcnt <= 12) begin
      // Outside verified WFS [0..8] RC-PEX operating range -> uncharacterized (abortable on PRE=1)
      fork : wait_ext
        begin
          #(T_CONV_BASE_NS + 8.0 * T_CONV_STEP_NS);
          if (PRE === 1'b0 && !input_corrupted) {Q3, Q2, Q1, Q0, EOC} <= 5'bxxxxx;
          conv_active = 1'b0;
          disable wait_ext;
        end
        begin
          @(conv_abort);
          conv_active = 1'b0;
          disable wait_ext;
        end
      join
    end
    // k=13..15: exceeds pMOS comparator headroom -> EOC remains 0 (matches SPICE!)
  end
endmodule

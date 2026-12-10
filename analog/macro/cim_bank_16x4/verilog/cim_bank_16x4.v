`timescale 1ns / 1ps
// Behavioral & Timing-Accurate Co-Simulation Model for cim_bank_16x4 (4x tiled cim_col_adc)
module cim_bank_16x4 #(
  parameter real T_CONV_BASE_NS = 22.96,
  parameter real T_CONV_STEP_NS = 0.440,
  parameter real T_RESET_NS     = 1.25,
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
  input  wire C0_W0,
  input  wire C0_W1,
  input  wire C0_W2,
  input  wire C0_W3,
  input  wire C0_W4,
  input  wire C0_W5,
  input  wire C0_W6,
  input  wire C0_W7,
  input  wire C0_W8,
  input  wire C0_W9,
  input  wire C0_W10,
  input  wire C0_W11,
  input  wire C0_W12,
  input  wire C0_W13,
  input  wire C0_W14,
  input  wire C0_W15,
  input  wire C1_W0,
  input  wire C1_W1,
  input  wire C1_W2,
  input  wire C1_W3,
  input  wire C1_W4,
  input  wire C1_W5,
  input  wire C1_W6,
  input  wire C1_W7,
  input  wire C1_W8,
  input  wire C1_W9,
  input  wire C1_W10,
  input  wire C1_W11,
  input  wire C1_W12,
  input  wire C1_W13,
  input  wire C1_W14,
  input  wire C1_W15,
  input  wire C2_W0,
  input  wire C2_W1,
  input  wire C2_W2,
  input  wire C2_W3,
  input  wire C2_W4,
  input  wire C2_W5,
  input  wire C2_W6,
  input  wire C2_W7,
  input  wire C2_W8,
  input  wire C2_W9,
  input  wire C2_W10,
  input  wire C2_W11,
  input  wire C2_W12,
  input  wire C2_W13,
  input  wire C2_W14,
  input  wire C2_W15,
  input  wire C3_W0,
  input  wire C3_W1,
  input  wire C3_W2,
  input  wire C3_W3,
  input  wire C3_W4,
  input  wire C3_W5,
  input  wire C3_W6,
  input  wire C3_W7,
  input  wire C3_W8,
  input  wire C3_W9,
  input  wire C3_W10,
  input  wire C3_W11,
  input  wire C3_W12,
  input  wire C3_W13,
  input  wire C3_W14,
  input  wire C3_W15,
  output wire C0_Q3,
  output wire C0_Q2,
  output wire C0_Q1,
  output wire C0_Q0,
  output wire C0_EOC,
  output wire C1_Q3,
  output wire C1_Q2,
  output wire C1_Q1,
  output wire C1_Q0,
  output wire C1_EOC,
  output wire C2_Q3,
  output wire C2_Q2,
  output wire C2_Q1,
  output wire C2_Q0,
  output wire C2_EOC,
  output wire C3_Q3,
  output wire C3_Q2,
  output wire C3_Q1,
  output wire C3_Q0,
  output wire C3_EOC
);
  cim_col_adc #(.T_CONV_BASE_NS(T_CONV_BASE_NS), .T_CONV_STEP_NS(T_CONV_STEP_NS), .T_RESET_NS(T_RESET_NS), .SILENCE_VIOL_MSG(SILENCE_VIOL_MSG)) u_col0 (
`ifdef USE_POWER_PINS
    .VDD(VDD), .VSS(VSS),
`endif
    .PRE(PRE),
    .ACT0(ACT0), .ACT1(ACT1), .ACT2(ACT2), .ACT3(ACT3), .ACT4(ACT4), .ACT5(ACT5), .ACT6(ACT6), .ACT7(ACT7), .ACT8(ACT8), .ACT9(ACT9), .ACT10(ACT10), .ACT11(ACT11), .ACT12(ACT12), .ACT13(ACT13), .ACT14(ACT14), .ACT15(ACT15),
    .W0(C0_W0), .W1(C0_W1), .W2(C0_W2), .W3(C0_W3), .W4(C0_W4), .W5(C0_W5), .W6(C0_W6), .W7(C0_W7), .W8(C0_W8), .W9(C0_W9), .W10(C0_W10), .W11(C0_W11), .W12(C0_W12), .W13(C0_W13), .W14(C0_W14), .W15(C0_W15),
    .Q3(C0_Q3), .Q2(C0_Q2), .Q1(C0_Q1), .Q0(C0_Q0), .EOC(C0_EOC)
  );
  cim_col_adc #(.T_CONV_BASE_NS(T_CONV_BASE_NS), .T_CONV_STEP_NS(T_CONV_STEP_NS), .T_RESET_NS(T_RESET_NS), .SILENCE_VIOL_MSG(SILENCE_VIOL_MSG)) u_col1 (
`ifdef USE_POWER_PINS
    .VDD(VDD), .VSS(VSS),
`endif
    .PRE(PRE),
    .ACT0(ACT0), .ACT1(ACT1), .ACT2(ACT2), .ACT3(ACT3), .ACT4(ACT4), .ACT5(ACT5), .ACT6(ACT6), .ACT7(ACT7), .ACT8(ACT8), .ACT9(ACT9), .ACT10(ACT10), .ACT11(ACT11), .ACT12(ACT12), .ACT13(ACT13), .ACT14(ACT14), .ACT15(ACT15),
    .W0(C1_W0), .W1(C1_W1), .W2(C1_W2), .W3(C1_W3), .W4(C1_W4), .W5(C1_W5), .W6(C1_W6), .W7(C1_W7), .W8(C1_W8), .W9(C1_W9), .W10(C1_W10), .W11(C1_W11), .W12(C1_W12), .W13(C1_W13), .W14(C1_W14), .W15(C1_W15),
    .Q3(C1_Q3), .Q2(C1_Q2), .Q1(C1_Q1), .Q0(C1_Q0), .EOC(C1_EOC)
  );
  cim_col_adc #(.T_CONV_BASE_NS(T_CONV_BASE_NS), .T_CONV_STEP_NS(T_CONV_STEP_NS), .T_RESET_NS(T_RESET_NS), .SILENCE_VIOL_MSG(SILENCE_VIOL_MSG)) u_col2 (
`ifdef USE_POWER_PINS
    .VDD(VDD), .VSS(VSS),
`endif
    .PRE(PRE),
    .ACT0(ACT0), .ACT1(ACT1), .ACT2(ACT2), .ACT3(ACT3), .ACT4(ACT4), .ACT5(ACT5), .ACT6(ACT6), .ACT7(ACT7), .ACT8(ACT8), .ACT9(ACT9), .ACT10(ACT10), .ACT11(ACT11), .ACT12(ACT12), .ACT13(ACT13), .ACT14(ACT14), .ACT15(ACT15),
    .W0(C2_W0), .W1(C2_W1), .W2(C2_W2), .W3(C2_W3), .W4(C2_W4), .W5(C2_W5), .W6(C2_W6), .W7(C2_W7), .W8(C2_W8), .W9(C2_W9), .W10(C2_W10), .W11(C2_W11), .W12(C2_W12), .W13(C2_W13), .W14(C2_W14), .W15(C2_W15),
    .Q3(C2_Q3), .Q2(C2_Q2), .Q1(C2_Q1), .Q0(C2_Q0), .EOC(C2_EOC)
  );
  cim_col_adc #(.T_CONV_BASE_NS(T_CONV_BASE_NS), .T_CONV_STEP_NS(T_CONV_STEP_NS), .T_RESET_NS(T_RESET_NS), .SILENCE_VIOL_MSG(SILENCE_VIOL_MSG)) u_col3 (
`ifdef USE_POWER_PINS
    .VDD(VDD), .VSS(VSS),
`endif
    .PRE(PRE),
    .ACT0(ACT0), .ACT1(ACT1), .ACT2(ACT2), .ACT3(ACT3), .ACT4(ACT4), .ACT5(ACT5), .ACT6(ACT6), .ACT7(ACT7), .ACT8(ACT8), .ACT9(ACT9), .ACT10(ACT10), .ACT11(ACT11), .ACT12(ACT12), .ACT13(ACT13), .ACT14(ACT14), .ACT15(ACT15),
    .W0(C3_W0), .W1(C3_W1), .W2(C3_W2), .W3(C3_W3), .W4(C3_W4), .W5(C3_W5), .W6(C3_W6), .W7(C3_W7), .W8(C3_W8), .W9(C3_W9), .W10(C3_W10), .W11(C3_W11), .W12(C3_W12), .W13(C3_W13), .W14(C3_W14), .W15(C3_W15),
    .Q3(C3_Q3), .Q2(C3_Q2), .Q1(C3_Q1), .Q0(C3_Q0), .EOC(C3_EOC)
  );
endmodule

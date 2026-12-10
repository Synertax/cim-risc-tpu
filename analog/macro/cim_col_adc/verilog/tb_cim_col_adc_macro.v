`timescale 1ns / 1ps
module tb_cim_col_adc_macro;
  reg PRE;
  reg [15:0] act_vec, w_vec;
  wire Q3, Q2, Q1, Q0, EOC;
  wire [3:0] q_bus = {Q3, Q2, Q1, Q0};
  integer k, pass_wfs, fail_cnt;
  real t_start, t_eoc;

  cim_col_adc #(.SILENCE_VIOL_MSG(1)) dut (
    .PRE(PRE),
    .ACT0(act_vec[0]), .ACT1(act_vec[1]), .ACT2(act_vec[2]), .ACT3(act_vec[3]), .ACT4(act_vec[4]), .ACT5(act_vec[5]), .ACT6(act_vec[6]), .ACT7(act_vec[7]), .ACT8(act_vec[8]), .ACT9(act_vec[9]), .ACT10(act_vec[10]), .ACT11(act_vec[11]), .ACT12(act_vec[12]), .ACT13(act_vec[13]), .ACT14(act_vec[14]), .ACT15(act_vec[15]),
    .W0(w_vec[0]), .W1(w_vec[1]), .W2(w_vec[2]), .W3(w_vec[3]), .W4(w_vec[4]), .W5(w_vec[5]), .W6(w_vec[6]), .W7(w_vec[7]), .W8(w_vec[8]), .W9(w_vec[9]), .W10(w_vec[10]), .W11(w_vec[11]), .W12(w_vec[12]), .W13(w_vec[13]), .W14(w_vec[14]), .W15(w_vec[15]),
    .Q3(Q3), .Q2(Q2), .Q1(Q1), .Q0(Q0), .EOC(EOC)
  );

  initial begin
    PRE = 1'b1; w_vec = 16'hFFFF; act_vec = 16'h0000;
    pass_wfs = 0; fail_cnt = 0;
    #10;
    for (k = 0; k <= 15; k = k + 1) begin
      if (k >= 9 && k <= 12) continue;
      PRE = 1'b1;
      act_vec = (k == 0) ? 16'h0000 : ((16'h0001 << k) - 16'h0001);
      #10;
      if (EOC !== 1'b0 || q_bus !== 4'd0) begin
        $display("FAIL reset before k=%0d", k); fail_cnt = fail_cnt + 1;
      end
      t_start = $realtime; PRE = 1'b0;
      fork : wait_eoc
        begin @(posedge EOC); t_eoc = $realtime - t_start; disable wait_eoc; end
        begin #35; t_eoc = -1.0; disable wait_eoc; end
      join
      if (k <= 8) begin
        if (EOC === 1'b1 && q_bus === k[3:0] && t_eoc < 28.0) begin
          pass_wfs = pass_wfs + 1;
          $display("PASS WFS k=%2d -> Q=%2d, t_EOC=%6.2f ns", k, q_bus, t_eoc);
        end else begin
          $display("FAIL WFS k=%2d -> EOC=%b Q=%0d t=%.2f", k, EOC, q_bus, t_eoc); fail_cnt = fail_cnt + 1;
        end
      end else begin
        if (EOC === 1'b0) $display("PASS SAT k=%2d -> EOC=0 (headroom stall)", k);
        else begin $display("FAIL SAT k=%2d", k); fail_cnt = fail_cnt + 1; end
      end
    end
    // Mid-conversion ACT toggle test -> MUST drive X!
    PRE = 1'b1; act_vec = 16'h000F; #10;
    PRE = 1'b0; #5; act_vec = 16'h00FF; #1;
    if (EOC === 1'bx && q_bus === 4'bxxxx) $display("PASS VIOL mid-conversion ACT toggle -> X-corrupted");
    else begin $display("FAIL VIOL expected X got EOC=%b Q=%b", EOC, q_bus); fail_cnt = fail_cnt + 1; end
    PRE = 1'b1; #5;
    if (EOC === 1'b0 && q_bus === 4'b0000) $display("PASS RECOV PRE=1 clears X-corruption");
    else begin $display("FAIL RECOV after PRE=1"); fail_cnt = fail_cnt + 1; end
    $display("MACRO_TB_SUMMARY: WFS=%0d/9 fails=%0d", pass_wfs, fail_cnt);
    if (pass_wfs == 9 && fail_cnt == 0) $finish; else $fatal(1);
  end
endmodule

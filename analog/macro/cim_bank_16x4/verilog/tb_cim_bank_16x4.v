`timescale 1ns / 1ps
module tb_cim_bank_16x4;
  reg PRE;
  reg [15:0] act, w0, w1, w2, w3;
  wire [3:0] q0, q1, q2, q3;
  wire eoc0, eoc1, eoc2, eoc3;
  integer fails, passes, k;
  real t0, dt;

  cim_bank_16x4 #(.SILENCE_VIOL_MSG(1)) dut (
    .PRE(PRE),
    .ACT0(act[0]), .ACT1(act[1]), .ACT2(act[2]), .ACT3(act[3]), .ACT4(act[4]), .ACT5(act[5]), .ACT6(act[6]), .ACT7(act[7]), .ACT8(act[8]), .ACT9(act[9]), .ACT10(act[10]), .ACT11(act[11]), .ACT12(act[12]), .ACT13(act[13]), .ACT14(act[14]), .ACT15(act[15]),
    .C0_W0(w0[0]), .C0_W1(w0[1]), .C0_W2(w0[2]), .C0_W3(w0[3]), .C0_W4(w0[4]), .C0_W5(w0[5]), .C0_W6(w0[6]), .C0_W7(w0[7]), .C0_W8(w0[8]), .C0_W9(w0[9]), .C0_W10(w0[10]), .C0_W11(w0[11]), .C0_W12(w0[12]), .C0_W13(w0[13]), .C0_W14(w0[14]), .C0_W15(w0[15]),
    .C1_W0(w1[0]), .C1_W1(w1[1]), .C1_W2(w1[2]), .C1_W3(w1[3]), .C1_W4(w1[4]), .C1_W5(w1[5]), .C1_W6(w1[6]), .C1_W7(w1[7]), .C1_W8(w1[8]), .C1_W9(w1[9]), .C1_W10(w1[10]), .C1_W11(w1[11]), .C1_W12(w1[12]), .C1_W13(w1[13]), .C1_W14(w1[14]), .C1_W15(w1[15]),
    .C2_W0(w2[0]), .C2_W1(w2[1]), .C2_W2(w2[2]), .C2_W3(w2[3]), .C2_W4(w2[4]), .C2_W5(w2[5]), .C2_W6(w2[6]), .C2_W7(w2[7]), .C2_W8(w2[8]), .C2_W9(w2[9]), .C2_W10(w2[10]), .C2_W11(w2[11]), .C2_W12(w2[12]), .C2_W13(w2[13]), .C2_W14(w2[14]), .C2_W15(w2[15]),
    .C3_W0(w3[0]), .C3_W1(w3[1]), .C3_W2(w3[2]), .C3_W3(w3[3]), .C3_W4(w3[4]), .C3_W5(w3[5]), .C3_W6(w3[6]), .C3_W7(w3[7]), .C3_W8(w3[8]), .C3_W9(w3[9]), .C3_W10(w3[10]), .C3_W11(w3[11]), .C3_W12(w3[12]), .C3_W13(w3[13]), .C3_W14(w3[14]), .C3_W15(w3[15]),
    .C0_Q3(q0[3]), .C0_Q2(q0[2]), .C0_Q1(q0[1]), .C0_Q0(q0[0]), .C0_EOC(eoc0),
    .C1_Q3(q1[3]), .C1_Q2(q1[2]), .C1_Q1(q1[1]), .C1_Q0(q1[0]), .C1_EOC(eoc1),
    .C2_Q3(q2[3]), .C2_Q2(q2[2]), .C2_Q1(q2[1]), .C2_Q0(q2[0]), .C2_EOC(eoc2),
    .C3_Q3(q3[3]), .C3_Q2(q3[2]), .C3_Q1(q3[1]), .C3_Q0(q3[0]), .C3_EOC(eoc3)
  );

  function [15:0] mask_k(input integer n);
    mask_k = (n == 0) ? 16'h0000 : ((16'h0001 << n) - 16'h0001);
  endfunction

  task run_vec(input integer k0, input integer k1, input integer k2, input integer k3);
    begin
      PRE = 1'b1; act = 16'hFFFF;
      w0 = mask_k(k0); w1 = mask_k(k1); w2 = mask_k(k2); w3 = mask_k(k3);
      #10; t0 = $realtime; PRE = 1'b0;
      fork : w_all
        begin wait(eoc0 && eoc1 && eoc2 && eoc3); #0.01; dt = $realtime - t0 - 0.01; disable w_all; end
        begin #35; dt = -1.0; disable w_all; end
      join
      if (eoc0 && eoc1 && eoc2 && eoc3 && q0==k0[3:0] && q1==k1[3:0] && q2==k2[3:0] && q3==k3[3:0] && dt < 28.0) begin
        passes = passes + 1;
        $display("PASS WFS [%0d,%0d,%0d,%0d] -> [%0d,%0d,%0d,%0d] all_EOC=%.2f ns", k0,k1,k2,k3, q0,q1,q2,q3, dt);
      end else begin
        fails = fails + 1;
        $display("FAIL WFS [%0d,%0d,%0d,%0d] -> [%0d,%0d,%0d,%0d] eoc=%b%b%b%b dt=%.2f", k0,k1,k2,k3, q0,q1,q2,q3, eoc0,eoc1,eoc2,eoc3, dt);
      end
    end
  endtask

  initial begin
    fails = 0; passes = 0;
    run_vec(0, 3, 5, 8);
    run_vec(8, 8, 0, 8);
    run_vec(8, 8, 8, 8);
    for (k = 0; k <= 8; k = k + 1)
      run_vec(k, (k+2)%9, (k+5)%9, (8-k));
    // Mixed valid + k=13..15 headroom stall test: [0, 13, 8, 15]
    PRE = 1'b1; act = 16'hFFFF; w0 = mask_k(0); w1 = mask_k(13); w2 = mask_k(8); w3 = mask_k(15); #10;
    PRE = 1'b0; #35;
    if (eoc0===1'b1 && q0===4'd0 && eoc1===1'b0 && eoc2===1'b1 && q2===4'd8 && eoc3===1'b0) begin
      passes = passes + 1; $display("PASS MIXED_STALL [0,13,8,15] -> eoc=1010");
    end else begin
      fails = fails + 1; $display("FAIL MIXED_STALL eoc=%b%b%b%b", eoc0,eoc1,eoc2,eoc3);
    end
    // Mid-conversion ACT toggle -> ALL 4 columns MUST drive X!
    PRE = 1'b1; act = 16'hFFFF; w0 = mask_k(4); w1 = mask_k(4); w2 = mask_k(4); w3 = mask_k(4); #10;
    PRE = 1'b0; #5; act = 16'h00FF; #1;
    if (eoc0===1'bx && eoc1===1'bx && eoc2===1'bx && eoc3===1'bx) begin
      passes = passes + 1; $display("PASS VIOL mid-conversion ACT toggle -> 4/4 X-corrupted");
    end else begin
      fails = fails + 1; $display("FAIL VIOL expected XXXX got %b%b%b%b", eoc0,eoc1,eoc2,eoc3);
    end
    // PRE=1 reset clears all X cleanly
    PRE = 1'b1; #5;
    if (eoc0===1'b0 && eoc1===1'b0 && eoc2===1'b0 && eoc3===1'b0) begin
      passes = passes + 1; $display("PASS RESET PRE=1 clears X on all 4 columns");
    end else begin
      fails = fails + 1; $display("FAIL RESET");
    end
    $display("BANK_TB_SUMMARY: PASS=%0d/15 fails=%0d", passes, fails);
    if (passes == 15 && fails == 0) $finish; else $fatal(1);
  end
endmodule

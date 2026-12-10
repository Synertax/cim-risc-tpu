// =============================================================================
// Testbench: tb_tpu_soc
// Description: Full TPU accelerator self-checking verification covering:
//              1. 2D Strided DMA + Ping-Pong Scratchpad (SPAD0/SPAD1)
//              2. Concurrent Background 2D DMA + CIM.MAC Overlap
//              3. 16-Column SAR_ADC10 Bank + Offset/Gain Calibration Error Drop
//              4. Vector SFU (GELU, SiLU, RES_ADD, Softmax, LayerNorm) + Writeback
// =============================================================================
`timescale 1ns/1ps

module tb_tpu_soc;
    import cim_isa_pkg::*;

    logic clk;
    logic rst_n;
    logic halted;
    logic cim_busy;
    logic cim_done;
    logic dma_busy;
    logic sfu_busy;
    logic active_bank;

    cim_soc_top #(
        .INIT_HEX("sim/prog_tpu.hex")
    ) u_dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .halted      (halted),
        .cim_busy    (cim_busy),
        .cim_done    (cim_done),
        .dma_busy    (dma_busy),
        .sfu_busy    (sfu_busy),
        .active_bank (active_bank)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer total_cycles;
    integer dma_cim_overlap;
    always @(posedge clk) begin
        if (!rst_n) begin
            total_cycles    <= 0;
            dma_cim_overlap <= 0;
        end else if (!halted) begin
            total_cycles <= total_cycles + 1;
            if (cim_busy && dma_busy) begin
                dma_cim_overlap <= dma_cim_overlap + 1;
            end
        end
    end

    function automatic logic signed [7:0] to_i8(input int val);
        logic [7:0] b;
        begin
            b = val[7:0];
            to_i8 = $signed(b);
        end
    endfunction

    function automatic int signed_gemv_col(input int tile, input int col);
        int r, b, sum_col, bl, contrib;
        logic signed [7:0] wv, xv;
        begin
            sum_col = 0;
            for (b = 0; b < 8; b = b + 1) begin
                bl = 0;
                for (r = 0; r < 16; r = r + 1) begin
                    wv = (tile == 1) ? to_i8(13 * r + 29 * col + 8'hA5) : to_i8(7 * r + 19 * col + 8'h33);
                    xv = (tile == 1) ? to_i8(17 * r + 8'hB3)            : to_i8(23 * r + 8'h41);
                    if (xv[b]) bl = bl + int'(wv);
                end
                contrib = bl <<< b;
                sum_col = (b == 7) ? (sum_col - contrib) : (sum_col + contrib);
            end
            signed_gemv_col = sum_col;
        end
    endfunction

    function automatic logic signed [31:0] sig_q8(input logic signed [31:0] z);
        logic signed [31:0] s;
        begin
            s = 32'sd128 + (z >>> 2);
            if (s < 32'sd0)        sig_q8 = 32'sd0;
            else if (s > 32'sd256) sig_q8 = 32'sd256;
            else                   sig_q8 = s;
        end
    endfunction

    // Preload 32x32 matrix, activations X1/X2, and biases into EXT_MEM
    integer r, g, c, err_cnt;
    logic [31:0] pk;
    int exp_exact, exp_q8, exp_gelu, exp_silu, exp_res;
    longint err_uncal_sum, err_cal_sum, err_sar6_cal_sum;
    int sm_sum, sm_val, ln_sum, ln_val, max_in_col, max_sm_col;
    int max_in_val, max_sm_val;

    initial begin
        $dumpfile("sim/tpu_soc.vcd");
        $dumpvars(0, tb_tpu_soc);

        rst_n = 1'b0;
        #1;
        // Initialize 32x32 EXT_MEM weight matrix (stride = 8 words = 32 bytes/row)
        for (r = 0; r < 32; r = r + 1) begin
            for (g = 0; g < 8; g = g + 1) begin
                pk = 32'd0;
                for (c = 0; c < 4; c = c + 1) begin
                    if (r < 16 && g < 4)
                        pk[8*c +: 8] = (13 * r + 29 * (4 * g + c) + 8'hA5) & 8'hFF; // Tile 1 W1
                    else if (r < 16 && g >= 4)
                        pk[8*c +: 8] = (7 * r + 19 * (4 * (g - 4) + c) + 8'h33) & 8'hFF; // Tile 2 W2
                    else
                        pk[8*c +: 8] = 8'h55;
                end
                u_dut.ext_mem[r * 8 + g] = pk;
            end
        end
        // X1 at EXT_MEM[256..259] (0x1000_0400)
        for (g = 0; g < 4; g = g + 1) begin
            pk = 32'd0;
            for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = (17 * (4 * g + c) + 8'hB3) & 8'hFF;
            u_dut.ext_mem[256 + g] = pk;
        end
        // X2 at EXT_MEM[260..263] (0x1000_0410)
        for (g = 0; g < 4; g = g + 1) begin
            pk = 32'd0;
            for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = (23 * (4 * g + c) + 8'h41) & 8'hFF;
            u_dut.ext_mem[260 + g] = pk;
        end
        // Bias B[0..15] at EXT_MEM[272..287] (0x1000_0440)
        for (c = 0; c < 16; c = c + 1) begin
            u_dut.ext_mem[272 + c] = (c * 13) - 64;
        end

        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        while (!halted && (total_cycles < 16000)) @(posedge clk);
        repeat (2) @(posedge clk);

        err_cnt = 0;
        if (!halted) begin
            $display("FAIL: TPU SoC did not halt within 16000 cycles!");
            $fatal(1);
        end

        // 1. Check Ping-Pong bank swap and DMA+CIM background overlap
        if (active_bank !== 1'b1) begin
            $display("FAIL: Expected active_bank == 1, got %0b", active_bank);
            err_cnt = err_cnt + 1;
        end
        if (dma_cim_overlap <= 0) begin
            $display("FAIL: Expected DMA prefetch to overlap CIM.MAC, got dma_cim_overlap=%0d", dma_cim_overlap);
            err_cnt = err_cnt + 1;
        end

        // Verify background-prefetched Tile 2 weights landed accurately in SPAD1
        for (r = 0; r < 16; r = r + 1) begin
            for (g = 0; g < 4; g = g + 1) begin
                if (u_dut.u_spad1.mem[r * 4 + g] !== u_dut.ext_mem[r * 8 + (g + 4)]) begin
                    $display("FAIL: SPAD1 prefetch mismatch at row=%0d grp=%0d", r, g);
                    err_cnt = err_cnt + 1;
                end
            end
        end

        // 2. Check Exact Tile 1 GEMV + SAR_ADC10 Calibration + Beginner 6-bit Uniform 1b CIM Mode
        err_uncal_sum    = 0;
        err_cal_sum      = 0;
        err_sar6_cal_sum = 0;
        for (c = 0; c < 16; c = c + 1) begin
            exp_exact = signed_gemv_col(1, c);
            if ($signed(u_dut.u_dmem_b0.mem[c]) !== exp_exact) begin
                $display("FAIL T1 exact col %2d: exp=%0d got=%0d", c, exp_exact, $signed(u_dut.u_dmem_b0.mem[c]));
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_dmem_b0.mem[64 + c]) !== exp_exact) begin
                $display("FAIL SAR6 (1b-WL + 1b-SRAM+1C) exact col %2d: exp=%0d got=%0d",
                         c, exp_exact, $signed(u_dut.u_dmem_b0.mem[64 + c]));
                err_cnt = err_cnt + 1;
            end
            begin
                int du, dc, d6;
                du = $signed(u_dut.u_dmem_b0.mem[16 + c]) - exp_exact;
                dc = $signed(u_dut.u_dmem_b0.mem[32 + c]) - exp_exact;
                d6 = $signed(u_dut.u_dmem_b0.mem[80 + c]) - exp_exact;
                if (du < 0) du = -du;
                if (dc < 0) dc = -dc;
                if (d6 < 0) d6 = -d6;
                err_uncal_sum    = err_uncal_sum + du;
                err_cal_sum      = err_cal_sum + dc;
                err_sar6_cal_sum = err_sar6_cal_sum + d6;
            end
        end
        if (err_cal_sum * 3 >= err_uncal_sum) begin
            $display("FAIL: SAR calibration did not reduce error sufficiently (uncal=%0d cal=%0d)",
                     err_uncal_sum, err_cal_sum);
            err_cnt = err_cnt + 1;
        end

        // 3. Check SFU GELU, SiLU, RES_ADD exact math + Softmax & LayerNorm invariants + DMA writeback
        sm_sum     = 0;
        ln_sum     = 0;
        max_in_col = 0; max_in_val = -32'sd2147483648;
        max_sm_col = 0; max_sm_val = -32'sd2147483648;

        for (c = 0; c < 16; c = c + 1) begin
            exp_exact = signed_gemv_col(1, c);
            exp_q8    = exp_exact >>> 5;
            exp_gelu  = ($signed(exp_q8) * sig_q8(exp_q8 + (exp_q8 >>> 1) + (exp_q8 >>> 3))) >>> 8;
            exp_silu  = ($signed(exp_q8) * sig_q8(exp_q8)) >>> 8;
            exp_res   = exp_gelu + ((c * 13) - 64);

            if ($signed(u_dut.u_spad1.mem[128 + c]) !== exp_gelu) begin
                $display("FAIL SFU GELU[%0d]: exp=%0d got=%0d", c, exp_gelu, $signed(u_dut.u_spad1.mem[128 + c]));
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_spad1.mem[144 + c]) !== exp_silu) begin
                $display("FAIL SFU SiLU[%0d]: exp=%0d got=%0d", c, exp_silu, $signed(u_dut.u_spad1.mem[144 + c]));
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_spad1.mem[160 + c]) !== exp_res) begin
                $display("FAIL SFU RES_ADD[%0d]: exp=%0d got=%0d", c, exp_res, $signed(u_dut.u_spad1.mem[160 + c]));
                err_cnt = err_cnt + 1;
            end

            sm_val = $signed(u_dut.u_spad1.mem[176 + c]); // SPAD1+0x2C0
            sm_sum = sm_sum + sm_val;
            if (exp_q8 > max_in_val) begin max_in_val = exp_q8; max_in_col = c; end
            if (sm_val > max_sm_val) begin max_sm_val = sm_val; max_sm_col = c; end

            // Verify LayerNorm outputs written to EXT_MEM+0x1000 (word 1024..1039) match SPAD1+0x300
            if (u_dut.ext_mem[1024 + c] !== u_dut.u_spad1.mem[192 + c]) begin
                $display("FAIL DMA EXT_MEM writeback[%0d]: exp=0x%08x got=0x%08x",
                         c, u_dut.u_spad1.mem[192 + c], u_dut.ext_mem[1024 + c]);
                err_cnt = err_cnt + 1;
            end
            // Remove bias beta[c] to check zero-mean normalized term
            ln_val = $signed(u_dut.ext_mem[1024 + c]) - ((c * 13) - 64);
            ln_sum = ln_sum + ln_val;
        end

        if ((sm_sum < 32500) || (sm_sum > 32900)) begin
            $display("FAIL: Softmax Q0.15 sum out of range [32500..32900]: got %0d", sm_sum);
            err_cnt = err_cnt + 1;
        end
        if (max_sm_col !== max_in_col) begin
            $display("FAIL: Softmax argmax mismatch: input_max_col=%0d sm_max_col=%0d", max_in_col, max_sm_col);
            err_cnt = err_cnt + 1;
        end
        if ((ln_sum < -32) || (ln_sum > 32)) begin
            $display("FAIL: LayerNorm zero-bias mean sum too large: got %0d", ln_sum);
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0) begin
            $display("===========================================================================");
            $display("ALL TPU TESTS PASSED! Cycles=%0d, DMA+CIM Overlap=%0d cycles",
                     total_cycles, dma_cim_overlap);
            $display("SAR10 Lumped L1 Error: Uncal=%0d -> Cal=%0d | SAR6 (1b-SRAM+1C) Ideal=0, Cal L1=%0d",
                     err_uncal_sum, err_cal_sum, err_sar6_cal_sum);
            $display("SFU Softmax sum(Q0.15)=%0d (argmax col=%0d), LayerNorm bias-free sum=%0d",
                     sm_sum, max_sm_col, ln_sum);
            $display("===========================================================================");
        end else begin
            $display("FAILED with %0d errors!", err_cnt);
            $fatal(1);
        end
        $finish;
    end

endmodule : tb_tpu_soc

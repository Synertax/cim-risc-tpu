// =============================================================================
// Testbench: tb_cim_soc
// Description: Self-checking testbench verifying the 5-stage RISC pipeline,
//              non-blocking overlapped CIM execution, 16x16 charge-domain GEMV,
//              ReLU/requantization/pack4, 2-tile accumulation, and 10-bit SAR ADC
//              quantization mode against an exact behavioral golden model.
// =============================================================================
`timescale 1ns/1ps

module tb_cim_soc;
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
        .INIT_HEX("sim/prog.hex")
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

    // 100 MHz clock
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Track scalar instruction retirement while cim_busy == 1
    integer overlap_cycles;
    integer total_cycles;
    always @(posedge clk) begin
        if (!rst_n) begin
            overlap_cycles <= 0;
            total_cycles   <= 0;
        end else if (!halted) begin
            total_cycles <= total_cycles + 1;
            if (cim_busy && u_dut.u_core.mem_wb_valid) begin
                overlap_cycles <= overlap_cycles + 1;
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

    function automatic int signed_gemv_col(
        input int tile,
        input int col,
        input int sar10
    );
        int r, b, sum_col, bl, qbl, contrib;
        logic signed [7:0] wv;
        logic signed [7:0] xv;
        begin
            sum_col = 0;
            for (b = 0; b < 8; b = b + 1) begin
                bl = 0;
                for (r = 0; r < 16; r = r + 1) begin
                    if (tile == 1) begin
                        wv = to_i8(13 * r + 29 * col + 8'hA5);
                        xv = to_i8(17 * r + 8'hB3);
                    end else begin
                        wv = to_i8(7 * r + 19 * col + 8'h33);
                        xv = to_i8(23 * r + 8'h41);
                    end
                    if (xv[b]) begin
                        bl = bl + int'(wv);
                    end
                end
                if (sar10) begin
                    qbl = ($signed(bl) >>> 2) <<< 2;
                end else begin
                    qbl = bl;
                end
                contrib = qbl <<< b;
                if (b == 7)
                    sum_col = sum_col - contrib;
                else
                    sum_col = sum_col + contrib;
            end
            signed_gemv_col = sum_col;
        end
    endfunction

    integer c, err_cnt, g;
    int exp_t1, exp_t2, exp_acc2, exp_sar10;
    int qval, r_relu;
    logic [31:0] got_w, exp_pack;

    initial begin
        $dumpfile("sim/cim_soc.vcd");
        $dumpvars(0, tb_cim_soc);

        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        while (!halted && (total_cycles < 5000)) begin
            @(posedge clk);
        end
        repeat (2) @(posedge clk);

        err_cnt = 0;
        if (!halted) begin
            $display("FAIL: CPU did not halt within 5000 cycles!");
            $fatal(1);
        end

        // Check Test 1: Scalar signature & non-blocking overlap
        if (u_dut.u_dmem_b0.mem[0] !== 32'hCAFEC1A0) begin
            $display("FAIL: Scalar signature expected 0xCAFEC1A0, got 0x%08x", u_dut.u_dmem_b0.mem[0]);
            err_cnt = err_cnt + 1;
        end
        if (u_dut.u_dmem_b0.mem[3] !== 32'd15) begin
            $display("FAIL: Overlapped scalar sum expected 15, got %0d", u_dut.u_dmem_b0.mem[3]);
            err_cnt = err_cnt + 1;
        end
        if (overlap_cycles <= 0) begin
            $display("FAIL: Expected concurrent scalar retirement while cim_busy==1, got overlap_cycles=%0d", overlap_cycles);
            err_cnt = err_cnt + 1;
        end

        // Check Test 2: Exact 16x16 GEMV (W1 * X1)
        for (c = 0; c < 16; c = c + 1) begin
            exp_t1 = signed_gemv_col(1, c, 0);
            got_w  = u_dut.u_dmem_b0.mem[4 + c];
            if ($signed(got_w) !== exp_t1) begin
                $display("FAIL T1 col %2d: expected %0d, got %0d", c, exp_t1, $signed(got_w));
                err_cnt = err_cnt + 1;
            end
        end

        // Check Test 3: ReLU + Requantize(shift=5) + Pack4
        for (g = 0; g < 4; g = g + 1) begin
            exp_pack = 32'd0;
            for (c = 0; c < 4; c = c + 1) begin
                exp_t1 = signed_gemv_col(1, 4 * g + c, 0);
                qval   = $signed(exp_t1) >>> 5;
                if (qval > 127) qval = 127;
                if (qval < -128) qval = -128;
                r_relu = (qval < 0) ? 0 : qval;
                exp_pack[8*c +: 8] = r_relu[7:0];
            end
            got_w = u_dut.u_dmem_b0.mem[20 + g];
            if (got_w !== exp_pack) begin
                $display("FAIL ACT grp %0d: expected 0x%08x, got 0x%08x", g, exp_pack, got_w);
                err_cnt = err_cnt + 1;
            end
        end

        // Check Test 4: 2-tile accumulation (W1*X1 + W2*X2)
        for (c = 0; c < 16; c = c + 1) begin
            exp_t1   = signed_gemv_col(1, c, 0);
            exp_t2   = signed_gemv_col(2, c, 0);
            exp_acc2 = exp_t1 + exp_t2;
            got_w    = u_dut.u_dmem_b0.mem[24 + c];
            if ($signed(got_w) !== exp_acc2) begin
                $display("FAIL 2-TILE col %2d: expected %0d, got %0d", c, exp_acc2, $signed(got_w));
                err_cnt = err_cnt + 1;
            end
        end

        // Check Test 5: 10-bit SAR ADC quantization mode on W2*X2
        for (c = 0; c < 16; c = c + 1) begin
            exp_sar10 = signed_gemv_col(2, c, 1);
            got_w     = u_dut.u_dmem_b0.mem[40 + c];
            if ($signed(got_w) !== exp_sar10) begin
                $display("FAIL SAR10 col %2d: expected %0d, got %0d", c, exp_sar10, $signed(got_w));
                err_cnt = err_cnt + 1;
            end
        end

        // Check Test 6: CIM status CSR
        if (u_dut.u_dmem_b0.mem[56] !== 32'h00000002) begin
            $display("FAIL: Final cim_status expected 0x2, got 0x%08x", u_dut.u_dmem_b0.mem[56]);
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0) begin
            $display("=================================================================");
            $display("ALL TESTS PASSED! Cycles=%0d, Instret=%0d, CIM-Overlap=%0d cycles",
                     u_dut.u_core.csr_cycle, u_dut.u_core.csr_instret, overlap_cycles);
            $display("Sample col0: exact_T1=%0d, 2tile=%0d, sar10_T2=%0d",
                     $signed(u_dut.u_dmem_b0.mem[4]), $signed(u_dut.u_dmem_b0.mem[24]), $signed(u_dut.u_dmem_b0.mem[40]));
            $display("=================================================================");
        end else begin
            $display("FAILED with %0d errors!", err_cnt);
            $fatal(1);
        end
        $finish;
    end

endmodule : tb_cim_soc

`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_nn_bench
// Description: Runs the trained 2-layer MLP (16->16->16) over 16 test patterns
//              on the exact digital array, twice (see programs/nn_infer.s), and
//              exports RTL logits & cycle counters to sim/nn_rtl_out.json.
// =============================================================================
module tb_nn_bench;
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
        .INIT_HEX("sim/nn_prog.hex"),
        .EXT_HEX ("sim/nn_ext.hex")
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
    always @(posedge clk) begin
        if (!rst_n)       total_cycles <= 0;
        else if (!halted) total_cycles <= total_cycles + 1;
    end

    task automatic dump_logits_json(
        input int fd,
        input string key,
        input int ext_word_base
    );
        int s, c;
        begin
            $fwrite(fd, "  \"%s\": [\n", key);
            for (s = 0; s < 16; s = s + 1) begin
                $fwrite(fd, "    [");
                for (c = 0; c < 16; c = c + 1) begin
                    $fwrite(fd, "%0d%s", $signed(u_dut.ext_mem[ext_word_base + s * 16 + c]),
                            (c == 15) ? "" : ", ");
                end
                $fwrite(fd, "]%s\n", (s == 15) ? "" : ",");
            end
            $fwrite(fd, "  ],\n");
        end
    endtask

    integer fd, k, s_chk, c_chk, xz_errs;
    logic [31:0] chk_w;
    initial begin
        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        while (!halted && (total_cycles < 240000)) @(posedge clk);
        repeat (2) @(posedge clk);

        if (halted !== 1'b1) begin
            $display("FAIL: nn_infer timed out at %0d cycles (halted=%b)", total_cycles, halted);
            $fatal(1);
        end
        // Check that exported logits and softmax outputs contain no X/Z values
        xz_errs = 0;
        for (s_chk = 0; s_chk < 16; s_chk = s_chk + 1) begin
            for (c_chk = 0; c_chk < 16; c_chk = c_chk + 1) begin
                chk_w = u_dut.ext_mem[(32'h1800 / 4) + s_chk * 16 + c_chk];
                if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
                chk_w = u_dut.ext_mem[(32'h2000 / 4) + s_chk * 16 + c_chk];
                if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
            end
        end
        for (k = 0; k < 8; k = k + 1) begin
            chk_w = u_dut.ext_mem[(32'h1C00 / 4) + k];
            if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
        end
        if (xz_errs != 0) begin
            $display("FAIL: nn_infer produced %0d X/Z words in output buffers!", xz_errs);
            $fatal(1);
        end

        fd = $fopen("sim/nn_rtl_out.json", "w");
        $fwrite(fd, "{\n");
        $fwrite(fd, "  \"total_cycles\": %0d,\n", total_cycles);
        $fwrite(fd, "  \"cycles\": {\n");
        $fwrite(fd, "    \"exact_l1\": %0d, \"exact_l2\": %0d,\n", u_dut.u_dmem_b0.mem[0], u_dut.u_dmem_b0.mem[1]);
        $fwrite(fd, "    \"banks_l1\": %0d, \"banks_l2\": %0d\n", u_dut.u_dmem_b0.mem[2], u_dut.u_dmem_b0.mem[3]);
        $fwrite(fd, "  },\n");
        dump_logits_json(fd, "exact_logits",    32'h1800 / 4);
        dump_logits_json(fd, "banks_logits",    32'h2000 / 4);
        $fwrite(fd, "  \"rtl_softmax_s0\": [");
        for (k = 0; k < 8; k = k + 1) begin
            $fwrite(fd, "%0d%s", $signed(u_dut.ext_mem[(32'h1C00 / 4) + k]), (k == 7) ? "" : ", ");
        end
        $fwrite(fd, "]\n}\n");
        $fclose(fd);

        $display("NN BENCH DONE: total=%0d | 16-sample L1+L2 cycles: one bank=%0d, two banks with zero-skip=%0d", total_cycles,
                 u_dut.u_dmem_b0.mem[0] + u_dut.u_dmem_b0.mem[1], u_dut.u_dmem_b0.mem[2] + u_dut.u_dmem_b0.mem[3]);
        $finish;
    end

endmodule : tb_nn_bench

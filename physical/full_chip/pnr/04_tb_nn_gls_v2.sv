`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_nn_gls_v2
// Description: ZERO-RTL, ZERO-FORCE Post-Route Gate-Level Full-Chip NN Benchmark
//              at 28.0 ns (35.71 MHz) on cim_soc_top_pnr.nl.v. Runs sim/nn_prog.hex
//              and sim/nn_ext.hex through gate-level CPU, DMA, SFU, 6 OpenRAM
//              macros, and 4x cim_bank_16x4 + cim_col_adc physical analog banks,
//              dumping work_v3/nn_gls_out.json.
// =============================================================================
module tb_nn_gls_v2;
    logic        clk, rst_n;
    logic        ext_csb0, ext_web0, ext_csb1;
    logic [3:0]  ext_wmask0;
    logic [11:0] ext_addr0, ext_addr1;
    logic [31:0] ext_din0, ext_raw0, ext_raw1;
    logic        halted, cim_busy, cim_done, dma_busy, sfu_busy, active_bank;

    // Backing EXT_MEM (4096 x 32b synchronous 1RW1R SRAM)
    logic [31:0] ext_mem [0:4095];
    always @(posedge clk) begin
        if (!ext_csb0) begin
            if (!ext_web0) begin
                if (ext_wmask0[0]) ext_mem[ext_addr0][ 7: 0] <= ext_din0[ 7: 0];
                if (ext_wmask0[1]) ext_mem[ext_addr0][15: 8] <= ext_din0[15: 8];
                if (ext_wmask0[2]) ext_mem[ext_addr0][23:16] <= ext_din0[23:16];
                if (ext_wmask0[3]) ext_mem[ext_addr0][31:24] <= ext_din0[31:24];
            end
            ext_raw0 <= #3.0 ext_mem[ext_addr0];
        end
        if (!ext_csb1) begin
            ext_raw1 <= #3.0 ext_mem[ext_addr1];
        end
    end

    cim_soc_top_pnr u_dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .ext_csb0    (ext_csb0),
        .ext_web0    (ext_web0),
        .ext_wmask0  (ext_wmask0),
        .ext_addr0   (ext_addr0),
        .ext_din0    (ext_din0),
        .ext_raw0    (ext_raw0),
        .ext_csb1    (ext_csb1),
        .ext_addr1   (ext_addr1),
        .ext_raw1    (ext_raw1),
        .halted      (halted),
        .cim_busy    (cim_busy),
        .cim_done    (cim_done),
        .dma_busy    (dma_busy),
        .sfu_busy    (sfu_busy),
        .active_bank (active_bank)
    );

    // Silence per-access OpenRAM logs for 80k+ cycle NN benchmark
    defparam u_dut.u_imem_b0.VERBOSE = 0;
    defparam u_dut.u_imem_b1.VERBOSE = 0;
    defparam u_dut.u_dmem_b0.VERBOSE = 0;
    defparam u_dut.u_dmem_b1.VERBOSE = 0;
    defparam u_dut.u_spad0.VERBOSE   = 0;
    defparam u_dut.u_spad1.VERBOSE   = 0;

    initial clk = 1'b0;
    always #14 clk = ~clk; // 28.0 ns SoC clock (35.71 MHz)

    integer total_cycles;
    always @(posedge clk) begin
        if (!rst_n)          total_cycles <= 0;
        else if (!halted)    total_cycles <= total_cycles + 1;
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
                    $fwrite(fd, "%0d%s", $signed(ext_mem[ext_word_base + s * 16 + c]),
                            (c == 15) ? "" : ", ");
                end
                $fwrite(fd, "]%s\n", (s == 15) ? "" : ",");
            end
            $fwrite(fd, "  ],\n");
        end
    endtask

    logic [31:0] prog_tmp [0:1023];
    integer i, fd, k, s_chk, c_chk, xz_errs;
    logic [31:0] chk_w;

    initial begin
        rst_n    = 1'b0;
        ext_raw0 = 32'd0;
        ext_raw1 = 32'd0;

        for (i = 0; i < 1024; i = i + 1) prog_tmp[i] = 32'h0000_0013;
        for (i = 0; i < 4096; i = i + 1) ext_mem[i]  = 32'd0;
        for (i = 0; i < 512;  i = i + 1) begin
            u_dut.u_dmem_b0.mem[i] = 32'd0;
            u_dut.u_dmem_b1.mem[i] = 32'd0;
        end
        for (i = 0; i < 256; i = i + 1) begin
            u_dut.u_spad0.mem[i] = 32'd0;
            u_dut.u_spad1.mem[i] = 32'd0;
        end

        $readmemh("/foss/designs/Digital/cim_risc_tpu/sim/nn_prog.hex", prog_tmp);
        $readmemh("/foss/designs/Digital/cim_risc_tpu/sim/nn_ext.hex",  ext_mem);
        // The chip copies its program from the last 4 KB of external memory into the instruction SRAMs after reset
        for (i = 0; i < 1024; i = i + 1) ext_mem[3072 + i] = prog_tmp[i];

        repeat (5) @(posedge clk);
        #3.0 rst_n = 1'b1;

        while (!halted && (total_cycles < 300000)) @(posedge clk);
        repeat (2) @(posedge clk);

        if (halted !== 1'b1) begin
            $display("FAIL: nn_gls_v2 timed out at %0d cycles (halted=%b)", total_cycles, halted);
            $finish(1);
        end

        xz_errs = 0;
        for (s_chk = 0; s_chk < 16; s_chk = s_chk + 1) begin
            for (c_chk = 0; c_chk < 16; c_chk = c_chk + 1) begin
                chk_w = ext_mem[(32'h1800 / 4) + s_chk * 16 + c_chk];
                if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
                chk_w = ext_mem[(32'h2000 / 4) + s_chk * 16 + c_chk];
                if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
                chk_w = ext_mem[(32'h2400 / 4) + s_chk * 16 + c_chk];
                if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
                chk_w = ext_mem[(32'h2800 / 4) + s_chk * 16 + c_chk];
                if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
            end
        end
        for (k = 0; k < 8; k = k + 1) begin
            chk_w = ext_mem[(32'h1C00 / 4) + k];
            if (^chk_w === 1'bx) xz_errs = xz_errs + 1;
        end
        if (xz_errs != 0) begin
            $display("FAIL: nn_gls_v2 produced %0d X/Z words in output buffers!", xz_errs);
            $finish(1);
        end

        fd = $fopen("/foss/designs/Digital/cim_risc_tpu/layout/cim_soc_top/pnr_v2/work_v3/nn_gls_out.json", "w");
        $fwrite(fd, "{\n");
        $fwrite(fd, "  \"total_cycles\": %0d,\n", total_cycles);
        $fwrite(fd, "  \"cycles\": {\n");
        $fwrite(fd, "    \"exact_l1\": %0d, \"exact_l2\": %0d,\n", u_dut.u_dmem_b0.mem[0], u_dut.u_dmem_b0.mem[1]);
        $fwrite(fd, "    \"sar6_l1\": %0d,  \"sar6_l2\": %0d,\n",  u_dut.u_dmem_b0.mem[2], u_dut.u_dmem_b0.mem[3]);
        $fwrite(fd, "    \"sar10_l1\": %0d, \"sar10_l2\": %0d,\n", u_dut.u_dmem_b0.mem[4], u_dut.u_dmem_b0.mem[5]);
        $fwrite(fd, "    \"sar5_wfs_l1\": %0d, \"sar5_wfs_l2\": %0d\n", u_dut.u_dmem_b0.mem[6], u_dut.u_dmem_b0.mem[7]);
        $fwrite(fd, "  },\n");
        dump_logits_json(fd, "exact_logits",    32'h1800 / 4);
        dump_logits_json(fd, "sar6_logits",     32'h2000 / 4);
        dump_logits_json(fd, "sar10_logits",    32'h2400 / 4);
        dump_logits_json(fd, "sar5_wfs_logits", 32'h2800 / 4);
        $fwrite(fd, "  \"rtl_softmax_s0\": [");
        for (k = 0; k < 8; k = k + 1) begin
            $fwrite(fd, "%0d%s", $signed(ext_mem[(32'h1C00 / 4) + k]), (k == 7) ? "" : ", ");
        end
        $fwrite(fd, "]\n}\n");
        $fclose(fd);

        $display("NN GLS V2 DONE: total=%0d | 16-sample L1+L2 cycles: exact=%0d, sar5_wfs=%0d | forces=0, xz_errs=0",
                 total_cycles,
                 u_dut.u_dmem_b0.mem[0] + u_dut.u_dmem_b0.mem[1],
                 u_dut.u_dmem_b0.mem[6] + u_dut.u_dmem_b0.mem[7]);
        $finish;
    end
endmodule

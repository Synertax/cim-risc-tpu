`timescale 1ns/1ps
// =============================================================================
// Random test of the DMA and the vector unit on their own. Both read and write a
// memory whose ports refuse a request now and then (+stall=0..100 percent).
// Every job is also worked out here, value by value, and the whole memory has to
// match afterwards. Without stalls, the test also checks the speed: one word per
// cycle.
//   vvp stream_blocks.vvp [+jobs=N] [+seed=N] [+stall=N]
// =============================================================================
module tb_stream_blocks;
    localparam int W = 4096;
    logic clk = 0, rst_n = 0;
    always #14 clk = ~clk;

    integer seed = 1, jobs = 400, stall = 30, errors = 0, i, j, n;
    logic [31:0] mem [0:W-1], want [0:W-1];
    logic signed [7:0] act [0:3][0:3];      // activation groups written by the DMA
    logic [31:0] cim [0:1023], cim_want [0:1023];
    integer dropped;

    function automatic bit busy_port(); busy_port = ($urandom(seed) % 100) < stall; endfunction
    logic g_dr, g_dw, g_dc, g_sr, g_sw;
    always @(posedge clk) begin #1; g_dr = !busy_port(); g_dw = !busy_port(); g_dc = !busy_port(); g_sr = !busy_port(); g_sw = !busy_port(); end

    // --- DMA ---
    logic d_mw = 0, d_busy, d_done, d_re, d_we, d_cv; logic [5:0] d_ma = 0; logic [31:0] d_md = 0, d_mr, d_ra, d_rd, d_wa, d_wd, d_cd;
    logic [2:0] d_op; logic [3:0] d_row; logic [1:0] d_grp; logic d_cim_busy = 0;
    tpu_dma_2d u_dma (.clk, .rst_n, .mmio_we(d_mw), .mmio_addr(d_ma), .mmio_wdata(d_md), .mmio_rdata(d_mr),
        .dma_busy(d_busy), .dma_done(d_done), .active_bank(),
        .mem_rd_re(d_re), .mem_rd_addr(d_ra), .mem_rd_data(d_rd), .mem_rd_gnt(!d_re || g_dr),
        .mem_wr_we(d_we), .mem_wr_addr(d_wa), .mem_wr_data(d_wd), .mem_wr_gnt(!d_we || g_dw),
        .cim_dma_valid(d_cv), .cim_dma_op(d_op), .cim_dma_row(d_row), .cim_dma_grp(d_grp), .cim_dma_wdata(d_cd),
        .cim_dma_gnt(g_dc), .cim_busy(d_cim_busy));
    // --- Vector unit ---
    logic s_mw = 0, s_busy, s_done, s_ra, s_rb, s_we; logic [5:0] s_ma = 0; logic [31:0] s_md = 0, s_mr, s_aa, s_ad, s_ba, s_bd, s_wa, s_wd;
    tpu_sfu u_sfu (.clk, .rst_n, .mmio_we(s_mw), .mmio_addr(s_ma), .mmio_wdata(s_md), .mmio_rdata(s_mr),
        .sfu_busy(s_busy), .sfu_done(s_done),
        .rd_a_re(s_ra), .rd_a_addr(s_aa), .rd_a_data(s_ad), .rd_b_re(s_rb), .rd_b_addr(s_ba), .rd_b_data(s_bd),
        .rd_gnt(!(s_ra || s_rb) || g_sr), .wr_we(s_we), .wr_addr(s_wa), .wr_data(s_wd), .wr_gnt(!s_we || g_sw));

    // Read data comes two cycles after the request (SRAM, then its output register) and is there for one cycle only
    logic [31:0] d_raw, s_araw, s_braw;
    always @(posedge clk) begin
        d_raw  <= (d_re && g_dr) ? mem[d_ra[13:2]] : 32'hDEADDEAD;
        s_araw <= (s_ra && g_sr) ? mem[s_aa[13:2]] : 32'hDEADDEAD;
        s_braw <= (s_rb && g_sr) ? mem[s_ba[13:2]] : 32'hDEADDEAD;
        d_rd <= d_raw; s_ad <= s_araw; s_bd <= s_braw;
        if (d_we && g_dw) mem[d_wa[13:2]] <= d_wd;
        if (s_we && g_sw) mem[s_wa[13:2]] <= s_wd;
        if (d_cv && g_dc) cim[{1'b0, d_op == 3'd2, 2'b00, d_row, d_grp}] <= d_cd;
    end

    task automatic dset(input [5:0] a, input [31:0] d); @(negedge clk); d_mw = 1; d_ma = a; d_md = d; @(negedge clk); d_mw = 0; endtask
    task automatic sset(input [5:0] a, input [31:0] d); @(negedge clk); s_mw = 1; s_ma = a; s_md = d; @(negedge clk); s_mw = 0; endtask
    function automatic [31:0] r32(); r32 = $urandom(seed); endfunction
    function automatic int rnd(input int lo, input int hi); rnd = lo + ($urandom(seed) % (hi - lo + 1)); endfunction
    function automatic [31:0] value(input int k);    // full range, results of a product, int8, corner cases
        case (k % 4)
            0: value = r32();
            1: value = $signed(r32()) >>> 14;
            2: value = $signed(r32()) >>> 22;
            default: case (rnd(0, 5)) 0: value = 32'h80000000; 1: value = 32'h7FFFFFFF; 2: value = 0; 3: value = -1; 4: value = -170; default: value = 171; endcase
        endcase
    endfunction
    function automatic [31:0] result(input int op, input logic signed [31:0] a, b, input [31:0] par);
        longint z, s, q;
        z = a; q = b;
        case (op)
            0, 1: begin
                if (op == 0) z = z + (z >>> 1) + (z >>> 3);
                s = 128 + (z >>> 2); if (s < 0) s = 0; if (s > 256) s = 256;
                z = a; z = (z * s) >>> 8; result = z[31:0];
            end
            2: begin z = z + q; result = z[31:0]; end
            default: begin
                z = (z >>> par[4:0]) + $signed(par[15:8]);
                if (z > 127) z = 127; if (z < -128) z = -128; result = z[31:0];
            end
        endcase
    endfunction
    task automatic compare(input string what);
        for (i = 0; i < W; i = i + 1) if (mem[i] !== want[i]) begin
            errors = errors + 1; if (errors < 10) $display("ERROR: %s: word %0d is %08x, expected %08x", what, i, mem[i], want[i]);
        end
        for (i = 0; i < 1024; i = i + 1) if (cim[i] !== cim_want[i]) begin
            errors = errors + 1; if (errors < 10) $display("ERROR: %s: cim %0d is %08x, expected %08x", what, i, cim[i], cim_want[i]);
        end
    endtask

    integer op, len, a, b, d, rows, words, ss, ds, kind, cyc, par, cnt[0:9], w;
    initial begin
        void'($value$plusargs("jobs=%d", jobs)); void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("stall=%d", stall));
        for (i = 0; i < 10; i = i + 1) cnt[i] = 0;
        for (i = 0; i < 1024; i = i + 1) begin cim[i] = 0; cim_want[i] = 0; end
        repeat (4) @(negedge clk); rst_n = 1;
        for (n = 0; n < jobs; n = n + 1) begin
            if (n % 20 == 0) begin @(negedge clk); for (i = 0; i < W; i = i + 1) mem[i] = value(rnd(0, 3)); end
            for (i = 0; i < W; i = i + 1) want[i] = mem[i];
            if (n % 2 == 0) begin                       // vector unit
                op = rnd(0, 3); if (op == 3) op = 5;
                len = rnd(1, 40); a = rnd(0, 900); b = rnd(1000, 1900); d = (rnd(0, 3) == 0) ? a : rnd(2000, 4000);
                par = r32(); if (rnd(0, 1)) par[4:0] = rnd(0, 12);
                for (i = 0; i < len; i = i + 1) want[d+i] = result(op, mem[a+i], mem[b+i], par);
                sset(6'h00, a*4); sset(6'h04, b*4); sset(6'h08, d*4); sset(6'h0C, len); sset(6'h10, par); sset(6'h14, (op << 1) | 1);
                cyc = 0; while (s_busy) begin @(negedge clk); cyc = cyc + 1; if (cyc > 20000) begin $display("ERROR: vector unit hangs"); $fatal(1); end end
                if (!s_done) begin errors = errors + 1; $display("ERROR: vector unit not done"); end
                if (stall == 0 && cyc > len + 7) begin errors = errors + 1; $display("ERROR: vector operation %0d of %0d values took %0d cycles", op, len, cyc); end
                cnt[op] = cnt[op] + 1; compare("vector unit");
            end else begin                              // DMA
                rows = rnd(1, 5); words = rnd(1, 9); ss = 4*rnd(0, 12); ds = 4*rnd(words, 12 > words ? 12 : words); kind = rnd(0, 3);
                a = rnd(0, 1500); d = rnd(2000, 3900);
                if (kind == 1) begin d = 0; ds = 16; if (words > 4) words = 4; end  // weights: sub-bank 0, rows as rows
                w = kind == 1 ? 32'h30000000 : (kind == 2 ? 32'h30002000 : 0);      // 2: result window, nothing may change
                if (kind == 2) d = 0;
                for (i = 0; i < rows; i = i + 1) for (j = 0; j < words; j = j + 1)
                    if (w == 0) want[d + i*ds/4 + j] = mem[a + i*ss/4 + j];
                    else if (kind == 1) cim_want[i*4 + j] = mem[a + i*ss/4 + j];
                dset(6'h00, a*4); dset(6'h04, w + d*4); dset(6'h08, (rows << 16) | words); dset(6'h0C, ss); dset(6'h10, ds); dset(6'h14, 1);
                cyc = 0; while (d_busy) begin
                    @(negedge clk); d_cim_busy = (stall != 0) && ((cyc / 16) % 3 == 0);
                    cyc = cyc + 1; if (cyc > 20000) begin $display("ERROR: DMA hangs"); $fatal(1); end
                end
                d_cim_busy = 0;
                if (!d_done) begin errors = errors + 1; $display("ERROR: DMA not done"); end
                if (stall == 0 && cyc > rows*words + 4) begin errors = errors + 1; $display("ERROR: DMA of %0d words took %0d cycles", rows*words, cyc); end
                cnt[6+kind] = cnt[6+kind] + 1; compare("DMA");
            end
        end
        // Refused: Softmax into the packed view, and operations that do not exist
        for (i = 0; i < W; i = i + 1) want[i] = mem[i];
        sset(6'h08, 32'h21040000); sset(6'h0C, 8); sset(6'h14, 7); s_ma = 6'h14; #1;
        if (s_busy || s_mr[2:0] != 3'b110) begin errors = errors + 1; $display("ERROR: Softmax into the packed view was not refused (%b)", s_mr[2:0]); end
        sset(6'h08, 32'h00000000); sset(6'h14, 13); s_ma = 6'h14; #1;
        if (s_busy || s_mr[2:0] != 3'b110) begin errors = errors + 1; $display("ERROR: operation 6 was not refused"); end
        repeat (50) @(negedge clk); compare("refused operation");
        sset(6'h08, 32'h00002000); sset(6'h14, 5); s_ma = 6'h14; #1; if (s_mr[2]) begin errors = errors + 1; $display("ERROR: error bit not cleared"); end
        while (s_busy) @(negedge clk);
        $display("jobs: GELU %0d, SiLU %0d, add %0d, requantize %0d, DMA copy %0d, weights %0d, window %0d", cnt[0], cnt[1], cnt[2], cnt[5], cnt[6]+cnt[9], cnt[7], cnt[8]);
        if (errors == 0) $display("STREAM_BLOCKS PASSED"); else begin $display("STREAM_BLOCKS FAILED: %0d errors", errors); $fatal(1); end
        $finish;
    end
endmodule

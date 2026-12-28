`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_arb_masked_writes
// Description: One scratchpad bank behind its arbiter, with random traffic of
//              all masters on eight addresses, so that they collide all the
//              time. CPU, DMA and SFU all write with byte masks.
//              Checked against a plain reference memory:
//                - every granted read returns the word as it is after the write
//                  of the same cycle
//                - the data is there two cycles after the request, from the
//                  output register, and only for that one cycle
//                - a CPU read is always right, although it cannot be held back
//                - no write is lost, repeated, or spills into other bytes
//                - a request that has the bank to itself goes through at once
//
// Build: iverilog -g2012 rtl/sram_bank_arb_1rw1r.sv
//        rtl/sky130_sram_1kbyte_1rw1r_32x256_8.v tb/tb_arb_masked_writes.sv
// =============================================================================
module tb_arb_masked_writes;
    logic clk, rst_n;
    initial clk = 1'b0;
    always #14 clk = ~clk;

    logic        cpu_wr, cpu_rd, dma_wr, dma_rd, sfu_wr, sfu_rda, sfu_rdb;
    logic [7:0]  cpu_a, dma_a, sfu_wa, sfu_aa, sfu_ba;
    logic [31:0] cpu_d, dma_d, sfu_d;
    logic [3:0]  cpu_m, dma_m, sfu_m;
    logic        dma_wg, sfu_wg, dma_rg, dma_p0, sfua_g, sfua_p0, sfub_g, sfub_p0;
    logic        csb0, web0, csb1;
    logic [3:0]  wmask0;
    logic [7:0]  addr0, addr1;
    logic [31:0] din0, raw0, raw1, dout0, dout1;

    sram_bank_arb_1rw1r #(.AW(8), .BYTE_WR(1'b1)) u_arb (
        .clk(clk), .rst_n(rst_n),
        .cpu_wr_req(cpu_wr), .cpu_wr_addr(cpu_a), .cpu_wr_data(cpu_d), .cpu_wr_mask(cpu_m),
        .dma_wr_req(dma_wr), .dma_wr_addr(dma_a), .dma_wr_data(dma_d), .dma_wr_mask(dma_m), .dma_wr_gnt(dma_wg),
        .sfu_wr_req(sfu_wr), .sfu_wr_addr(sfu_wa), .sfu_wr_data(sfu_d), .sfu_wr_mask(sfu_m), .sfu_wr_gnt(sfu_wg),
        .cpu_rd_req(cpu_rd), .cpu_rd_addr(cpu_a),
        .dma_rd_req(dma_rd), .dma_rd_addr(dma_a), .dma_rd_gnt(dma_rg), .dma_rd_p0(dma_p0),
        .sfu_rda_req(sfu_rda), .sfu_rda_addr(sfu_aa), .sfu_rda_gnt(sfua_g), .sfu_rda_p0(sfua_p0),
        .sfu_rdb_req(sfu_rdb), .sfu_rdb_addr(sfu_ba), .sfu_rdb_gnt(sfub_g), .sfu_rdb_p0(sfub_p0),
        .csb0(csb0), .web0(web0), .wmask0(wmask0), .addr0(addr0), .din0(din0), .raw_dout0(raw0),
        .csb1(csb1), .addr1(addr1), .raw_dout1(raw1),
        .dout0(dout0), .dout1(dout1)
    );
    sky130_sram_1kbyte_1rw1r_32x256_8 #(.VERBOSE(0)) u_mem (
        .clk0(clk), .csb0(csb0), .web0(web0), .wmask0(wmask0), .addr0(addr0), .din0(din0), .dout0(raw0),
        .clk1(clk), .csb1(csb1), .addr1(addr1), .dout1(raw1)
    );

    logic [31:0] model [0:7];
    integer seed, n, i, errors, cpu_reads, held, longest, partial_hits;
    integer wait_dma, wait_sfu;

    function automatic logic [3:0] some_mask(input integer r);
        case (r & 7)
            0:       some_mask = 4'b0001;
            1:       some_mask = 4'b0010;
            2:       some_mask = 4'b0100;
            3:       some_mask = 4'b1000;
            4:       some_mask = 4'b0011;
            5:       some_mask = 4'b1100;
            default: some_mask = 4'b1111;
        endcase
    endfunction
    task automatic store(input logic [7:0] a, input logic [31:0] d, input logic [3:0] m);
        integer b;
        for (b = 0; b < 4; b = b + 1) if (m[b]) model[a[2:0]][8*b +: 8] = d[8*b +: 8];
    endtask
    task automatic compare(input string who, input logic [31:0] got, input logic [31:0] want);
        if (got !== want) begin
            errors = errors + 1;
            if (errors < 20) $display("FAIL %s read at %0t: got %08x, want %08x", who, $time, got, want);
        end
    endtask

    // What each master must see at the end of the next cycle, and (q) one cycle later: the SRAM reads in the
    // first one, the output register holds the word in the second
    logic        want_cpu, want_dma, want_a, want_b, use0_dma, use0_a, use0_b;
    logic [31:0] exp_cpu, exp_dma, exp_a, exp_b;
    logic        want_cpu_q, want_dma_q, want_a_q, want_b_q, use0_dma_q, use0_a_q, use0_b_q;
    logic [31:0] exp_cpu_q, exp_dma_q, exp_a_q, exp_b_q;

    initial begin
        if (!$value$plusargs("SEED=%d", seed)) seed = 1;
        if (!$value$plusargs("N=%d", n))       n    = 200000;
        {cpu_wr, cpu_rd, dma_wr, dma_rd, sfu_wr, sfu_rda, sfu_rdb} = '0;
        {want_cpu, want_dma, want_a, want_b} = '0;
        {want_cpu_q, want_dma_q, want_a_q, want_b_q} = '0;
        errors = 0; cpu_reads = 0; held = 0; longest = 0; partial_hits = 0; wait_dma = 0; wait_sfu = 0;
        for (i = 0; i < 8; i = i + 1) begin model[i] = $random(seed); u_mem.mem[i] = model[i]; end
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        #2 rst_n = 1'b1;

        for (i = 0; i < n; i = i + 1) begin
            // New requests, right after the clock edge. DMA and SFU keep theirs until they are granted.
            #1;
            case ($random(seed) & 3)
                0:       {cpu_wr, cpu_rd} = 2'b10;
                1, 2:    {cpu_wr, cpu_rd} = 2'b01;
                default: {cpu_wr, cpu_rd} = 2'b00;
            endcase
            cpu_a = $random(seed) & 7; cpu_d = $random(seed); cpu_m = some_mask($random(seed));
            if (!dma_wr && !dma_rd) begin
                case ($random(seed) & 3)
                    0, 1:    dma_wr = 1'b1;
                    2:       dma_rd = 1'b1;
                    default: ;
                endcase
                dma_a = $random(seed) & 7; dma_d = $random(seed); dma_m = some_mask($random(seed)); wait_dma = 0;
            end
            if (!sfu_wr && !sfu_rda) begin
                case ($random(seed) & 3)
                    0, 1:    sfu_wr = 1'b1;
                    2:       begin sfu_rda = 1'b1; sfu_rdb = $random(seed); end
                    default: ;
                endcase
                sfu_wa = $random(seed) & 7; sfu_d = $random(seed); sfu_m = some_mask($random(seed)); wait_sfu = 0;
                sfu_aa = $random(seed) & 7; sfu_ba = $random(seed) & 7;
            end

            // Results of the reads granted two cycles ago
            #24;
            if (want_cpu_q) compare("CPU", dout1, exp_cpu_q);
            if (want_dma_q) compare("DMA", use0_dma_q ? dout0 : dout1, exp_dma_q);
            if (want_a_q)   compare("SFU A", use0_a_q ? dout0 : dout1, exp_a_q);
            if (want_b_q)   compare("SFU B", use0_b_q ? dout0 : dout1, exp_b_q);
            {want_cpu_q, want_dma_q, want_a_q, want_b_q} = {want_cpu, want_dma, want_a, want_b};
            {use0_dma_q, use0_a_q, use0_b_q} = {use0_dma, use0_a, use0_b};
            {exp_cpu_q, exp_dma_q, exp_a_q, exp_b_q} = {exp_cpu, exp_dma, exp_a, exp_b};

            // What this cycle does: one write, then the reads
            if (cpu_wr)                store(cpu_a, cpu_d, cpu_m);
            else if (dma_wr && dma_wg) store(dma_a, dma_d, dma_m);
            else if (sfu_wr && sfu_wg) store(sfu_wa, sfu_d, sfu_m);
            if (cpu_rd && ((dma_wr && !dma_wg) || (!dma_wr && sfu_wr && !sfu_wg))) partial_hits = partial_hits + 1;
            want_cpu = cpu_rd;             exp_cpu = model[cpu_a[2:0]];
            want_dma = dma_rd && dma_rg;   exp_dma = model[dma_a[2:0]];  use0_dma = dma_p0;
            want_a   = sfu_rda && sfua_g && sfub_g; exp_a = model[sfu_aa[2:0]]; use0_a = sfua_p0;
            want_b   = want_a && sfu_rdb;  exp_b = model[sfu_ba[2:0]];   use0_b = sfub_p0;
            if (cpu_rd) cpu_reads = cpu_reads + 1;

            // Waiting is only allowed while another master uses the bank
            if ((dma_wr && !dma_wg) || (dma_rd && !dma_rg)) begin held = held + 1; if (!cpu_wr && !cpu_rd && !sfu_wr && !sfu_rda) wait_dma = wait_dma + 1; end
            if ((sfu_wr && !sfu_wg) || (sfu_rda && !(sfua_g && sfub_g))) begin held = held + 1; if (!cpu_wr && !cpu_rd && !dma_wr && !dma_rd) wait_sfu = wait_sfu + 1; end
            if (wait_dma > longest) longest = wait_dma;
            if (wait_sfu > longest) longest = wait_sfu;

            @(posedge clk);
            if (dma_wr && dma_wg) dma_wr = 1'b0;
            if (dma_rd && dma_rg) dma_rd = 1'b0;
            if (sfu_wr && sfu_wg) sfu_wr = 1'b0;
            if (sfu_rda && sfua_g && sfub_g) {sfu_rda, sfu_rdb} = 2'b00;
        end

        // Nothing may be left out of place in the memory itself
        {cpu_wr, cpu_rd, dma_wr, dma_rd, sfu_wr, sfu_rda, sfu_rdb} = '0;
        repeat (3) @(posedge clk);
        for (i = 0; i < 8; i = i + 1) compare("final memory", u_mem.mem[i], model[i]);
        if (longest > 0) begin errors = errors + 1; $display("FAIL: a request waited %0d cycles without a reason", longest); end
        if (partial_hits < n / 1000) begin errors = errors + 1; $display("FAIL: only %0d writes were held back for a CPU read, the test does not reach that case", partial_hits); end
        if (errors != 0) begin $display("ARB_MASKED FAILED: %0d errors", errors); $fatal(1); end
        $display("ARB_MASKED PASSED: %0d cycles, %0d CPU reads, %0d requests held, %0d writes held back for a CPU read", n, cpu_reads, held, partial_hits);
        $finish;
    end
endmodule

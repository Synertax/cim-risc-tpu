`timescale 1ns/1ps
// =============================================================================
// Four places that gave wrong results without a word:
//   1. LayerNorm of large values: the variance was cut to 48 bits
//   2. cim_status read right behind cim.mac showed the product before
//   3. instruction codes that do not exist ran as something else
//   4. a write to the low word of the timer in the cycle in which it wraps still counted the high word up
// =============================================================================
module tb_range_and_traps;
    logic clk = 0, rst_n = 0;
    always #14 clk = ~clk;
    integer errors = 0, i, n;
    task automatic fail(input string what, input logic [31:0] got, input logic [31:0] want);
        errors = errors + 1; $display("ERROR: %s: 0x%08x, expected 0x%08x", what, got, want);
    endtask

    // --- 1. Vector unit with a memory of its own ---
    logic s_mw = 0, s_busy, s_done, s_ra, s_rb, s_we; logic [5:0] s_ma = 0; logic [31:0] s_md = 0, s_mr, s_aa, s_ad, s_ba, s_bd, s_wa, s_wd, araw, braw;
    logic [31:0] mem [0:255];
    tpu_sfu u_sfu (.clk, .rst_n, .mmio_we(s_mw), .mmio_addr(s_ma), .mmio_wdata(s_md), .mmio_rdata(s_mr), .sfu_busy(s_busy), .sfu_done(s_done),
        .rd_a_re(s_ra), .rd_a_addr(s_aa), .rd_a_data(s_ad), .rd_b_re(s_rb), .rd_b_addr(s_ba), .rd_b_data(s_bd),
        .rd_gnt(1'b1), .wr_we(s_we), .wr_addr(s_wa), .wr_data(s_wd), .wr_gnt(1'b1));
    always @(posedge clk) begin
        araw <= mem[s_aa[9:2]]; braw <= mem[s_ba[9:2]]; s_ad <= araw; s_bd <= braw;
        if (s_we) mem[s_wa[9:2]] <= s_wd;
    end
    task automatic sset(input [5:0] a, input [31:0] d); @(negedge clk); s_mw = 1; s_ma = a; s_md = d; @(negedge clk); s_mw = 0; endtask
    // len values: half +a, half -a, so mean 0 and deviation a. inv_std = floor(2^24 / isqrt(a*a + 1 << 16)) as in the unit, y = (x * inv_std) >> 8
    task automatic norm(input longint a, input int len);
        longint root, inv, y;
        root = 64'(a) << 8; if (root > 64'hFFFFFFFF) root = 64'hFFFFFFFF;          // isqrt((a*a + 1) << 16) for a >= 2
        for (i = 0; i < len; i = i + 1) begin mem[i] = (i & 1) ? -a : a; mem[64 + i] = 0; end
        sset(6'h00, 0); sset(6'h04, 64*4); sset(6'h08, 128*4); sset(6'h0C, len); sset(6'h10, 32'h00010000); sset(6'h14, (4 << 1) | 1);
        while (s_busy) @(negedge clk);
        s_ma = 6'h1C; #1 inv = s_mr;
        // the deviation the unit used must be within 1 % of a: inv * a is 2^8 * 2^8 / 2^8
        if (inv * a > 64'd260 + a) fail($sformatf("LayerNorm of +-%0d, 1/deviation in 1/256", a), inv, (256 + a/2) / a);
        for (i = 0; i < len; i = i + 1) begin
            y = $signed(mem[128 + i]); if (y > 1 || y < -1) begin fail($sformatf("LayerNorm of +-%0d, value %0d", a, i), mem[128 + i], (i & 1) ? -1 : 1); break; end
        end
    endtask

    // --- 2, 3. Programs on the CPU, written straight into the program memory ---
    logic halted, cpu_rst_n = 0;
    cim_soc_top u_dut (.clk, .rst_n(cpu_rst_n), .halted, .cim_busy(), .cim_done(), .dma_busy(), .sfu_busy(), .active_bank());
    integer pc;
    task automatic op(input [31:0] w); if (pc < 512) u_dut.u_imem_b0.mem[pc] = w; else u_dut.u_imem_b1.mem[pc - 512] = w; pc = pc + 1; endtask
    localparam logic [31:0] NOP = 32'h00000013, ECALL = 32'h00000073;
    function automatic [31:0] sw(input [4:0] r, input [11:0] a); sw = {a[11:5], r, 5'd0, 3'b010, a[4:0], 7'h23}; endfunction
    function automatic [31:0] li(input [4:0] r, input [11:0] v); li = {v, 5'd0, 3'b000, r, 7'h13}; endfunction
    function automatic [31:0] csrr(input [4:0] r, input [11:0] c); csrr = {c, 5'd0, 3'b010, r, 7'h73}; endfunction
    function automatic [31:0] csrw(input [11:0] c, input [4:0] r); csrw = {c, r, 3'b001, 5'd0, 7'h73}; endfunction
    task automatic run(input int limit);
        for (i = pc; i < 1024; i = i + 1) if (i < 512) u_dut.u_imem_b0.mem[i] = ECALL; else u_dut.u_imem_b1.mem[i - 512] = ECALL;
        cpu_rst_n = 0; repeat (3) @(negedge clk); cpu_rst_n = 1;
        n = 0; while (!halted && n < limit) begin @(negedge clk); n = n + 1; end
        if (!halted) fail("program does not halt", n, 0);
        repeat (4) @(negedge clk);
    endtask
    function automatic [31:0] dm(input int a); dm = u_dut.u_dmem_b0.mem[a]; endfunction

    // One code: does it trap with cause 2, leave its registers alone and come back behind itself?
    integer traps_bad = 0;
    task automatic code(input [31:0] w, input bit legal);
        pc = 0;
        op(li(5, 12'h100)); op(csrw(12'h305, 5));                                // mtvec = 0x100
        op(li(6, 12'h055)); op(li(7, 12'h200)); op(sw(0, 12'h0)); op(sw(6, 12'h80));    // x6 = 0x55, x7 = 0x200, flag = 0, memory 0x80 = 0x55
        op(w);
        op(sw(6, 12'h8)); op(li(5, 0)); op(csrw(12'h305, 5)); op(ECALL);
        while (pc < 64) op(ECALL);
        op(csrr(8, 12'h342)); op(sw(8, 12'h0)); op(csrr(8, 12'h341)); op(sw(8, 12'h4));   // cause, place
        op(32'h00440413); op(csrw(12'h341, 8)); op(32'h30200073);                // mepc += 4, mret
        u_dut.u_dmem_b0.mem[0] = 32'hFFFFFFFF; run(400);
        if (!legal && (dm(0) !== 32'd2 || dm(1) !== 32'd24 || dm(2) !== 32'h55 || dm(32) !== 32'h55)) begin
            traps_bad = traps_bad + 1; fail($sformatf("code 0x%08x: cause", w), dm(0), 2); end
        if (legal && dm(0) !== 32'd0) begin traps_bad = traps_bad + 1; fail($sformatf("legal code 0x%08x trapped, cause", w), dm(0), 0); end
    endtask

    // --- 4. Timer ---
    logic t_we = 0, t_irq; logic [3:0] t_a = 0; logic [31:0] t_d = 0, t_r;
    cpu_timer u_t (.clk, .rst_n, .mmio_we(t_we), .mmio_addr(t_a), .mmio_wdata(t_d), .mmio_rdata(t_r), .irq(t_irq));
    task automatic tset(input [3:0] a, input [31:0] d); t_we = 1; t_a = a; t_d = d; @(negedge clk); t_we = 0; endtask

    initial begin
        repeat (3) @(negedge clk); rst_n = 1;
        norm(100, 16); norm(1 << 20, 16); norm((1 << 24) - 1, 16); norm(1 << 24, 2); norm(1 << 24, 16); norm(20000000, 16); norm(1 << 27, 16);

        // Two products in a row; the status is read in the cycles behind each start, and after the end
        pc = 0;
        op(32'h0000300B); op(32'h0000600B);                                      // cim.mac, cim.sync
        op(NOP); op(NOP); op(csrr(5, 12'hCC0)); op(sw(5, 12'h0));
        op(32'h0000300B); op(csrr(5, 12'hCC0)); op(csrr(6, 12'hCC0)); op(sw(5, 12'h4)); op(sw(6, 12'h8));
        op(32'h0000600B); op(NOP); op(NOP); op(csrr(5, 12'hCC0)); op(sw(5, 12'hC));
        run(2000);
        if (dm(0) !== 32'd2) fail("status after a product", dm(0), 2);
        if (dm(1) !== 32'd1) fail("status one instruction after cim.mac", dm(1), 1);
        if (dm(2) !== 32'd1) fail("status two instructions after cim.mac", dm(2), 1);
        if (dm(3) !== 32'd2) fail("status after the second product", dm(3), 2);

        code(32'h00003303, 0);      // load, funct3 3 (ld)
        code(32'h08006303, 0);      // load, funct3 6
        code(32'h08007303, 0);      // load, funct3 7
        code(32'h08003023, 0);      // store, funct3 3 (sd x0, 0x80(x0))
        code(32'h08005023, 0);      // store, funct3 5
        code(32'h00002463, 0);      // branch, funct3 2
        code(32'h00003463, 0);      // branch, funct3 3
        code(32'h00039367, 0);      // jalr, funct3 1
        code(32'h30204073, 0);      // the code of mret with funct3 4
        code(32'h30200373, 0);      // the code of mret with a destination
        code(32'h40209333, 0);      // sll with the bit of sub
        code(32'h04208333, 0);      // add, funct7 2
        code(32'h40109313, 0);      // slli with the bit of srai
        code(32'h02105313, 0);      // srli by 33 (only RV64 has it)
        code(32'hFFFFFFFF, 0);
        code(32'h00000000, 0);
        // neighbours that do exist
        code(32'h08002303, 1); code(32'h08004303, 1); code(32'h08005303, 1); code(32'h08001303, 1); code(32'h40208333, 1); code(32'h4020D333, 1); code(32'h02208333, 1);
        code(32'h40105313, 1); code(32'h00105313, 1); code(32'h00000463, 1); code(32'h0000000F, 1); code(32'h0000100F, 1); code(32'h34005373, 1); code(32'h000300B3, 1);

        // Timer: 5 to the low word in the cycle in which it wraps
        @(negedge clk); tset(4'h4, 7); tset(4'h0, 32'hFFFFFFFE); @(negedge clk); tset(4'h0, 5);
        t_a = 4'h4; #1 if (t_r !== 32'd7) fail("timer, high word after a write to the low one", t_r, 7);
        tset(4'h0, 32'hFFFFFFFF); @(negedge clk); t_a = 4'h4; #1 if (t_r !== 32'd8) fail("timer, high word after a wrap", t_r, 8);
        tset(4'h0, 32'hFFFFFFFF); tset(4'h4, 3); t_a = 4'h4; #1 if (t_r !== 32'd3) fail("timer, write to the high word", t_r, 3);

        if (errors == 0) $display("RANGE_AND_TRAPS PASSED"); else begin $display("RANGE_AND_TRAPS FAILED: %0d errors", errors); $fatal(1); end
        $finish;
    end
endmodule

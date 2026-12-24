`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_cim_soc_top_pnr
// Description: Drives the chip top (cim_soc_top_pnr) through its pins only. The
//              program boots from external memory and stores its results there,
//              so nothing inside the chip is preloaded or read back.
//
// Tests:
//   1. One dense INT8 matrix-vector product per SAR CTRL setting. The results
//      must be exact in every setting. ADC modes this chip does not have must
//      also raise adc_mode_err (0x4000_0300 bit 18) and leave CTRL[0] at 0.
//      CTRL[13], once a one-cycle evaluation, must read 0 and change nothing.
//   2. adc_mode_err stays set after software selects a good mode again, and
//      only a write of 1 to bit 18 clears it.
//   3. The boot loader never writes an instruction word that the fetch port is
//      reading. OpenRAM does not define that case. This is the one check on
//      signals inside the chip, at the pins of the two instruction SRAMs.
//
// Build: iverilog -g2012 -f rtl_files.f physical/full_chip/pnr/cim_sar_mmio_ctrl.sv
//        physical/full_chip/pnr/cim_soc_top_pnr.sv tb/tb_cim_soc_top_pnr.sv
// =============================================================================
module tb_cim_soc_top_pnr;
    import cim_isa_pkg::*;

    // External memory map (word addresses)
    localparam int W_BASE    = 0;     // Weights, 16 rows x 4 words
    localparam int A_BASE    = 64;    // Activations, 4 words
    localparam int RES_BASE  = 1024;  // Results, 32 words per case
    localparam int BOOT_BASE = 3072;  // Program, copied into IMEM at reset

    // 0x4000_0300 status words
    localparam logic [31:0] STAT_OK       = 32'h0002_0000;
    localparam logic [31:0] STAT_MODE_ERR = 32'h0006_0000;

    logic        clk, rst_n;
    logic        ext_csb0, ext_web0, ext_csb1;
    logic [3:0]  ext_wmask0;
    logic [11:0] ext_addr0, ext_addr1;
    logic [31:0] ext_din0, ext_raw0, ext_raw1;
    logic        halted, cim_busy, cim_done, dma_busy, sfu_busy, active_bank;

    cim_soc_top_pnr u_dut (.*);
    defparam u_dut.u_imem_b0.VERBOSE = 0;
    defparam u_dut.u_imem_b1.VERBOSE = 0;
    defparam u_dut.u_dmem_b0.VERBOSE = 0;
    defparam u_dut.u_dmem_b1.VERBOSE = 0;
    defparam u_dut.u_spad0.VERBOSE   = 0;
    defparam u_dut.u_spad1.VERBOSE   = 0;

    initial clk = 1'b0;
    always #14 clk = ~clk; // 28.0 ns SoC clock

    // External synchronous 1RW1R memory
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
        if (!ext_csb1) ext_raw1 <= #3.0 ext_mem[ext_addr1];
    end

    // -------------------------------------------------------------------------
    // Assembler
    // -------------------------------------------------------------------------
    integer pc_w;
    task automatic emit(input logic [31:0] insn);
        ext_mem[BOOT_BASE + pc_w] = insn;
        pc_w = pc_w + 1;
    endtask
    task automatic li(input logic [4:0] rd, input logic [31:0] val);
        logic [31:0] hi;
        hi = val[11] ? (val + 32'h0000_1000) : val;
        emit({hi[31:12], rd, OP_LUI});
        emit({val[11:0], rd, 3'b000, rd, OP_ALUI});
    endtask
    task automatic lw(input logic [4:0] rd, input logic [4:0] rs1, input logic [11:0] imm);
        emit({imm, rs1, 3'b010, rd, OP_LOAD});
    endtask
    task automatic sw(input logic [4:0] rs2, input logic [4:0] rs1, input logic [11:0] imm);
        emit({imm[11:5], rs2, rs1, 3'b010, imm[4:0], OP_STORE});
    endtask
    task automatic cim_i(input logic [2:0] op, input logic [4:0] rd, input logic [11:0] imm);
        emit({imm, 5'd0, op, rd, OP_CIM});
    endtask

    // Copy 16 weight rows from external memory to weight bank 0
    task automatic load_weights();
        integer loop_pc;
        logic [12:0] off;
        li(5'd2, BASE_MMIO_DMA);
        li(5'd3, BASE_EXT_MEM + W_BASE * 4); sw(5'd3, 5'd2, 12'h000); // SRC
        li(5'd3, BASE_CIM_WGT);              sw(5'd3, 5'd2, 12'h004); // DST
        li(5'd3, 32'h0010_0004);             sw(5'd3, 5'd2, 12'h008); // 16 rows x 4 words
        li(5'd3, 32'd16);                    sw(5'd3, 5'd2, 12'h00C); // SRC_STRIDE
                                             sw(5'd3, 5'd2, 12'h010); // DST_STRIDE
        li(5'd3, 32'd1);                     sw(5'd3, 5'd2, 12'h014); // START
        loop_pc = pc_w;
        lw(5'd4, 5'd2, 12'h014);
        emit({12'h001, 5'd4, 3'b111, 5'd4, OP_ALUI});
        off = (loop_pc - pc_w) * 4;
        emit({off[12], off[10:5], 5'd0, 5'd4, BR_NE, off[4:1], off[11], OP_BRANCH});
    endtask

    task automatic load_activations();
        integer g;
        li(5'd3, BASE_EXT_MEM + A_BASE * 4);
        for (g = 0; g < 4; g = g + 1) begin
            lw(5'd4, 5'd3, g * 4);
            emit({7'd0, 5'd4, 5'd0, CIM_LDA, g[4:0], OP_CIM});
        end
    endtask

    // -------------------------------------------------------------------------
    // Test 1 cases
    // -------------------------------------------------------------------------
    localparam int N_CASES = 8;
    logic [15:0] ctrl     [0:N_CASES-1]; // written to SAR CTRL
    logic [15:0] readback [0:N_CASES-1]; // what it must read back as (a zero latency or adc_bits field reads as 4 or 10)
    logic        has_mode [0:N_CASES-1]; // 1 = this chip has the selected mode
    initial begin
        ctrl[0] = 16'h0000; readback[0] = 16'h0A40; has_mode[0] = 1'b1; // exact digital, ADC off
        ctrl[1] = 16'h1519; readback[1] = 16'h1519; has_mode[1] = 1'b1; // analog, bit-sliced with weight flipping
        ctrl[2] = 16'h0A01; readback[2] = 16'h0A40; has_mode[2] = 1'b0; // 10-bit SAR
        ctrl[3] = 16'h0801; readback[3] = 16'h0840; has_mode[3] = 1'b0; // 8-bit SAR
        ctrl[4] = 16'h0609; readback[4] = 16'h0648; has_mode[4] = 1'b0; // 6-bit SAR, bit-sliced
        ctrl[5] = 16'h0519; readback[5] = 16'h0518; has_mode[5] = 1'b0; // 5-bit SAR, bit-sliced, no weight flipping
        ctrl[6] = 16'h1A01; readback[6] = 16'h1A40; has_mode[6] = 1'b0; // weight flipping without bit slicing
        ctrl[7] = 16'h3519; readback[7] = 16'h1519; has_mode[7] = 1'b1; // analog, asking for one-cycle evaluation
    end

    integer err_cnt;
    task automatic check(input string what, input integer n, input logic [31:0] got, input logic [31:0] want);
        if (got !== want) begin
            $display("FAIL %s [%0d]: got 0x%08x, want 0x%08x", what, n, got, want);
            err_cnt = err_cnt + 1;
        end
    endtask

    // Length of each product, counted on the cim_busy pin
    integer mac_len, mac_n;
    integer mac_cycles [0:N_CASES-1];
    initial begin mac_len = 0; mac_n = 0; end
    always @(posedge clk) begin
        if (cim_busy === 1'b1) mac_len <= mac_len + 1;
        else if (mac_len > 0) begin
            if (mac_n < N_CASES) mac_cycles[mac_n] <= mac_len;
            mac_n   <= mac_n + 1;
            mac_len <= 0;
        end
    end

    // Test 3
    integer imem_clashes;
    initial imem_clashes = 0;
    always @(posedge clk) begin
        if (!u_dut.u_imem_b0.csb0 && !u_dut.u_imem_b0.csb1 && (u_dut.u_imem_b0.addr0 == u_dut.u_imem_b0.addr1))
            imem_clashes <= imem_clashes + 1;
        if (!u_dut.u_imem_b1.csb0 && !u_dut.u_imem_b1.csb1 && (u_dut.u_imem_b1.addr0 == u_dut.u_imem_b1.addr1))
            imem_clashes <= imem_clashes + 1;
    end

    integer i, r, c, t, seed, cycles, bad_cols, life_base;
    logic signed [7:0]  w [0:15][0:15];
    logic signed [7:0]  a [0:15];
    logic signed [31:0] gold [0:15];

    initial begin
        err_cnt = 0;
        rst_n   = 1'b0;
        for (i = 0; i < 4096; i = i + 1) ext_mem[i] = 32'h0000_0013;

        // Random signed operands and their exact product
        seed = 1;
        for (r = 0; r < 16; r = r + 1) begin
            a[r] = $random(seed);
            ext_mem[A_BASE + r / 4][8 * (r % 4) +: 8] = a[r];
            for (c = 0; c < 16; c = c + 1) begin
                w[r][c] = $random(seed);
                ext_mem[W_BASE + r * 4 + c / 4][8 * (c % 4) +: 8] = w[r][c];
            end
        end
        for (c = 0; c < 16; c = c + 1) begin
            gold[c] = 32'sd0;
            for (r = 0; r < 16; r = r + 1) gold[c] = gold[c] + a[r] * w[r][c];
        end

        // Program: x1 = SAR CTRL (status is at +0x100), x20 = result pointer
        pc_w = 0;
        li(5'd1,  BASE_MMIO_SAR);
        li(5'd20, BASE_EXT_MEM + RES_BASE * 4);
        load_weights();
        load_activations();
        for (t = 0; t < N_CASES; t = t + 1) begin
            li(5'd5, {16'd0, ctrl[t]});
            sw(5'd5, 5'd1, 12'h000);
            lw(5'd6, 5'd1, 12'h000); sw(5'd6, 5'd20, 12'd72);  // CTRL readback
            cim_i(CIM_MAC, 5'd0, 12'd0);
            for (c = 0; c < 16; c = c + 1) begin
                cim_i(CIM_RD, 5'd6, c);
                sw(5'd6, 5'd20, c * 4);
            end
            lw(5'd6, 5'd1, 12'h100); sw(5'd6, 5'd20, 12'd64);  // status after the product
            li(5'd6, 32'h0004_0000); sw(5'd6, 5'd1, 12'h100);  // clear adc_mode_err
            lw(5'd6, 5'd1, 12'h100); sw(5'd6, 5'd20, 12'd68);
            emit({12'd128, 5'd20, 3'b000, 5'd20, OP_ALUI});
        end

        // Test 2: how long adc_mode_err lasts
        li(5'd5, 32'h0000_0A01);     sw(5'd5, 5'd1, 12'h000);  // unsupported mode...
                                     sw(5'd0, 5'd1, 12'h000);  // ...then a good one
        lw(5'd6, 5'd1, 12'h100);     sw(5'd6, 5'd20, 12'd0);
        li(5'd6, 32'h0000_FFFF);     sw(5'd6, 5'd1, 12'h100);  // clears the timeout bits only
        lw(5'd6, 5'd1, 12'h100);     sw(5'd6, 5'd20, 12'd4);
        li(5'd6, 32'h0004_0000);     sw(5'd6, 5'd1, 12'h100);
        lw(5'd6, 5'd1, 12'h100);     sw(5'd6, 5'd20, 12'd8);
        emit(32'h0000_0073); // HALT

        repeat (5) @(posedge clk);
        #3 rst_n = 1'b1;
        cycles = 0;
        while ((halted !== 1'b1) && (cycles < 20000)) begin
            @(posedge clk);
            cycles = cycles + 1;
        end
        repeat (4) @(posedge clk);
        if (halted !== 1'b1) begin
            $display("FAIL: the chip did not halt within %0d cycles of reset", cycles);
            $fatal(1);
        end

        for (t = 0; t < N_CASES; t = t + 1) begin
            i = RES_BASE + 32 * t;
            bad_cols = 0;
            for (c = 0; c < 16; c = c + 1)
                if (ext_mem[i + c] !== gold[c]) bad_cols = bad_cols + 1;
            $display("CTRL 0x%04x: %2d/16 columns exact, first column %0d (want %0d), %0d cycles, status 0x%08x",
                     ctrl[t], 16 - bad_cols, $signed(ext_mem[i]), gold[0], mac_cycles[t], ext_mem[i + 16]);
            check("columns wrong, case", t, bad_cols, 0);
            check("CTRL readback, case", t, ext_mem[i + 18], {16'd0, readback[t]});
            check("status after product, case", t, ext_mem[i + 16], has_mode[t] ? STAT_OK : STAT_MODE_ERR);
            check("status after clearing, case", t, ext_mem[i + 17], STAT_OK);
        end

        check("products run", 0, mac_n, N_CASES);
        check("cycles with CTRL[13] set", 7, mac_cycles[7], mac_cycles[1]);

        life_base = RES_BASE + 32 * N_CASES;
        check("adc_mode_err after selecting a good mode", 0, ext_mem[life_base + 0], STAT_MODE_ERR);
        check("adc_mode_err after clearing timeouts", 0,     ext_mem[life_base + 1], STAT_MODE_ERR);
        check("adc_mode_err after writing 1 to it", 0,       ext_mem[life_base + 2], STAT_OK);

        check("instruction words read while being written", 0, imem_clashes, 0);

        if (err_cnt != 0) begin
            $display("CHIP_TOP FAILED: %0d errors", err_cnt);
            $fatal(1);
        end
        $display("CHIP_TOP PASSED: booted from pins, %0d cycles", cycles);
        $finish;
    end
endmodule : tb_cim_soc_top_pnr

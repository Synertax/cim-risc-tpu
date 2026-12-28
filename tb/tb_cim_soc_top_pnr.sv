`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_cim_soc_top_pnr
// Description: Drives the chip top (cim_soc_top_pnr) through its pins only. The
//              program boots from external memory and stores its results there,
//              so nothing inside the chip is preloaded or read back.
//
// Tests:
//   1. Four products: dense INT8, INT4xINT4 and INT8xINT8 with zero-skip and
//      empty activation bits, and one on bank 7. Before each, the program
//      writes what used to switch on the ADCs of earlier versions to
//      0x4000_0200 and 0x4000_0300. Both must read 0 and change nothing.
//   2. The boot loader never writes an instruction word that the fetch port is
//      reading. OpenRAM does not define that case. This is the one check on
//      signals inside the chip, at the pins of the two instruction SRAMs.
//   3. Random products over all 8 weight banks: every precision, signed and
//      unsigned, zero-skip, accumulation. Results must match a plain integer
//      model, and cycle counts must be right.
//      +BOOTS=n runs n random programs instead of 2, +SEED=n changes them.
//   4. The hardware result path. The vector unit (adding a bias), the DMA, or
//      both at once fetch the results of random products by themselves, with
//      random shifts, into memory words or packed into scratchpad bytes at any
//      position. They start right after CIM.MAC, without waiting for it.
//      Meanwhile the CPU reads results with CIM.RD and loads the very words
//      being written. All of it must match a plain integer model, and no
//      other byte may change.
//
// Build: iverilog -g2012 -f rtl_files.f physical/full_chip/pnr/cim_soc_top_pnr.sv
//        tb/tb_cim_soc_top_pnr.sv
// =============================================================================
module tb_cim_soc_top_pnr;
    import cim_isa_pkg::*;

    // External memory map (word addresses)
    localparam int W_BASE    = 0;     // Weights, 64 words per bank
    localparam int A_BASE    = 512;   // Activations, 4 words per product
    localparam int RES_BASE  = 1024;  // Results, 32 words per product
    localparam int BOOT_BASE = 3072;  // Program, copied into IMEM at reset
    localparam int MAX_PROD  = 32;

    localparam int BIAS_BASE = 640;   // Test 4: 16 bias words per product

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

    integer err_cnt;
    task automatic check(input string what, input integer n, input logic [31:0] got, input logic [31:0] want);
        if (got !== want) begin
            $display("FAIL %s [%0d]: got 0x%08x, want 0x%08x", what, n, got, want);
            err_cnt = err_cnt + 1;
        end
    endtask

    // -------------------------------------------------------------------------
    // The products one program runs, and what each must return
    // -------------------------------------------------------------------------
    integer      n_prod;
    logic [10:0] p_cfg    [0:MAX_PROD-1]; // cim.cfg
    logic [2:0]  p_bank   [0:MAX_PROD-1];
    logic        p_accum  [0:MAX_PROD-1];

    logic [7:0]         wgt [0:7][0:15][0:15];
    logic [7:0]         act [0:MAX_PROD-1][0:15];
    logic signed [31:0] acc [0:15];

    // Operands as the array sees them: cfg[10:9] = 01 INT4xINT4, 10 INT8xINT4, 11 INT4xINT8; cfg[5] = unsigned activations
    function automatic logic signed [31:0] act_val(input logic [7:0] v, input logic [10:0] cfg);
        case ({cfg[9], cfg[5]})
            2'b00:   act_val = {{24{v[7]}}, v};
            2'b01:   act_val = {24'd0, v};
            2'b10:   act_val = {{28{v[3]}}, v[3:0]};
            default: act_val = {28'd0, v[3:0]};
        endcase
    endfunction
    function automatic logic signed [31:0] wgt_val(input logic [7:0] v, input logic [10:0] cfg);
        wgt_val = (cfg[10] ^ cfg[9]) ? {{28{v[3]}}, v[3:0]} : {{24{v[7]}}, v};
    endfunction

    // Cycles product t keeps cim_busy high: 1 per activation bit, plus 2
    function automatic integer cycle_budget(input integer t);
        cycle_budget = 2 + (p_cfg[t][9] ? 4 : 8);
    endfunction

    // -------------------------------------------------------------------------
    // Assembler and program generator
    // -------------------------------------------------------------------------
    integer pc_w, after_weights;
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
    task automatic addi(input logic [4:0] rd, input logic [4:0] rs1, input logic [11:0] imm);
        emit({imm, rs1, 3'b000, rd, OP_ALUI});
    endtask
    task automatic lw(input logic [4:0] rd, input logic [4:0] rs1, input logic [11:0] imm);
        emit({imm, rs1, 3'b010, rd, OP_LOAD});
    endtask
    task automatic sw(input logic [4:0] rs2, input logic [4:0] rs1, input logic [11:0] imm);
        emit({imm[11:5], rs2, rs1, 3'b010, imm[4:0], OP_STORE});
    endtask
    task automatic bne(input logic [4:0] rs1, input logic [4:0] rs2, input integer target);
        logic [12:0] off;
        off = (target - pc_w) * 4;
        emit({off[12], off[10:5], rs2, rs1, BR_NE, off[4:1], off[11], OP_BRANCH});
    endtask
    task automatic cim(input logic [2:0] op, input logic [4:0] rd, input logic [4:0] rs1, input logic [11:0] imm);
        emit({imm, rs1, op, rd, OP_CIM});
    endtask

    // x1 = 0x4000_0200 (no registers there), x20 = result pointer
    task automatic build_program();
        integer t, r, c, b, g, loop_pc;
        for (r = 0; r < 4096; r = r + 1) ext_mem[r] = 32'h0000_0013;
        for (b = 0; b < 8; b = b + 1) for (r = 0; r < 16; r = r + 1) for (c = 0; c < 16; c = c + 1)
            ext_mem[W_BASE + 64 * b + 4 * r + c / 4][8 * (c % 4) +: 8] = wgt[b][r][c];
        for (t = 0; t < n_prod; t = t + 1) for (r = 0; r < 16; r = r + 1)
            ext_mem[A_BASE + 4 * t + r / 4][8 * (r % 4) +: 8] = act[t][r];

        pc_w = 0;
        li(5'd1,  32'h4000_0200);
        li(5'd20, BASE_EXT_MEM + RES_BASE * 4);
        addi(5'd30, 5'd0, 12'd16);
        // Copy all 8 weight banks in one transfer
        li(5'd2, BASE_MMIO_DMA);
        li(5'd3, BASE_EXT_MEM + W_BASE * 4); sw(5'd3, 5'd2, 12'h000); // SRC
        li(5'd3, BASE_CIM_WGT);              sw(5'd3, 5'd2, 12'h004); // DST
        li(5'd3, 32'h0080_0004);             sw(5'd3, 5'd2, 12'h008); // 128 rows x 4 words
        sw(5'd30, 5'd2, 12'h00C);            sw(5'd30, 5'd2, 12'h010); // 16-byte strides
        addi(5'd3, 5'd0, 12'd1);             sw(5'd3, 5'd2, 12'h014); // START
        loop_pc = pc_w;
        lw(5'd4, 5'd2, 12'h014);
        emit({12'h001, 5'd4, 3'b111, 5'd4, OP_ALUI});
        bne(5'd4, 5'd0, loop_pc);

        after_weights = pc_w;
        li(5'd3, BASE_EXT_MEM + A_BASE * 4);
        for (t = 0; t < n_prod; t = t + 1) begin
            li(5'd5, 32'h0004_1519);      sw(5'd5, 5'd1, 12'h000); sw(5'd5, 5'd1, 12'h100);
            lw(5'd6, 5'd1, 12'h000);      sw(5'd6, 5'd20, 12'd64);
            cim(CIM_CFG, 5'd0, 5'd0, {1'b0, p_cfg[t]});
            for (g = 0; g < 4; g = g + 1) begin
                lw(5'd4, 5'd3, 16 * t + 4 * g);
                emit({7'd0, 5'd4, 5'd0, CIM_LDA, g[4:0], OP_CIM});
            end
            cim(CIM_MAC, 5'd0, 5'd0, {8'd0, p_bank[t], p_accum[t]});
            addi(5'd28, 5'd0, 12'd0);                                  // column
            addi(5'd29, 5'd20, 12'd0);
            loop_pc = pc_w;
            cim(CIM_RD, 5'd6, 5'd28, 12'd0);
            sw(5'd6, 5'd29, 12'd0);
            addi(5'd29, 5'd29, 12'd4);
            addi(5'd28, 5'd28, 12'd1);
            bne(5'd28, 5'd30, loop_pc);
            lw(5'd6, 5'd1, 12'h100);      sw(5'd6, 5'd20, 12'd68);
            addi(5'd20, 5'd20, 12'd128);
        end
    endtask

    // Length of each product, counted on the cim_busy pin
    integer mac_len, mac_n;
    integer mac_cycles [0:MAX_PROD-1];
    always @(posedge clk) begin
        if (cim_busy === 1'b1) mac_len = mac_len + 1;
        else if (mac_len > 0) begin
            if (mac_n < MAX_PROD) mac_cycles[mac_n] = mac_len;
            mac_n   = mac_n + 1;
            mac_len = 0;
        end
    end

    // -------------------------------------------------------------------------
    // Test 4
    // -------------------------------------------------------------------------
    localparam int R_NONE = 0, R_WORDS = 1, R_PACKED = 2;
    integer             r_sfu   [0:MAX_PROD-1]; // what the vector unit does: nothing, words in external memory, scratchpad bytes
    integer             r_dma   [0:MAX_PROD-1]; // same for the DMA
    logic               r_sync  [0:MAX_PROD-1]; // 1 = the CPU waits for the product first, so both units run freely
    logic               r_dma1  [0:MAX_PROD-1]; // 1 = the DMA starts first
    integer             r_gap   [0:MAX_PROD-1]; // instructions between the two starts
    integer             r_late  [0:MAX_PROD-1]; // instructions before the CPU starts to read along
    logic [23:0]        r_word  [0:MAX_PROD-1]; // which of the 5 scratchpad words its 8 loads read
    logic [4:0]         r_s1    [0:MAX_PROD-1]; // shift of the result window (cim.cfg)
    logic [4:0]         r_s2    [0:MAX_PROD-1]; // shift of the packed view (part of its address)
    logic               r_sp    [0:MAX_PROD-1]; // scratchpad 0 or 1
    integer             r_first [0:MAX_PROD-1]; // first byte
    logic [31:0]        r_fill  [0:MAX_PROD-1]; // what is in the scratchpad before
    logic signed [31:0] r_bias  [0:MAX_PROD-1][0:15];

    // Results of one product, 40 words: 16 result words, 8 values from CIM.RD, 8 loads made meanwhile, 5 scratchpad words after it
    localparam int SLOT5 = 40;

    // x2 = DMA, x22 = vector unit, x21 = first scratchpad word, x20 = result pointer
    task automatic build_result_path_program();
        integer t, j, c, g, loop_pc;
        logic [31:0] spad, bytes, words;
        build_program();                      // weights, activations and the weight transfer...
        pc_w = after_weights;                 // ...but other code for the products
        for (t = 0; t < n_prod; t = t + 1) for (c = 0; c < 16; c = c + 1) ext_mem[BIAS_BASE + 16 * t + c] = r_bias[t][c];
        li(5'd22, BASE_MMIO_SFU);
        li(5'd3, 32'h0001_0000); sw(5'd3, 5'd22, 12'h010);
        sw(5'd30, 5'd22, 12'h00C);
        li(5'd3, 32'h0001_0010); sw(5'd3, 5'd2, 12'h008);              // DMA: 1 row x 16 words
        li(5'd8, BASE_CIM_RES);
        sw(5'd8, 5'd22, 12'h000); sw(5'd8, 5'd2, 12'h000);             // both read the result window
        li(5'd9, BASE_EXT_MEM + A_BASE * 4);
        for (t = 0; t < n_prod; t = t + 1) begin
            spad  = (r_sp[t] ? BASE_SPAD1 : BASE_SPAD0) + (r_first[t] / 4) * 4;
            bytes = BASE_SPAD_I8 + {11'd0, r_s2[t], 3'd0, r_sp[t], 12'd0} + 4 * r_first[t];
            words = BASE_EXT_MEM + (RES_BASE + SLOT5 * t) * 4;
            cim(CIM_CFG, 5'd0, 5'd0, {1'b0, p_cfg[t][10:5], r_s1[t]});
            for (g = 0; g < 4; g = g + 1) begin
                lw(5'd4, 5'd9, 16 * t + 4 * g);
                emit({7'd0, 5'd4, 5'd0, CIM_LDA, g[4:0], OP_CIM});
            end
            li(5'd21, spad);
            li(5'd6, r_fill[t]);
            for (j = 0; j < 5; j = j + 1) sw(5'd6, 5'd21, 4 * j);
            if (r_sfu[t] != R_NONE) begin
                li(5'd3, (r_sfu[t] == R_WORDS) ? words : bytes);      sw(5'd3, 5'd22, 12'h008);
                li(5'd3, BASE_EXT_MEM + (BIAS_BASE + 16 * t) * 4);    sw(5'd3, 5'd22, 12'h004);
            end
            if (r_dma[t] != R_NONE) begin li(5'd3, (r_dma[t] == R_WORDS) ? words : bytes); sw(5'd3, 5'd2, 12'h004); end
            addi(5'd3, 5'd0, 12'd5);                                   // RES_ADD and start
            addi(5'd7, 5'd0, 12'd1);                                   // start
            cim(CIM_MAC, 5'd0, 5'd0, {8'd0, p_bank[t], p_accum[t]});
            if (r_sync[t]) cim(CIM_SYNC, 5'd0, 5'd0, 12'd0);
            if (r_dma1[t] && (r_dma[t] != R_NONE)) sw(5'd7, 5'd2, 12'h014);
            else if (r_sfu[t] != R_NONE)           sw(5'd3, 5'd22, 12'h014);
            if ((r_sfu[t] != R_NONE) && (r_dma[t] != R_NONE)) for (j = 0; j < r_gap[t]; j = j + 1) addi(5'd0, 5'd0, 12'd0);
            if (r_dma1[t] && (r_dma[t] != R_NONE)) begin if (r_sfu[t] != R_NONE) sw(5'd3, 5'd22, 12'h014); end
            else if (r_dma[t] != R_NONE)           sw(5'd7, 5'd2, 12'h014);
            for (j = 0; j < r_late[t]; j = j + 1) addi(5'd0, 5'd0, 12'd0);
            for (j = 0; j < 8; j = j + 1) begin                         // the CPU reads along
                addi(5'd28, 5'd0, (2 * j + t) % 16);
                cim(CIM_RD, 5'd6, 5'd28, 12'd0);      sw(5'd6, 5'd20, 64 + 4 * j);
                if (j % 4 == 1) begin                                   // four loads in four cycles
                    for (g = 0; g < 4; g = g + 1) lw(5'd10 + g[4:0], 5'd21, 4 * r_word[t][3 * (j - 1 + g) +: 3]);
                    for (g = 0; g < 4; g = g + 1) sw(5'd10 + g[4:0], 5'd20, 96 + 4 * (j - 1 + g));
                end
            end
            loop_pc = pc_w;
            lw(5'd4, 5'd2,  12'h014);
            lw(5'd5, 5'd22, 12'h014);
            emit({7'd0, 5'd5, 5'd4, 3'b110, 5'd4, 7'b0110011});         // or x4, x4, x5
            emit({12'h001, 5'd4, 3'b111, 5'd4, OP_ALUI});
            bne(5'd4, 5'd0, loop_pc);
            for (j = 0; j < 5; j = j + 1) begin lw(5'd6, 5'd21, 4 * j); sw(5'd6, 5'd20, 128 + 4 * j); end
            addi(5'd20, 5'd20, 4 * SLOT5);
        end
    endtask

    task automatic check_result_path();
        integer t, r, c, j, res, w, k;
        logic signed [31:0] v, v_sfu, v_dma;
        logic [7:0] old_b, new_b;
        logic [7:0] bytes [0:19];
        check("test 4 products run", 0, mac_n, n_prod);
        for (c = 0; c < 16; c = c + 1) acc[c] = 32'sd0;
        for (t = 0; t < n_prod; t = t + 1) begin
            res = RES_BASE + SLOT5 * t;
            for (j = 0; j < 20; j = j + 1) bytes[j] = r_fill[t][8 * (j % 4) +: 8];
            for (c = 0; c < 16; c = c + 1) begin
                if (!p_accum[t]) acc[c] = 32'sd0;
                for (r = 0; r < 16; r = r + 1)
                    acc[c] = acc[c] + act_val(act[t][r], p_cfg[t]) * wgt_val(wgt[p_bank[t]][r][c], p_cfg[t]);
                v_dma = acc[c] >>> r_s1[t];
                v_sfu = v_dma + r_bias[t][c];
                if (r_sfu[t] == R_WORDS) check("result word from the SFU", 100 * t + c, ext_mem[res + c], v_sfu);
                if (r_dma[t] == R_WORDS) check("result word from the DMA", 100 * t + c, ext_mem[res + c], v_dma);
                if ((r_sfu[t] == R_PACKED) || (r_dma[t] == R_PACKED)) begin
                    v = ((r_sfu[t] == R_PACKED) ? v_sfu : v_dma) >>> r_s2[t];
                    bytes[r_first[t] % 4 + c] = (v > 32'sd127) ? 8'h7F : (v < -32'sd128) ? 8'h80 : v[7:0];
                end
            end
            for (j = 0; j < 5; j = j + 1)
                check("scratchpad word", 100 * t + j, ext_mem[res + 32 + j], {bytes[4*j+3], bytes[4*j+2], bytes[4*j+1], bytes[4*j]});
            for (j = 0; j < 8; j = j + 1) begin
                check("CIM.RD during the transfer", 100 * t + j, ext_mem[res + 16 + j], acc[(2 * j + t) % 16]);
                w = ext_mem[res + 24 + j];
                for (k = 0; k < 4; k = k + 1) begin             // every byte the CPU saw is either still old or already new
                    old_b = r_fill[t][8 * k +: 8]; new_b = bytes[4 * r_word[t][3 * j +: 3] + k];
                    if ((w[8*k +: 8] !== old_b) && (w[8*k +: 8] !== new_b)) begin
                        $display("FAIL load during the transfer, product %0d, word %0d, byte %0d: got %02x, neither %02x nor %02x", t, r_word[t][3 * j +: 3], k, w[8*k +: 8], old_b, new_b);
                        err_cnt = err_cnt + 1;
                    end
                end
            end
        end
    endtask

    // Test 2
    integer imem_clashes;
    initial imem_clashes = 0;
    always @(posedge clk) begin
        if (!u_dut.u_imem_b0.csb0 && !u_dut.u_imem_b0.csb1 && (u_dut.u_imem_b0.addr0 == u_dut.u_imem_b0.addr1))
            imem_clashes <= imem_clashes + 1;
        if (!u_dut.u_imem_b1.csb0 && !u_dut.u_imem_b1.csb1 && (u_dut.u_imem_b1.addr0 == u_dut.u_imem_b1.addr1))
            imem_clashes <= imem_clashes + 1;
    end

    task automatic boot_and_run();
        integer cycles;
        emit(32'h0000_0073); // HALT
        if (pc_w > 1024) begin
            $display("FAIL: the program needs %0d words, IMEM has 1024", pc_w);
            $fatal(1);
        end
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        mac_len = 0; mac_n = 0;
        #3 rst_n = 1'b1;
        cycles = 0;
        repeat (10) @(posedge clk);
        while ((halted !== 1'b1) && (cycles < 60000)) begin
            @(posedge clk);
            cycles = cycles + 1;
        end
        repeat (4) @(posedge clk);
        if (halted !== 1'b1) begin
            $display("FAIL: the chip did not halt within %0d cycles of reset", cycles);
            $fatal(1);
        end
    endtask

    task automatic check_products(input logic verbose);
        integer t, r, c, res, bad_cols, budget;
        check("products run", 0, mac_n, n_prod);
        for (c = 0; c < 16; c = c + 1) acc[c] = 32'sd0;
        for (t = 0; t < n_prod; t = t + 1) begin
            res = RES_BASE + 32 * t;
            bad_cols = 0;
            for (c = 0; c < 16; c = c + 1) begin
                if (!p_accum[t]) acc[c] = 32'sd0;
                for (r = 0; r < 16; r = r + 1)
                    acc[c] = acc[c] + act_val(act[t][r], p_cfg[t]) * wgt_val(wgt[p_bank[t]][r][c], p_cfg[t]);
                if (ext_mem[res + c] !== acc[c]) bad_cols = bad_cols + 1;
            end
            budget = cycle_budget(t);
            if (verbose || (bad_cols != 0))
                $display("cfg 0x%03x bank %0d accum %b: %2d/16 columns exact, first column %0d (want %0d), %0d cycles",
                         p_cfg[t], p_bank[t], p_accum[t], 16 - bad_cols, $signed(ext_mem[res]), acc[0], mac_cycles[t]);
            check("columns wrong, product", t, bad_cols, 0);
            check("read of 0x4000_0200, product", t, ext_mem[res + 16], 32'd0);
            check("read of 0x4000_0300, product", t, ext_mem[res + 17], 32'd0);
            if (mac_cycles[t] != budget) begin
                $display("FAIL cycles, product [%0d]: got %0d, budget %0d", t, mac_cycles[t], budget);
                err_cnt = err_cnt + 1;
            end
        end
    endtask

    // Test 1
    task automatic directed(input logic [10:0] cfg, input logic [2:0] bank);
        integer r;
        p_cfg[n_prod] = cfg; p_bank[n_prod] = bank; p_accum[n_prod] = 1'b0;
        for (r = 0; r < 16; r = r + 1) act[n_prod][r] = act[0][r];
        n_prod = n_prod + 1;
    endtask

    integer i, b, r, c, t, k, seed, boot, boots, n_random, n_result;

    initial begin
        err_cnt = 0;
        rst_n   = 1'b0;
        if (!$value$plusargs("SEED=%d", seed))   seed  = 1;
        if (!$value$plusargs("BOOTS=%d", boots)) boots = 2;

        // ---------------------------------------------------------------------
        // Tests 1 and 2
        // ---------------------------------------------------------------------
        for (r = 0; r < 16; r = r + 1) act[0][r] = $random(seed);
        for (b = 0; b < 8; b = b + 1) for (r = 0; r < 16; r = r + 1) for (c = 0; c < 16; c = c + 1) wgt[b][r][c] = $random(seed);
        n_prod = 0;
        directed(11'h000, 3'd0);
        directed(11'h300, 3'd0);                            // INT4xINT4 with zero-skip, activation bit 3 empty
        for (r = 0; r < 16; r = r + 1) act[1][r] = 8'h07;
        directed(11'h100, 3'd0);                            // INT8xINT8 with zero-skip, only activation bits 4 and 5 used
        for (r = 0; r < 16; r = r + 1) act[2][r] = 8'h30;
        directed(11'h100, 3'd7);
        build_program();
        boot_and_run();
        check_products(1'b1);

        // ---------------------------------------------------------------------
        // Test 3
        // ---------------------------------------------------------------------
        n_random = 0;
        for (boot = 0; boot < boots; boot = boot + 1) begin
            for (r = 0; r < 16; r = r + 1) for (c = 0; c < 16; c = c + 1) begin
                wgt[0][r][c] = $random(seed);
                wgt[1][r][c] = $random(seed);
                wgt[2][r][c] = 8'h80;                                   // most negative
                wgt[3][r][c] = 8'hFF;                                   // -1
                wgt[4][r][c] = $random(seed) & 8'h11;                   // 6 of 8 weight bits empty
                wgt[5][r][c] = (r % 4 == 1) ? $random(seed) : 8'h00;    // mostly empty rows
                wgt[6][r][c] = $signed($random(seed)) % 8;              // small values
                wgt[7][r][c] = ($random(seed) & 1) ? 8'h7F : 8'h80;     // full scale
            end
            n_prod = 30;
            for (t = 0; t < n_prod; t = t + 1) begin
                k = $random(seed);
                p_bank[t]  = k[2:0];
                p_accum[t] = (k[4:3] == 2'd0);
                p_cfg[t]   = {k[6:5], k[7], 2'b00, k[8], 5'd0};         // precision, zero-skip, unsigned
                for (r = 0; r < 16; r = r + 1) begin
                    case (k[14:12])
                        3'd0:    act[t][r] = 8'h00;
                        3'd1:    act[t][r] = 8'h80;
                        3'd2:    act[t][r] = 8'hFF;
                        3'd3:    act[t][r] = $random(seed) & 8'h05;     // 6 of 8 activation bits empty
                        3'd4:    act[t][r] = (r == 5) ? $random(seed) : 8'h00;
                        default: act[t][r] = $random(seed);
                    endcase
                end
            end
            build_program();
            boot_and_run();
            check_products(1'b0);
            n_random = n_random + n_prod;
        end

        // ---------------------------------------------------------------------
        // Test 4
        // ---------------------------------------------------------------------
        n_result = 0;
        for (boot = 0; boot < 2 * boots; boot = boot + 1) begin
            n_prod = 9;
            for (t = 0; t < n_prod; t = t + 1) begin
                k = $random(seed);
                p_bank[t]   = k[2:0];
                p_accum[t]  = (t != 0) && (k[4:3] == 2'd0);
                p_cfg[t]    = {k[6:5], k[7], 2'b00, k[8], 5'd0};
                case ((t + k[11]) % 6)                                      // all kinds in every program
                    0:       begin r_sfu[t] = R_WORDS;  r_dma[t] = R_NONE;   end
                    1:       begin r_sfu[t] = R_NONE;   r_dma[t] = R_WORDS;  end
                    2:       begin r_sfu[t] = R_WORDS;  r_dma[t] = R_PACKED; end
                    3:       begin r_sfu[t] = R_PACKED; r_dma[t] = R_NONE;   end
                    4:       begin r_sfu[t] = R_NONE;   r_dma[t] = R_PACKED; end
                    default: begin r_sfu[t] = R_PACKED; r_dma[t] = R_WORDS;  end
                endcase
                r_sp[t]     = k[12];
                r_s1[t]     = (k[14:13] == 2'd0) ? k[19:15] : k[17:15];     // mostly small shifts
                r_s2[t]     = (k[21:20] == 2'd0) ? k[26:22] : k[24:22];
                r_fill[t]   = $random(seed);
                r_first[t]  = $unsigned($random(seed)) % 1005;
                r_sync[t]   = k[27];
                r_dma1[t]   = k[28];
                r_gap[t]    = k[31:29];
                r_late[t]   = $unsigned($random(seed)) % 12;
                for (i = 0; i < 8; i = i + 1) r_word[t][3 * i +: 3] = $unsigned($random(seed)) % 5;
                for (r = 0; r < 16; r = r + 1) act[t][r] = $random(seed);
                i = 4 + $unsigned($random(seed)) % 27;                      // biases from 5 to 31 bits
                for (c = 0; c < 16; c = c + 1) r_bias[t][c] = $signed($random(seed)) >>> i;
            end
            build_result_path_program();
            boot_and_run();
            check_result_path();
            n_result = n_result + n_prod;
        end

        check("instruction words read while being written", 0, imem_clashes, 0);
        if (err_cnt != 0) begin
            $display("CHIP_TOP FAILED: %0d errors", err_cnt);
            $fatal(1);
        end
        $display("CHIP_TOP PASSED: 4 directed and %0d random products and %0d hardware result transfers over %0d boots from pins", n_random, n_result, 3 * boots + 1);
        $finish;
    end
endmodule : tb_cim_soc_top_pnr

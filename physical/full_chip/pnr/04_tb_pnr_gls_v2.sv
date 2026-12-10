`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_pnr_gls_v2
// Description: ZERO-RTL, ZERO-FORCE Post-Route Gate-Level Simulation of
//              v2 cim_soc_top_pnr.nl.v at 28.0 ns (35.71 MHz) with real Sky130A
//              stdcells, real OpenRAM SRAM macros, hardened core/DMA/SFU .nl.v,
//              and 4x cim_bank_16x4.v + cim_col_adc.v physical analog models.
//              Supports both functional (-DFUNCTIONAL) and dual-corner SDF
//              (-gspecify -ginterconnect) modes.
// =============================================================================
module tb_pnr_gls_v2;
    // Inline ISA & SoC memory-map constants (zero dependency on rtl/*.sv)
    localparam logic [31:0] BASE_EXT_MEM  = 32'h1000_0000;
    localparam logic [31:0] BASE_MMIO_DMA = 32'h4000_0000;
    localparam logic [31:0] BASE_MMIO_SAR = 32'h4000_0200;

    localparam logic [6:0] OP_ALUI   = 7'b0010011;
    localparam logic [6:0] OP_LUI    = 7'b0110111;
    localparam logic [6:0] OP_LOAD   = 7'b0000011;
    localparam logic [6:0] OP_STORE  = 7'b0100011;
    localparam logic [6:0] OP_BRANCH = 7'b1100011;
    localparam logic [6:0] OP_CIM    = 7'b0001011;

    localparam logic [2:0] CIM_CFG = 3'b000;
    localparam logic [2:0] CIM_LDA = 3'b010;
    localparam logic [2:0] CIM_MAC = 3'b011;
    localparam logic [2:0] CIM_RD  = 3'b100;
    localparam logic [2:0] BR_NE   = 3'b001;

    logic        clk, rst_n;
    logic        ext_csb0, ext_web0, ext_csb1;
    logic [3:0]  ext_wmask0;
    logic [11:0] ext_addr0, ext_addr1;
    logic [31:0] ext_din0, ext_raw0, ext_raw1;
    logic        halted, cim_busy, cim_done, dma_busy, sfu_busy, active_bank;

    // Backing EXT_MEM (16 KB = 4096 x 32b synchronous 1RW1R SRAM)
    // Output delay #3.0 ns sits strictly inside SDC set_input_delay [1.50, 4.00] ns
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

    // Instantiate POST-ROUTE GATE-LEVEL NETLIST (ZERO FORCES!)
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

`ifdef SDF_FILE
    initial begin
        $display("SDF_ANNOTATE top=%s", `SDF_FILE);
        $sdf_annotate(`SDF_FILE, u_dut);
`ifdef SDF_CORE
        $display("SDF_ANNOTATE core=%s", `SDF_CORE);
        $sdf_annotate(`SDF_CORE, u_dut.u_core);
`endif
`ifdef SDF_DMA
        $display("SDF_ANNOTATE dma=%s", `SDF_DMA);
        $sdf_annotate(`SDF_DMA, u_dut.u_dma);
`endif
`ifdef SDF_SFU
        $display("SDF_ANNOTATE sfu=%s", `SDF_SFU);
        $sdf_annotate(`SDF_SFU, u_dut.u_sfu);
`endif
    end
`endif

    initial clk = 1'b0;
    always #14 clk = ~clk; // 28.0 ns SoC clock (35.71 MHz post-route signoff)

    function automatic logic [31:0] enc_i(input logic [11:0] imm, input logic [4:0] rs1, input logic [2:0] f3, input logic [4:0] rd, input logic [6:0] op);
        enc_i = {imm, rs1, f3, rd, op};
    endfunction
    function automatic logic [31:0] enc_s(input logic [11:0] imm, input logic [4:0] rs2, input logic [4:0] rs1, input logic [2:0] f3, input logic [6:0] op);
        enc_s = {imm[11:5], rs2, rs1, f3, imm[4:0], op};
    endfunction
    function automatic logic [31:0] enc_u(input logic [31:0] val, input logic [4:0] rd, input logic [6:0] op);
        enc_u = {val[31:12], rd, op};
    endfunction
    function automatic logic [31:0] enc_b(input int imm, input logic [4:0] rs2, input logic [4:0] rs1, input logic [2:0] f3);
        logic [12:0] o;
        o = imm[12:0];
        enc_b = {o[12], o[10:5], rs2, rs1, f3, o[4:1], o[11], OP_BRANCH};
    endfunction

    integer pc_w;
    task automatic emit(input logic [31:0] insn);
        begin
            if (pc_w < 512) u_dut.u_imem_b0.mem[pc_w]       = insn;
            else            u_dut.u_imem_b1.mem[pc_w - 512] = insn;
            pc_w = pc_w + 1;
        end
    endtask

    task automatic emit_li(input logic [4:0] rd, input logic [31:0] val);
        logic [31:0] hi;
        logic [11:0] lo;
        begin
            lo = val[11:0];
            hi = val[11] ? (val + 32'h0000_1000) : val;
            emit(enc_u(hi, rd, OP_LUI));
            emit(enc_i(lo, rd, 3'b000, rd, OP_ALUI));
        end
    endtask

    integer r, c, grp, loop_pc, cycles, err_cnt;
    integer dense_cyc, sparse_cyc, cur_mac_cyc, mac_idx;
    logic signed [7:0]  w_mat [0:15][0:15];
    logic signed [7:0]  a_dense [0:15];
    logic signed [7:0]  a_sparse [0:15];
    logic signed [31:0] gold_dense [0:15];
    logic signed [31:0] gold_sparse [0:15];
    logic [31:0] packed_w, phys_mmio_stat;

    always @(posedge clk) begin
        if (!rst_n) begin
            cycles      <= 0;
            cur_mac_cyc <= 0;
            dense_cyc   <= 0;
            sparse_cyc  <= 0;
            mac_idx     <= 0;
        end else begin
            cycles <= cycles + 1;
            if (cim_busy) cur_mac_cyc <= cur_mac_cyc + 1;
            else if (cur_mac_cyc > 0) begin
                if (mac_idx == 0) dense_cyc  <= cur_mac_cyc;
                else              sparse_cyc <= cur_mac_cyc;
                mac_idx     <= mac_idx + 1;
                cur_mac_cyc <= 0;
            end
        end
    end

    initial begin
        rst_n    = 1'b0;
        ext_raw0 = 32'd0;
        ext_raw1 = 32'd0;
        pc_w     = 0;
        err_cnt  = 0;

        for (r = 0; r < 512; r = r + 1) begin
            u_dut.u_imem_b0.mem[r] = 32'h0000_0013;
            u_dut.u_imem_b1.mem[r] = 32'h0000_0013;
            u_dut.u_dmem_b0.mem[r] = 32'd0;
            u_dut.u_dmem_b1.mem[r] = 32'd0;
        end
        for (r = 0; r < 256; r = r + 1) begin
            u_dut.u_spad0.mem[r] = 32'd0;
            u_dut.u_spad1.mem[r] = 32'd0;
        end
        for (r = 0; r < 4096; r = r + 1) ext_mem[r] = 32'd0;

        for (r = 0; r < 16; r = r + 1) begin
            a_dense[r]  = (r % 2 == 0) ? (8'sd17 + r * 3) : -(8'sd11 + r * 4);
            a_sparse[r] = 8'sd5;
            for (c = 0; c < 16; c = c + 1) begin
                if (c < 4)       w_mat[r][c] = -8'sd1 - r * 2 - c;
                else if (c < 8)  w_mat[r][c] =  8'sd3 * r - 8'sd20 + c;
                else if (c < 12) w_mat[r][c] = -8'sd50 + r * 7 - c * 3;
                else             w_mat[r][c] =  8'sd127 - r * 9 - c * 2;
            end
        end

        for (c = 0; c < 16; c = c + 1) begin
            gold_dense[c]  = 32'sd0;
            gold_sparse[c] = 32'sd0;
            for (r = 0; r < 16; r = r + 1) begin
                gold_dense[c]  = gold_dense[c]  + $signed(a_dense[r])  * $signed(w_mat[r][c]);
                gold_sparse[c] = gold_sparse[c] + $signed(a_sparse[r]) * $signed(w_mat[r][c]);
            end
        end
        for (r = 0; r < 16; r = r + 1) begin
            for (grp = 0; grp < 4; grp = grp + 1) begin
                ext_mem[r*4 + grp] = {
                    w_mat[r][grp*4 + 3], w_mat[r][grp*4 + 2],
                    w_mat[r][grp*4 + 1], w_mat[r][grp*4 + 0]
                };
            end
        end

        // 1. DMA stream 16x16 weights from EXT_MEM -> CIM Bank 1
        emit_li(5'd1, BASE_MMIO_DMA);
        emit_li(5'd2, BASE_EXT_MEM);
        emit_li(5'd3, 32'h3000_0100);
        emit_li(5'd4, 32'h0010_0004);
        emit_li(5'd5, 32'h0000_0010);
        emit(enc_s(12'h000, 5'd2, 5'd1, 3'b010, OP_STORE));
        emit(enc_s(12'h004, 5'd3, 5'd1, 3'b010, OP_STORE));
        emit(enc_s(12'h008, 5'd4, 5'd1, 3'b010, OP_STORE));
        emit(enc_s(12'h00C, 5'd5, 5'd1, 3'b010, OP_STORE));
        emit(enc_s(12'h010, 5'd5, 5'd1, 3'b010, OP_STORE));
        emit_li(5'd5, 32'h0000_0001);
        emit(enc_s(12'h014, 5'd5, 5'd1, 3'b010, OP_STORE));
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd6, OP_LOAD));
        emit(enc_i(12'h001, 5'd6, 3'b111, 5'd6, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd6, BR_NE));

        // 2. Enable WFS 1-bit bit-sliced physical CIM mode: SAR CTRL = 0x1519
        emit_li(5'd7, BASE_MMIO_SAR);
        emit_li(5'd8, 32'h0000_1519);
        emit(enc_s(12'h000, 5'd8, 5'd7, 3'b010, OP_STORE));

        // 3. Test 1: Dense signed GEMM + MMIO 0x4000_0300 read -> DMEM[32]
        for (grp = 0; grp < 4; grp = grp + 1) begin
            packed_w = {a_dense[grp*4+3], a_dense[grp*4+2], a_dense[grp*4+1], a_dense[grp*4+0]};
            emit_li(5'd9, packed_w);
            emit(enc_s(grp[11:0], 5'd9, 5'd0, CIM_LDA, OP_CIM));
        end
        emit(enc_i(12'h000, 5'd0, CIM_CFG, 5'd0, OP_CIM));
        emit(enc_i(12'd2,   5'd0, CIM_MAC, 5'd0, OP_CIM));
        for (c = 0; c < 16; c = c + 1) begin
            emit(enc_i(c[11:0], 5'd0, CIM_RD, 5'd10, OP_CIM));
            emit(enc_s(c[11:0] * 4, 5'd10, 5'd0, 3'b010, OP_STORE));
        end
        emit_li(5'd11, 32'h4000_0300);
        emit(enc_i(12'h000, 5'd11, 3'b010, 5'd12, OP_LOAD));
        emit(enc_s(12'd128, 5'd12, 5'd0, 3'b010, OP_STORE));

        // 4. Test 2: Sparse zero-skip GEMM + mid-MAC SAR CTRL overwrite immunity
        emit_li(5'd9, 32'h0505_0505);
        for (grp = 0; grp < 4; grp = grp + 1) begin
            emit(enc_s(grp[11:0], 5'd9, 5'd0, CIM_LDA, OP_CIM));
        end
        emit(enc_i(12'h100, 5'd0, CIM_CFG, 5'd0, OP_CIM));
        emit(enc_i(12'd2,   5'd0, CIM_MAC, 5'd0, OP_CIM));
        emit(enc_s(12'h000, 5'd0, 5'd7, 3'b010, OP_STORE));
        for (c = 0; c < 16; c = c + 1) begin
            emit(enc_i(c[11:0], 5'd0, CIM_RD, 5'd10, OP_CIM));
            emit(enc_s((16 + c) * 4, 5'd10, 5'd0, 3'b010, OP_STORE));
        end
        emit(32'h0000_0073); // HALT

        // Deassert reset inside SDC input-delay window [1.50, 4.00] ns
        repeat (5) @(posedge clk);
        #3.0 rst_n = 1'b1;

        while (!halted && cycles < 5000) @(posedge clk);
        if (halted !== 1'b1) begin
            $display("FAIL: Post-route GLS timed out without halting!");
            $finish(1);
        end
        repeat (5) @(posedge clk);

        for (c = 0; c < 16; c = c + 1) begin
            if ($signed(u_dut.u_dmem_b0.mem[c]) !== gold_dense[c]) begin
                $display("FAIL Dense col %0d: got %0d (0x%08x) exp %0d",
                         c, $signed(u_dut.u_dmem_b0.mem[c]), u_dut.u_dmem_b0.mem[c], gold_dense[c]);
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_dmem_b0.mem[16 + c]) !== gold_sparse[c]) begin
                $display("FAIL Sparse col %0d: got %0d (0x%08x) exp %0d",
                         c, $signed(u_dut.u_dmem_b0.mem[16 + c]), u_dut.u_dmem_b0.mem[16 + c], gold_sparse[c]);
                err_cnt = err_cnt + 1;
            end
        end

        phys_mmio_stat = u_dut.u_dmem_b0.mem[32];
        if (phys_mmio_stat !== 32'h0002_0000) begin
            $display("FAIL MMIO 0x4000_0300: got 0x%08x exp 0x00020000", phys_mmio_stat);
            err_cnt = err_cnt + 1;
        end
        if (sparse_cyc <= 0 || dense_cyc < sparse_cyc * 2) begin
            $display("FAIL Zero-skip speedup: dense=%0d sparse=%0d", dense_cyc, sparse_cyc);
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0) begin
            $display("PNR_POST_ROUTE_GLS PASSED! dense=%0d cyc, sparse=%0d cyc (%.2fx), mmio=0x%08x, total_cyc=%0d, forces=0, errors=0",
                     dense_cyc, sparse_cyc, real'(dense_cyc)/real'(sparse_cyc), phys_mmio_stat, cycles);
        end else begin
            $display("PNR_POST_ROUTE_GLS FAILED with %0d errors!", err_cnt);
            $finish(1);
        end
        $finish;
    end
endmodule

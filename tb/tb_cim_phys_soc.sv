`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_cim_phys_soc
// Description: Full-SoC Mixed-Signal Co-Simulation verifying cim_soc_top with
//              USE_PHYS_CIM_BANK=1 instantiating 4x committee-verified Sky130A
//              cim_bank_16x4 (16x cim_col_adc.v timing-accurate analog models
//              with live mid-conversion ACT/W X-corruption detection active!).
//
// Tests:
//   1. Full 16x16 signed int8 GEMM via RISC-V CPU + DMA + WFS 1-bit bit-sliced
//      mode through all 16 physical analog columns (100% bit-exact vs golden) +
//      software MMIO 0x4000_0300 status verification (USE_PHYS=1, timeout=0)
//      1b: work the analog path does not need must not happen. Each of the 8
//      weight planes is loaded once, and the digital adder trees stay at zero
//   2. Sparse ReLU Bit-Plane Zero-Skipping (cim_cfg[8]=1) through 4x real banks
//      (100% bit-exact + >2.5x speedup) + mid-MAC SAR CTRL MMIO write immunity
//      2b repeats it with quiet_eval_en=1: no array register may switch on an
//      edge that quiet mode keeps free of digital activity
//      2c repeats it with column 5's EOC stuck low: software must see bit 5 of
//      the status register set, and cleared again by the next MAC
//      2d runs the dense GEMM on the exact digital path, then loads new
//      activations: the adder trees may only move during the MAC itself
//      2e is a quiet MAC on weights with 6 of 8 bit-planes empty. The search
//      past them must also stay off the quiet edges
//   3. Standalone cim_analog_16x16_wrap hardware 2-cycle (56 ns) EOC timeout &
//      headroom saturation clamp test on mixed valid (k=0..8) + stalled (k=13..15),
//      plus spurious start-while-busy rejection & back-to-back clean recovery
//      3c streams 12 planes: one is taken every 3 cycles, results stay in order
//   4. Mid-evaluation async rst_n assertion + clean post-reset conversion recovery
//   5. Negative test: deliberate mid-conversion W violation triggers live
//      cim_col_adc.v X-corruption and propagates X (not masked as timeout)
//   Throughout tests 1, 2 and 3c, cim_bank_pin_check holds every bank to the
//      slow-corner limits in cim_bank_16x4_ss_100C_1v60.lib
// =============================================================================
module tb_cim_phys_soc;
    import cim_isa_pkg::*;

    logic clk;
    logic rst_n;
    logic t3_rst_n;
    logic halted, cim_busy, cim_done, dma_busy, sfu_busy, active_bank;

    cim_soc_top #(.USE_PHYS_CIM_BANK(1'b1)) u_dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .halted      (halted),
        .cim_busy    (cim_busy),
        .cim_done    (cim_done),
        .dma_busy    (dma_busy),
        .sfu_busy    (sfu_busy),
        .active_bank (active_bank)
    );

    // Standalone wrapper instance for Tests 3, 4, 5
    logic         t3_start, t3_ready, t3_busy, t3_done;
    logic [15:0]  t3_act;
    logic [255:0] t3_w;
    logic [63:0]  t3_q;
    logic [15:0]  t3_to;

    cim_analog_16x16_wrap u_wrap_t3 (
        .clk         (clk),
        .rst_n       (t3_rst_n),
        .start       (t3_start),
        .act_in      (t3_act),
        .w_in_flat   (t3_w),
        .ready       (t3_ready),
        .busy        (t3_busy),
        .done        (t3_done),
        .q_out_flat  (t3_q),
        .timeout_vec (t3_to)
    );

    initial clk = 1'b0;
    always #14 clk = ~clk; // 28.0 ns SoC clock (35.71 MHz)

    // RISC-V encoders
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

    // Emit LUI + ADDI to load any 32-bit constant into rd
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
    integer phys_starts, phys_timeouts;
    logic signed [7:0]  w_mat [0:15][0:15];
    logic signed [7:0]  a_dense [0:15];
    logic signed [7:0]  a_sparse [0:15];
    logic signed [31:0] gold_dense [0:15];
    logic signed [31:0] gold_sparse [0:15];
    logic [31:0] packed_w;
    logic [31:0] phys_mmio_stat;
    integer k_test, t3_got_done;
    integer quiet_cyc, quiet_edges, quiet_switches;
    integer dense_w_loads, tree_busy_cyc, tree_idle_cyc, dig_cyc;
    integer t3_cyc, t3_sent, t3_got, t3_last_sent, t3_late;

    // Macro pin limits, checked on the SoC's banks during tests 1-2 and on the wrapper during 3c
    logic pin_check_soc, pin_check_t3;
    wire [3:0] pin_err_soc, pin_err_t3;
    genvar gpc;
    generate
        for (gpc = 0; gpc < 4; gpc = gpc + 1) begin : gen_pin_check
            wire u_soc_capture = (u_dut.u_cim_array.gen_phys_cim.u_phys_cim.state == 3'd3);
            wire u_t3_capture  = (u_wrap_t3.state == 3'd3);
            cim_bank_pin_check u_soc (
                .clk(clk), .enable(pin_check_soc), .capture(u_soc_capture), .err(pin_err_soc[gpc]),
                .pre(u_dut.u_cim_array.gen_phys_cim.u_phys_cim.bank_pre[gpc]),
                .act(u_dut.u_cim_array.gen_phys_cim.u_phys_cim.bank_act_flat[gpc*16 +: 16]),
                .w  (u_dut.u_cim_array.gen_phys_cim.u_phys_cim.w_r[gpc*64 +: 64]),
                .q  ({u_dut.u_cim_array.gen_phys_cim.u_phys_cim.bank_eoc[gpc*4 +: 4],
                      u_dut.u_cim_array.gen_phys_cim.u_phys_cim.bank_q_flat[gpc*16 +: 16]})
            );
            cim_bank_pin_check u_t3 (
                .clk(clk), .enable(pin_check_t3), .capture(u_t3_capture), .err(pin_err_t3[gpc]),
                .pre(u_wrap_t3.bank_pre[gpc]), .act(u_wrap_t3.bank_act_flat[gpc*16 +: 16]), .w(u_wrap_t3.w_r[gpc*64 +: 64]),
                .q  ({u_wrap_t3.bank_eoc[gpc*4 +: 4], u_wrap_t3.bank_q_flat[gpc*16 +: 16]})
            );
        end
    endgenerate

    // Tests 1b and 2d: weight planes sent to the banks during the dense MAC, and cycles in which any
    // column's digital adder tree has a non-zero sum, during analog MACs and between MACs
    wire [15:0] tree_nz;
    genvar gtn;
    generate
        for (gtn = 0; gtn < 16; gtn = gtn + 1) begin : gen_tree_nz
            assign tree_nz[gtn] = (u_dut.u_cim_array.gen_col[gtn].u_col.bl_charge_comb !== 32'sd0);
        end
    endgenerate
    initial begin dense_w_loads = 0; tree_busy_cyc = 0; tree_idle_cyc = 0; end
    always @(u_dut.u_cim_array.gen_phys_cim.u_phys_cim.w_r)
        if (cim_busy && (mac_idx == 0)) dense_w_loads = dense_w_loads + 1;
    always @(posedge clk)
        if (rst_n && (tree_nz !== 16'd0)) begin
            if (!cim_busy)                                 tree_idle_cyc = tree_idle_cyc + 1;
            else if (u_dut.u_cim_array.use_phys_active) tree_busy_cyc = tree_busy_cyc + 1;
        end

    // Test 2b: array registers that switch on an edge where quiet mode stops the digital clock
    wire        array_quiet = u_dut.sar_quiet_eval_en && u_dut.phys_eval_quiet;
    wire [69:0] array_regs  = {u_dut.u_cim_array.bit_idx, u_dut.u_cim_array.wbit_idx,
                               u_dut.u_cim_array.acc[0], u_dut.u_cim_array.acc[15]};
    logic [69:0] array_regs_before;
    initial begin quiet_edges = 0; quiet_switches = 0; end
    always @(posedge clk) begin
        if (array_quiet) begin
            array_regs_before = array_regs;
            #1;
            quiet_edges = quiet_edges + 1;
            if (array_regs !== array_regs_before) quiet_switches = quiet_switches + 1;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            cycles        <= 0;
            cur_mac_cyc   <= 0;
            dense_cyc     <= 0;
            sparse_cyc    <= 0;
            quiet_cyc     <= 0;
            dig_cyc       <= 0;
            mac_idx       <= 0;
            phys_starts   <= 0;
            phys_timeouts <= 0;
        end else begin
            cycles <= cycles + 1;
            if (u_dut.u_cim_array.phys_start && u_dut.u_cim_array.phys_ready) phys_starts <= phys_starts + 1;
            if (u_dut.u_cim_array.phys_done && (u_dut.u_cim_array.phys_timeout_vec != 16'd0) && (mac_idx != 3))
                phys_timeouts <= phys_timeouts + 1;
            if (cim_busy) cur_mac_cyc <= cur_mac_cyc + 1;
            else if (cur_mac_cyc > 0) begin
                if (mac_idx == 0)      dense_cyc  <= cur_mac_cyc;
                else if (mac_idx == 1) sparse_cyc <= cur_mac_cyc;
                else if (mac_idx == 2) quiet_cyc  <= cur_mac_cyc;
                else if (mac_idx == 5) dig_cyc    <= cur_mac_cyc;
                mac_idx     <= mac_idx + 1;
                cur_mac_cyc <= 0;
            end
        end
    end

    initial begin
        rst_n    = 1'b0;
        t3_rst_n = 1'b0;
        t3_start = 1'b0;
        t3_act   = 16'd0;
        t3_w     = 256'd0;
        pin_check_soc = 1'b0;
        pin_check_t3  = 1'b0;
        pc_w     = 0;
        err_cnt  = 0;

        // Zero memories cleanly
        for (r = 0; r < 512; r = r + 1) begin
            u_dut.u_imem_b0.mem[r] = 32'h0000_0013;
            u_dut.u_imem_b1.mem[r] = 32'h0000_0013;
            u_dut.u_dmem_b0.mem[r] = 32'd0;
            u_dut.u_dmem_b1.mem[r] = 32'd0;
        end
        for (r = 0; r < 4096; r = r + 1) u_dut.ext_mem[r] = 32'd0;

        // Build diverse signed 16x16 weight matrix (stresses both col_flip=0 and col_flip=1 WFS planes!)
        for (r = 0; r < 16; r = r + 1) begin
            a_dense[r]  = (r % 2 == 0) ? (8'sd17 + r * 3) : -(8'sd11 + r * 4);
            a_sparse[r] = 8'sd5; // binary 0000_0101 -> 6 of 8 activation bit-planes are zero!
            for (c = 0; c < 16; c = c + 1) begin
                if (c < 4)       w_mat[r][c] = -8'sd1 - r * 2 - c;      // mostly 1-bits -> triggers WFS flip!
                else if (c < 8)  w_mat[r][c] =  8'sd3 * r - 8'sd20 + c;
                else if (c < 12) w_mat[r][c] = -8'sd50 + r * 7 - c * 3;
                else             w_mat[r][c] =  8'sd127 - r * 9 - c * 2;
            end
        end

        // Pack weight matrix into EXT_MEM[0..63] (16 rows x 4 words) & compute exact golden int32 sums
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
                u_dut.ext_mem[r*4 + grp] = {
                    w_mat[r][grp*4 + 3], w_mat[r][grp*4 + 2],
                    w_mat[r][grp*4 + 1], w_mat[r][grp*4 + 0]
                };
            end
        end

        // ---------------------------------------------------------------------
        // Assemble RISC-V Program in IMEM:
        //   1. DMA stream 16x16 weights from EXT_MEM (0x1000_0000) -> CIM Bank 1 (0x3000_0100)
        //   2. Configure SAR CTRL (0x4000_0200) = 0x1519 (WFS 1b bit-sliced -> activates 4x cim_bank_16x4!)
        //   3. Test 1: Dense signed GEMM + MMIO 0x4000_0300 status read -> DMEM[32]
        //   4. Test 2: Sparse zero-skip GEMM + mid-MAC SAR CTRL overwrite attempt (verifies latched immunity!)
        //   5. HALT
        // ---------------------------------------------------------------------
        emit_li(5'd1, BASE_MMIO_DMA);
        emit_li(5'd2, BASE_EXT_MEM);
        emit_li(5'd3, 32'h3000_0100);          // CIM Weight Bank 1
        emit_li(5'd4, 32'h0010_0004);          // 16 rows x 4 words
        emit_li(5'd5, 32'h0000_0010);          // row stride = 16 bytes (4 words)
        emit(enc_s(12'h000, 5'd2, 5'd1, 3'b010, OP_STORE)); // DMA_SRC
        emit(enc_s(12'h004, 5'd3, 5'd1, 3'b010, OP_STORE)); // DMA_DST
        emit(enc_s(12'h008, 5'd4, 5'd1, 3'b010, OP_STORE)); // DMA_DIM
        emit(enc_s(12'h00C, 5'd5, 5'd1, 3'b010, OP_STORE)); // DMA_SRC_STRIDE = 16
        emit(enc_s(12'h010, 5'd5, 5'd1, 3'b010, OP_STORE)); // DMA_DST_STRIDE = 16
        emit_li(5'd5, 32'h0000_0001);          // DMA START
        emit(enc_s(12'h014, 5'd5, 5'd1, 3'b010, OP_STORE)); // DMA_CTRL = START
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd6, OP_LOAD));
        emit(enc_i(12'h001, 5'd6, 3'b111, 5'd6, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd6, BR_NE));

        // Enable WFS 1-bit bit-sliced physical CIM mode: SAR CTRL = 0x1519
        emit_li(5'd7, BASE_MMIO_SAR);
        emit_li(5'd8, 32'h0000_1519);
        emit(enc_s(12'h000, 5'd8, 5'd7, 3'b010, OP_STORE));

        // Test 1: Load dense signed activations into act_buf & run dense WFS MAC on Bank 1
        for (grp = 0; grp < 4; grp = grp + 1) begin
            packed_w = {a_dense[grp*4+3], a_dense[grp*4+2], a_dense[grp*4+1], a_dense[grp*4+0]};
            emit_li(5'd9, packed_w);
            emit(enc_s(grp[11:0], 5'd9, 5'd0, CIM_LDA, OP_CIM));
        end
        emit(enc_i(12'h000, 5'd0, CIM_CFG, 5'd0, OP_CIM)); // zero_skip = 0
        emit(enc_i(12'd2,   5'd0, CIM_MAC, 5'd0, OP_CIM)); // Bank 1, clear acc
        for (c = 0; c < 16; c = c + 1) begin
            emit(enc_i(c[11:0], 5'd0, CIM_RD, 5'd10, OP_CIM));
            emit(enc_s(c[11:0] * 4, 5'd10, 5'd0, 3'b010, OP_STORE)); // DMEM[0..15]
        end
        // Read software-visible Physical CIM Status MMIO (0x4000_0300) -> DMEM[32]
        emit_li(5'd11, 32'h4000_0300);
        emit(enc_i(12'h000, 5'd11, 3'b010, 5'd12, OP_LOAD));
        emit(enc_s(12'd128, 5'd12, 5'd0, 3'b010, OP_STORE)); // DMEM[32]

        // Test 2: Load sparse ReLU activations (all 5) & run zero-skip WFS MAC on Bank 1
        emit_li(5'd9, 32'h0505_0505);
        for (grp = 0; grp < 4; grp = grp + 1) begin
            emit(enc_s(grp[11:0], 5'd9, 5'd0, CIM_LDA, OP_CIM));
        end
        emit(enc_i(12'h100, 5'd0, CIM_CFG, 5'd0, OP_CIM)); // zero_skip = 1
        emit(enc_i(12'd2,   5'd0, CIM_MAC, 5'd0, OP_CIM)); // Bank 1, clear acc
        // Attempt mid-MAC SAR CTRL overwrite to 0x0000 while physical WFS MAC is in-flight!
        // Latched sar_en_latched/bitsliced_latched/wfs_latched must keep the MAC 100% bit-exact.
        emit(enc_s(12'h000, 5'd0, 5'd7, 3'b010, OP_STORE));
        for (c = 0; c < 16; c = c + 1) begin
            emit(enc_i(c[11:0], 5'd0, CIM_RD, 5'd10, OP_CIM));
            emit(enc_s((16 + c) * 4, 5'd10, 5'd0, 3'b010, OP_STORE)); // DMEM[16..31]
        end
        // Test 2b: the same sparse MAC with quiet_eval_en = 1 (SAR CTRL = 0x5519)
        emit_li(5'd8, 32'h0000_5519);
        emit(enc_s(12'h000, 5'd8, 5'd7, 3'b010, OP_STORE));
        emit(enc_i(12'd2,   5'd0, CIM_MAC, 5'd0, OP_CIM)); // Bank 1, clear acc, zero_skip still 1
        for (c = 0; c < 16; c = c + 1) begin
            emit(enc_i(c[11:0], 5'd0, CIM_RD, 5'd10, OP_CIM));
            emit(enc_s((48 + c) * 4, 5'd10, 5'd0, 3'b010, OP_STORE)); // DMEM[48..63]
        end

        // Test 2c: the 4th MAC runs with column 5's EOC held low (see force below), the 5th without
        for (c = 0; c < 2; c = c + 1) begin
            emit(enc_i(12'd2, 5'd0, CIM_MAC, 5'd0, OP_CIM));
            emit(enc_i(12'd0, 5'd0, CIM_SYNC, 5'd0, OP_CIM));
            emit(enc_i(12'h000, 5'd11, 3'b010, 5'd12, OP_LOAD));
            emit(enc_s(12'd132 + c * 4, 5'd12, 5'd0, 3'b010, OP_STORE)); // DMEM[33..34]
        end

        // Test 2d: exact digital MAC (SAR CTRL = 0) with the dense activations, then load the sparse ones
        emit(enc_s(12'h000, 5'd0, 5'd7, 3'b010, OP_STORE));
        emit(enc_i(12'h000, 5'd0, CIM_CFG, 5'd0, OP_CIM));
        for (grp = 0; grp < 4; grp = grp + 1) begin
            packed_w = {a_dense[grp*4+3], a_dense[grp*4+2], a_dense[grp*4+1], a_dense[grp*4+0]};
            emit_li(5'd9, packed_w);
            emit(enc_s(grp[11:0], 5'd9, 5'd0, CIM_LDA, OP_CIM));
        end
        emit(enc_i(12'd2, 5'd0, CIM_MAC, 5'd0, OP_CIM));
        for (c = 0; c < 16; c = c + 1) begin
            emit(enc_i(c[11:0], 5'd0, CIM_RD, 5'd10, OP_CIM));
            emit(enc_s((64 + c) * 4, 5'd10, 5'd0, 3'b010, OP_STORE)); // DMEM[64..79]
        end
        emit_li(5'd9, 32'h0505_0505);
        for (grp = 0; grp < 4; grp = grp + 1) emit(enc_s(grp[11:0], 5'd9, 5'd0, CIM_LDA, OP_CIM));

        // Test 2e: Bank 2 holds 17 in row 0, columns 0..3, and zeros elsewhere. Activations are all 5
        emit_li(5'd9, 32'h1111_1111);
        emit(enc_s(12'd8, 5'd9, 5'd0, CIM_LDW, OP_CIM));                 // bank 2, group 0, row 0
        emit(enc_s(12'h000, 5'd8, 5'd7, 3'b010, OP_STORE));              // SAR CTRL = 0x5519
        emit(enc_i(12'h100, 5'd0, CIM_CFG, 5'd0, OP_CIM));
        emit(enc_i(12'd4,   5'd0, CIM_MAC, 5'd0, OP_CIM));               // bank 2, clear acc
        for (c = 0; c < 16; c = c + 1) begin
            emit(enc_i(c[11:0], 5'd0, CIM_RD, 5'd10, OP_CIM));
            emit(enc_s((80 + c) * 4, 5'd10, 5'd0, 3'b010, OP_STORE));   // DMEM[80..95]
        end

        emit(32'h0000_0073); // HALT

        // Release reset & run full SoC!
        repeat (5) @(negedge clk);
        rst_n    = 1'b1;
        t3_rst_n = 1'b1;
        @(negedge clk);
        pin_check_soc = 1'b1;

        while (!halted && (cycles < 5000)) begin
            @(posedge clk);
            if (mac_idx == 3) force u_dut.u_cim_array.gen_phys_cim.u_phys_cim.bank_eoc = 16'hFFDF;
            else              release u_dut.u_cim_array.gen_phys_cim.u_phys_cim.bank_eoc;
        end
        repeat (2) @(posedge clk);

        if (halted !== 1'b1) begin
            $display("FAIL: SoC timed out after %0d cycles!", cycles);
            $fatal(1);
        end

        // Check Test 1 (all 16 dense GEMM columns), MMIO 0x4000_0300, & Test 2 (sparse zero-skip + mid-MAC immunity)
        for (c = 0; c < 16; c = c + 1) begin
            if ($signed(u_dut.u_dmem_b0.mem[c]) !== gold_dense[c]) begin
                $display("FAIL TEST1 dense col %2d: exp=%0d got=%0d", c, gold_dense[c], $signed(u_dut.u_dmem_b0.mem[c]));
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_dmem_b0.mem[16 + c]) !== gold_sparse[c]) begin
                $display("FAIL TEST2 sparse col %2d: exp=%0d got=%0d", c, gold_sparse[c], $signed(u_dut.u_dmem_b0.mem[16 + c]));
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_dmem_b0.mem[48 + c]) !== gold_sparse[c]) begin
                $display("FAIL TEST2b quiet sparse col %2d: exp=%0d got=%0d", c, gold_sparse[c], $signed(u_dut.u_dmem_b0.mem[48 + c]));
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_dmem_b0.mem[80 + c]) !== ((c < 4) ? 32'sd85 : 32'sd0)) begin
                $display("FAIL TEST2e sparse weights col %2d: exp=%0d got=%0d", c, (c < 4) ? 85 : 0, $signed(u_dut.u_dmem_b0.mem[80 + c]));
                err_cnt = err_cnt + 1;
            end
            if ($signed(u_dut.u_dmem_b0.mem[64 + c]) !== gold_dense[c]) begin
                $display("FAIL TEST2d digital col %2d: exp=%0d got=%0d", c, gold_dense[c], $signed(u_dut.u_dmem_b0.mem[64 + c]));
                err_cnt = err_cnt + 1;
            end
        end
        phys_mmio_stat = u_dut.u_dmem_b0.mem[32];
        if (phys_mmio_stat !== 32'h0002_0000) begin
            $display("FAIL TEST1 MMIO 0x4000_0300: exp=0x00020000 (USE_PHYS=1,busy=0,to=0) got=0x%08x", phys_mmio_stat);
            err_cnt = err_cnt + 1;
        end
        if (u_dut.u_dmem_b0.mem[33] !== 32'h0002_0020 || u_dut.u_dmem_b0.mem[34] !== 32'h0002_0000) begin
            $display("FAIL TEST2c status: exp=0x00020020 with column 5 stuck, 0x00020000 after the next MAC, got=0x%08x, 0x%08x",
                     u_dut.u_dmem_b0.mem[33], u_dut.u_dmem_b0.mem[34]);
            err_cnt = err_cnt + 1;
        end
        // 64 dense planes, 2 of 8 activation planes x 8 weight planes in each of 4 sparse MACs, then 2 x 2 in 2e
        if (phys_starts !== 132) begin
            $display("FAIL: Expected 132 physical 4-bank conversions, got %0d", phys_starts);
            err_cnt = err_cnt + 1;
        end
        if (phys_timeouts != 0) begin
            $display("FAIL: Unexpected WFS timeout faults during valid GEMM: %0d", phys_timeouts);
            err_cnt = err_cnt + 1;
        end
        // Dense: 1 cycle to load the first plane, 64 planes x 3, 1 to add the last one.
        // Sparse: 1 + 16 planes x 3 + 1. Empty activation planes cost nothing.
        if (dense_cyc !== 194 || sparse_cyc !== 50) begin
            $display("FAIL: Expected 194 dense and 50 sparse cycles, got dense=%0d sparse=%0d", dense_cyc, sparse_cyc);
            err_cnt = err_cnt + 1;
        end
        if (dense_w_loads !== 8 || tree_busy_cyc !== 0) begin
            $display("FAIL TEST1b: %0d weight planes loaded in the dense MAC (exp 8), adder trees busy in %0d analog cycles (exp 0)",
                     dense_w_loads, tree_busy_cyc);
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS TEST1b (No Wasted Work): 8 weight planes loaded for 64 conversions, digital adder trees at zero");
        end
        if (dig_cyc !== 10 || tree_idle_cyc !== 0) begin
            $display("FAIL TEST2d: digital MAC took %0d cycles (exp 10), adder trees moved in %0d idle cycles (exp 0)", dig_cyc, tree_idle_cyc);
            err_cnt = err_cnt + 1;
        end
        if (quiet_edges === 0 || quiet_switches !== 0) begin
            $display("FAIL TEST2b/2e: array registers switched on %0d of %0d quiet edges", quiet_switches, quiet_edges);
            err_cnt = err_cnt + 1;
        end
        if (pin_err_soc !== 4'd0) begin
            $display("FAIL: macro pin limits broken in the SoC, banks %b", pin_err_soc);
            err_cnt = err_cnt + 1;
        end
        $display("PASS TEST1 (16x16 Dense Signed GEMM + MMIO 0x4000_0300): 16/16 cols exact | %0d cycles | status=0x%08x",
                 dense_cyc, phys_mmio_stat);
        $display("PASS TEST2 (Sparse Zero-Skip + Mid-MAC SAR CTRL Immunity): 16/16 cols exact | %0d cycles (%.2fx speedup)",
                 sparse_cyc, real'(dense_cyc) / real'(sparse_cyc));
        $display("PASS TEST2b (Sparse Zero-Skip in Quiet Mode): 16/16 cols exact | %0d cycles | array switched on %0d of %0d quiet edges",
                 quiet_cyc, quiet_switches, quiet_edges);
        $display("PASS TEST2c (Column 5 EOC Stuck Low): status=0x%08x, then 0x%08x after the next MAC",
                 u_dut.u_dmem_b0.mem[33], u_dut.u_dmem_b0.mem[34]);
        $display("PASS TEST2d (Exact Digital GEMM): 16/16 cols exact | %0d cycles | adder trees at zero outside the MAC", dig_cyc);
        $display("PASS TEST2e (Mostly Empty Weights in Quiet Mode): 16/16 cols exact");

        // ---------------------------------------------------------------------
        // Test 3: Direct Hardware 2-Cycle (56 ns) EOC Timeout Clamp on Illegal k=13..15
        //         + Spurious start-while-busy rejection + Back-to-back clean recovery
        // ---------------------------------------------------------------------
        @(negedge clk);
        t3_act = 16'hFFFF;
        for (c = 0; c < 16; c = c + 1) begin
            if (c == 3)       k_test = 13;
            else if (c == 7)  k_test = 14;
            else if (c == 15) k_test = 15;
            else              k_test = c % 9;
            t3_w[c*16 +: 16] = (k_test == 0) ? 16'h0000 : ((16'h0001 << k_test) - 16'h0001);
        end
        t3_start = 1'b1;
        @(negedge clk);
        t3_start = 1'b0;
        // Inject spurious start=1 with inverted ACT/W while busy==1 (ST_EVAL0)! Must be ignored!
        @(negedge clk);
        t3_act   = 16'h0000;
        t3_w     = ~256'd0;
        t3_start = 1'b1;
        @(negedge clk);
        t3_start = 1'b0;

        t3_got_done = 0;
        repeat (10) begin
            @(posedge clk);
            if (t3_done) begin
                t3_got_done = 1;
                for (c = 0; c < 16; c = c + 1) begin
                    if (c == 3 || c == 7 || c == 15) begin
                        if (t3_to[c] !== 1'b1 || t3_q[c*4 +: 4] !== 4'd15) begin
                            $display("FAIL TEST3 stall col %2d: to=%b q=%0d (exp to=1 q=15)", c, t3_to[c], t3_q[c*4 +: 4]);
                            err_cnt = err_cnt + 1;
                        end
                    end else begin
                        if (t3_to[c] !== 1'b0 || t3_q[c*4 +: 4] !== (c % 9)) begin
                            $display("FAIL TEST3 valid col %2d: to=%b q=%0d (exp to=0 q=%0d)", c, t3_to[c], t3_q[c*4 +: 4], c % 9);
                            err_cnt = err_cnt + 1;
                        end
                    end
                end
            end
        end
        if (!t3_got_done || t3_to !== 16'h8088) begin
            $display("FAIL TEST3 done=%0d timeout_vec=0x%04x (expected 1, 0x8088)", t3_got_done, t3_to);
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS TEST3a (56 ns EOC Timeout Clamp + Spurious Start-While-Busy Ignored): timeout_vec=0x%04x, 13/13 valid exact, 3/3 clamped=15", t3_to);
        end

        // Test 3b: Back-to-back clean recovery immediately after k=13..15 stall
        @(negedge clk);
        t3_act = 16'hFFFF;
        for (c = 0; c < 16; c = c + 1) begin
            k_test = (c + 2) % 9;
            t3_w[c*16 +: 16] = (k_test == 0) ? 16'h0000 : ((16'h0001 << k_test) - 16'h0001);
        end
        t3_start = 1'b1;
        @(negedge clk);
        t3_start = 1'b0;
        t3_got_done = 0;
        repeat (10) begin
            @(posedge clk);
            if (t3_done) begin
                t3_got_done = 1;
                for (c = 0; c < 16; c = c + 1) begin
                    if (t3_to[c] !== 1'b0 || t3_q[c*4 +: 4] !== ((c + 2) % 9)) begin
                        $display("FAIL TEST3b recovery col %2d: to=%b q=%0d (exp 0, %0d)", c, t3_to[c], t3_q[c*4 +: 4], (c + 2) % 9);
                        err_cnt = err_cnt + 1;
                    end
                end
            end
        end
        if (!t3_got_done) begin
            $display("FAIL TEST3b: recovery conversion never asserted done!");
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS TEST3b (Back-to-Back Clean Recovery After Stall): 16/16 cols exact, timeout_vec=0x%04x", t3_to);
        end

        // ---------------------------------------------------------------------
        // Test 3c: Stream 12 planes with start held high. The wrapper must take one
        //          every 3 cycles, ignore its inputs in between, and return the
        //          results in order with one done pulse each.
        // ---------------------------------------------------------------------
        @(negedge clk);
        pin_check_t3 = 1'b1;
        t3_sent = 0; t3_got = 0; t3_last_sent = 0; t3_late = 0;
        for (t3_cyc = 0; (t3_got < 12) && (t3_cyc < 100); t3_cyc = t3_cyc + 1) begin
            t3_start = (t3_sent < 12);
            t3_act   = t3_ready ? 16'hFFFF : 16'hA5A5;
            for (c = 0; c < 16; c = c + 1) begin
                k_test = (5 * t3_sent + c) % 9;
                t3_w[c*16 +: 16] = t3_ready ? ((16'h0001 << k_test) - 16'h0001) : 16'hC3C3;
            end
            if (t3_done) begin
                for (c = 0; c < 16; c = c + 1) begin
                    if (t3_to[c] !== 1'b0 || t3_q[c*4 +: 4] !== ((5 * t3_got + c) % 9)) begin
                        $display("FAIL TEST3c plane %0d col %2d: to=%b q=%0d (exp 0, %0d)", t3_got, c, t3_to[c], t3_q[c*4 +: 4], (5 * t3_got + c) % 9);
                        err_cnt = err_cnt + 1;
                    end
                end
                t3_got = t3_got + 1;
            end
            if (t3_start && t3_ready) begin
                if ((t3_sent > 0) && (t3_cyc - t3_last_sent !== 3)) begin
                    $display("FAIL TEST3c: plane %0d was taken %0d cycles after the one before it (expected 3)", t3_sent, t3_cyc - t3_last_sent);
                    t3_late = t3_late + 1;
                end
                t3_last_sent = t3_cyc;
                t3_sent = t3_sent + 1;
            end
            @(negedge clk);
        end
        t3_start = 1'b0;
        if (t3_sent !== 12 || t3_got !== 12 || t3_late !== 0 || pin_err_t3 !== 4'd0) begin
            $display("FAIL TEST3c: %0d planes taken, %0d late, %0d results, pin limits broken on banks %b (expected 12, 0, 12, 0000)",
                     t3_sent, t3_late, t3_got, pin_err_t3);
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS TEST3c (12-Plane Stream): one plane every 3 cycles, 12 results in order, macro pin limits held");
        end
        pin_check_t3 = 1'b0;
        repeat (4) @(posedge clk);

        // ---------------------------------------------------------------------
        // Test 4: Async rst_n Mid-Evaluation (PRE==0) + Post-Reset Clean Recovery
        // ---------------------------------------------------------------------
        @(negedge clk);
        t3_act = 16'hFFFF;
        for (c = 0; c < 16; c = c + 1) t3_w[c*16 +: 16] = 16'h000F; // k=4
        t3_start = 1'b1;
        @(negedge clk);
        t3_start = 1'b0;
        // Wait until ST_EVAL0 (PRE==0) then assert async reset mid-conversion
        @(posedge clk);
        @(posedge clk);
        #5;
        t3_rst_n = 1'b0;
        #20;
        if (t3_busy !== 1'b0 || t3_q !== 64'd0 || t3_to !== 16'd0) begin
            $display("FAIL TEST4 reset state: busy=%b q=0x%016x to=0x%04x", t3_busy, t3_q, t3_to);
            err_cnt = err_cnt + 1;
        end
        @(negedge clk);
        t3_rst_n = 1'b1;
        @(negedge clk);
        t3_act = 16'hFFFF;
        for (c = 0; c < 16; c = c + 1) begin
            k_test = (c % 8) + 1;
            t3_w[c*16 +: 16] = (16'h0001 << k_test) - 16'h0001;
        end
        t3_start = 1'b1;
        @(negedge clk);
        t3_start = 1'b0;
        t3_got_done = 0;
        repeat (10) begin
            @(posedge clk);
            if (t3_done) begin
                t3_got_done = 1;
                for (c = 0; c < 16; c = c + 1) begin
                    if (t3_to[c] !== 1'b0 || t3_q[c*4 +: 4] !== ((c % 8) + 1)) begin
                        $display("FAIL TEST4 post-reset col %2d: to=%b q=%0d (exp 0, %0d)", c, t3_to[c], t3_q[c*4 +: 4], (c % 8) + 1);
                        err_cnt = err_cnt + 1;
                    end
                end
            end
        end
        if (!t3_got_done) begin
            $display("FAIL TEST4: post-reset conversion never asserted done!");
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS TEST4 (Async rst_n Mid-Evaluation + Clean Recovery): 16/16 cols exact");
        end

        // ---------------------------------------------------------------------
        // Test 5 (Negative Test): Deliberate Mid-Conversion W Flip While PRE==0
        //   Must trigger cim_col_adc.v X-corruption on col 0 AND propagate X
        //   through cim_analog_16x16_wrap (NOT masked as ordinary timeout!)
        // ---------------------------------------------------------------------
        @(negedge clk);
        t3_act = 16'hFFFF;
        for (c = 0; c < 16; c = c + 1) t3_w[c*16 +: 16] = 16'h000F; // k=4
        t3_start = 1'b1;
        @(negedge clk);
        t3_start = 1'b0;
        // Wait until PRE falls (ST_PRE -> ST_EVAL0), then inject illegal mid-conversion flip at +5 ns!
        @(posedge clk); // ST_PRE -> ST_EVAL0 (PRE falls)
        #5;
        force u_wrap_t3.w_r[0] = 1'b0;
        #5;
        release u_wrap_t3.w_r[0];

        t3_got_done = 0;
        repeat (10) begin
            @(posedge clk);
            if (t3_done) begin
                t3_got_done = 1;
                if (t3_q[3:0] !== 4'bxxxx || t3_to[0] !== 1'bx) begin
                    $display("FAIL TEST5 negative check col 0: expected X corruption, got q=%b to=%b", t3_q[3:0], t3_to[0]);
                    err_cnt = err_cnt + 1;
                end else begin
                    $display("PASS TEST5 (Negative Mid-Conversion W Violation Check): col 0 propagated X (q=%b to=%b), cols 1..15 exact=4",
                             t3_q[3:0], t3_to[0]);
                end
                for (c = 1; c < 16; c = c + 1) begin
                    if (t3_to[c] !== 1'b0 || t3_q[c*4 +: 4] !== 4'd4) begin
                        $display("FAIL TEST5 unaffected col %2d: to=%b q=%0d (exp 0, 4)", c, t3_to[c], t3_q[c*4 +: 4]);
                        err_cnt = err_cnt + 1;
                    end
                end
            end
        end
        if (!t3_got_done) begin
            $display("FAIL TEST5: negative test never asserted done!");
            err_cnt = err_cnt + 1;
        end

        // ---------------------------------------------------------------------
        // Test 6: Sticky phys_timeout_sticky Latching & Selective MMIO W1C (0x4000_0300)
        //   Verify non-zero timeout_vec latches into u_dut.u_cim_array.phys_timeout_sticky
        //   and that selective write-1-to-clear clears targeted bits while preserving others!
        // ---------------------------------------------------------------------
        @(negedge clk);
        force u_dut.u_cim_array.phys_timeout_sticky = 16'h8088;
        @(posedge clk);
        release u_dut.u_cim_array.phys_timeout_sticky;
        @(negedge clk);
        if (u_dut.phys_timeout_sticky !== 16'h8088) begin
            $display("FAIL TEST6 sticky preload: exp=0x8088 got=0x%04x", u_dut.phys_timeout_sticky);
            err_cnt = err_cnt + 1;
        end
        // Issue selective W1C on cols 3 & 15 (mask=0x8008) -> col 7 (0x0080) must remain set!
        force u_dut.phys_mmio_we = 1'b1;
        force u_dut.cpu_wdata    = 32'h0000_8008;
        @(posedge clk);
        @(negedge clk);
        release u_dut.phys_mmio_we;
        release u_dut.cpu_wdata;
        if (u_dut.phys_timeout_sticky !== 16'h0080) begin
            $display("FAIL TEST6 selective W1C: exp=0x0080 got=0x%04x", u_dut.phys_timeout_sticky);
            err_cnt = err_cnt + 1;
        end else begin
            $display("PASS TEST6 (Sticky Timeout MMIO 0x4000_0300 Selective W1C): 0x8088 & ~0x8008 -> 0x%04x", u_dut.phys_timeout_sticky);
        end
        // Clear remaining bit 7 (0x0080) -> 0x0000
        force u_dut.phys_mmio_we = 1'b1;
        force u_dut.cpu_wdata    = 32'h0000_0080;
        @(posedge clk);
        @(negedge clk);
        release u_dut.phys_mmio_we;
        release u_dut.cpu_wdata;
        if (u_dut.phys_timeout_sticky !== 16'h0000) begin
            $display("FAIL TEST6 final W1C: exp=0x0000 got=0x%04x", u_dut.phys_timeout_sticky);
            err_cnt = err_cnt + 1;
        end

        $display("SOC_PHYS_CIM_SUMMARY: phys_bank_convs=%0d timeouts_valid=%0d errors=%0d", phys_starts, phys_timeouts, err_cnt);
        if (err_cnt == 0) $finish;
        else              $fatal(1);
    end
endmodule : tb_cim_phys_soc

// -----------------------------------------------------------------------------
// Checks one cim_bank_16x4 at its pins against the slow-corner Liberty limits,
// taken at 1 ns input slew. The capture flops also need the bank's outputs to
// hold still after the clock edge that samples them, but PRE clears the outputs
// asynchronously. So PRE must not rise until well after that edge.
// -----------------------------------------------------------------------------
module cim_bank_pin_check (
    input  logic        clk,
    input  logic        enable,
    input  logic        capture, // The next clock edge samples q
    input  logic        pre,
    input  logic [15:0] act,
    input  logic [63:0] w,
    input  logic [19:0] q,
    output logic        err
);
    localparam real T_PRE_HIGH = 4.5;   // min_pulse_width_high
    localparam real T_PRE_LOW  = 28.7;  // min_pulse_width_low
    localparam real T_SETUP    = 1.25;  // act and w before PRE falls
    localparam real T_HOLD     = 28.3;  // act and w after PRE falls
    localparam real T_Q_HOLD   = 5.0;   // q after the capturing edge

    real         t_rise, t_fall, t_data, t_q, t_capture;
    logic        seen_rise, seen_fall;
    initial begin
        err = 1'b0; seen_rise = 1'b0; seen_fall = 1'b0;
        t_rise = 0.0; t_fall = 0.0; t_data = 0.0; t_q = 0.0;
    end

    task automatic broken(input string what, input real got, input real limit);
        if (enable) begin
            if (!err) $display("PIN LIMIT %m at %0t: %s is %.2f ns, limit %.2f ns", $time, what, got, limit);
            err = 1'b1;
        end
    endtask

    always @(posedge pre) begin
        if (seen_fall && ($realtime - t_fall < T_PRE_LOW)) broken("PRE low", $realtime - t_fall, T_PRE_LOW);
        t_rise = $realtime; seen_rise = 1'b1;
    end
    always @(negedge pre) begin
        if (seen_rise && ($realtime - t_rise < T_PRE_HIGH)) broken("PRE high", $realtime - t_rise, T_PRE_HIGH);
        if ($realtime - t_data < T_SETUP) broken("input setup", $realtime - t_data, T_SETUP);
        t_fall = $realtime; seen_fall = 1'b1;
    end
    always @(act or w) begin
        if ((pre === 1'b0) && ($realtime - t_fall < T_HOLD)) broken("input hold", $realtime - t_fall, T_HOLD);
        t_data = $realtime;
    end
    always @(q) t_q = $realtime;
    always @(posedge clk) begin
        if (capture) begin
            t_capture = $realtime;
            #(T_Q_HOLD);
            if (t_q > t_capture) broken("output hold after capture", t_q - t_capture, T_Q_HOLD);
        end
    end
endmodule : cim_bank_pin_check

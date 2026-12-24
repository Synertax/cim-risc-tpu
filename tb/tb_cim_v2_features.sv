`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_cim_v2_features
// Description: Comprehensive v2 RTL verification with physical 4x cim_bank_16x4
//              array enabled (USE_PHYS_CIM_BANK=1, 28.0 ns SoC clock):
//                T0: Async-assert, 2-FF sync-deassert rst_sync_n reset timing
//                T1: Physical WFS INT8xINT8 MAC in 194 cycles
//                T2: MMIO 0x4000_0200[13], once a 1-cycle evaluation that misses
//                    timing, reads 0 and changes nothing
//                T3: Concurrent inactive-subbank DMA streaming during CIM.MAC
//                    + active-bank DMA stall safety
//                T4: INT4xINT4, INT4xINT8, INT8xINT4 precision modes (cfg[10:9])
//                T5: quiet_eval_en (MMIO 0x4000_0200[14]) 0-edge dig_clk gating
//                T6: All-op tpu_sfu regression under registered rd_addr checks
//                T7: Mid-cycle async rst_n assertion & clean post-reset recovery
// =============================================================================
module tb_cim_v2_features;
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
        .USE_PHYS_CIM_BANK(1'b1)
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
    always #14 clk = ~clk; // 28.0 ns SoC clock

    // Assembly encoders (matching tools/asm.py)
    function automatic logic [31:0] enc_r(input logic [6:0] f7, input logic [4:0] rs2, input logic [4:0] rs1, input logic [2:0] f3, input logic [4:0] rd, input logic [6:0] op);
        enc_r = {f7, rs2, rs1, f3, rd, op};
    endfunction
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
    task automatic emit(input logic [31:0] ins);
        begin
            if (pc_w < 512) u_dut.u_imem_b0.mem[pc_w]       = ins;
            else            u_dut.u_imem_b1.mem[pc_w - 512] = ins;
            pc_w = pc_w + 1;
        end
    endtask

    task automatic emit_li(input logic [4:0] rd, input logic [31:0] val);
        logic [31:0] hi, lo;
        begin
            if ($signed(val) >= -2048 && $signed(val) <= 2047) begin
                emit(enc_i(val[11:0], 5'd0, 3'b000, rd, OP_ALUI));
            end else begin
                lo = val[11:0];
                hi = val[31:12];
                if (val[11]) hi = (hi + 32'd1) & 32'hFFFFF;
                emit(enc_u({hi[19:0], 12'd0}, rd, OP_LUI));
                if (val[11:0] != 12'd0)
                    emit(enc_i(val[11:0], rd, 3'b000, rd, OP_ALUI));
            end
        end
    endtask

    task automatic emit_dma(input logic [31:0] src, input logic [31:0] dst, input int rows, input int words, input int sstr, input int dstr);
        int lp;
        begin
            emit_li(5'd6, src);
            emit(enc_s(12'h000, 5'd6, 5'd8, 3'b010, OP_STORE)); // DMA_SRC
            emit_li(5'd6, dst);
            emit(enc_s(12'h004, 5'd6, 5'd8, 3'b010, OP_STORE)); // DMA_DST
            emit_li(5'd6, {rows[15:0], words[15:0]});
            emit(enc_s(12'h008, 5'd6, 5'd8, 3'b010, OP_STORE)); // DMA_DIM
            emit_li(5'd6, sstr);
            emit(enc_s(12'h00C, 5'd6, 5'd8, 3'b010, OP_STORE)); // DMA_SRC_STRIDE
            emit_li(5'd6, dstr);
            emit(enc_s(12'h010, 5'd6, 5'd8, 3'b010, OP_STORE)); // DMA_DST_STRIDE
            emit(enc_i(12'h001, 5'd0, 3'b000, 5'd6, OP_ALUI));
            emit(enc_s(12'h014, 5'd6, 5'd8, 3'b010, OP_STORE)); // DMA_CTRL = 1
            lp = pc_w;
            emit(enc_i(12'h014, 5'd8, 3'b010, 5'd7, OP_LOAD));
            emit(enc_i(12'h001, 5'd7, 3'b111, 5'd7, OP_ALUI));
            emit(enc_b((lp - pc_w) * 4, 5'd0, 5'd7, BR_NE));
        end
    endtask

    task automatic emit_rd_cols(input int dmem_word_base);
        int lp, byte_base;
        begin
            byte_base = dmem_word_base * 4;
            emit(enc_i(12'd0, 5'd0, 3'b000, 5'd28, OP_ALUI));        // x28 = col = 0
            emit(enc_i(12'd16, 5'd0, 3'b000, 5'd29, OP_ALUI));       // x29 = 16
            emit_li(5'd30, byte_base);                                // x30 = dmem byte ptr
            lp = pc_w;
            emit(enc_i(12'd0, 5'd28, 3'b100, 5'd6, OP_CIM));          // cim.rd x6, x28, 0
            emit(enc_s(12'd0, 5'd6, 5'd30, 3'b010, OP_STORE));        // sw x6, 0(x30)
            emit(enc_i(12'd4, 5'd30, 3'b000, 5'd30, OP_ALUI));
            emit(enc_i(12'd1, 5'd28, 3'b000, 5'd28, OP_ALUI));
            emit(enc_b((lp - pc_w) * 4, 5'd29, 5'd28, BR_NE));
        end
    endtask

    task automatic emit_sfu(input logic [31:0] src_a, input logic [31:0] src_b, input logic [31:0] dst, input int len, input logic [31:0] param, input int ctrl_val);
        int lp;
        begin
            emit_li(5'd6, src_a); emit(enc_s(12'h000, 5'd6, 5'd9, 3'b010, OP_STORE));
            emit_li(5'd6, src_b); emit(enc_s(12'h004, 5'd6, 5'd9, 3'b010, OP_STORE));
            emit_li(5'd6, dst);   emit(enc_s(12'h008, 5'd6, 5'd9, 3'b010, OP_STORE));
            emit_li(5'd6, len);   emit(enc_s(12'h00C, 5'd6, 5'd9, 3'b010, OP_STORE));
            emit_li(5'd6, param); emit(enc_s(12'h010, 5'd6, 5'd9, 3'b010, OP_STORE));
            emit_li(5'd6, ctrl_val);
            emit(enc_s(12'h014, 5'd6, 5'd9, 3'b010, OP_STORE));
            lp = pc_w;
            emit(enc_i(12'h014, 5'd9, 3'b010, 5'd7, OP_LOAD));
            emit(enc_i(12'h001, 5'd7, 3'b111, 5'd7, OP_ALUI));
            emit(enc_b((lp - pc_w) * 4, 5'd0, 5'd7, BR_NE));
        end
    endtask

    // Signed operand & golden model helpers
    function automatic logic signed [7:0] to_i8(input int val);
        logic [7:0] b;
        b = val[7:0];
        to_i8 = $signed(b);
    endfunction

    function automatic logic signed [7:0] to_i4_sext(input int val);
        logic [3:0] n;
        n = val[3:0];
        to_i4_sext = {{4{n[3]}}, n};
    endfunction

    // Non-sign-extended upper-nibble garbage byte to verify INT4 hardware ignores [7:4]
    function automatic logic [7:0] to_i4_garbage(input int val);
        logic [3:0] n;
        n = val[3:0];
        to_i4_garbage = {(n[3] ? 4'h5 : 4'hA), n};
    endfunction

    function automatic logic signed [7:0] w_elem(input int mat_id, input int r, input int c);
        begin
            case (mat_id)
                0: w_elem = to_i8(13 * r + 29 * c + 8'hA5);
                1: w_elem = to_i4_sext(13 * r + 5 * c + 3);
                2: w_elem = to_i8(7 * r + 19 * c + 8'h33);
                default: w_elem = to_i8(11 * r + 23 * c + 8'h5C); // W2_NEW
            endcase
        end
    endfunction

    function automatic logic [7:0] w_ext_byte(input int mat_id, input int r, input int c);
        begin
            if (mat_id == 1) w_ext_byte = to_i4_garbage(13 * r + 5 * c + 3);
            else             w_ext_byte = w_elem(mat_id, r, c);
        end
    endfunction

    function automatic logic signed [7:0] x_elem(input int vec_id, input int r);
        begin
            if (vec_id == 0) x_elem = to_i8(17 * r + 8'hB3);
            else             x_elem = to_i4_sext(3 * r + 11);
        end
    endfunction

    function automatic logic [7:0] x_ext_byte(input int vec_id, input int r);
        begin
            if (vec_id == 0) x_ext_byte = x_elem(0, r);
            else             x_ext_byte = to_i4_garbage(3 * r + 11);
        end
    endfunction

    function automatic int golden_gemm(input int mat_id, input int vec_id, input int col);
        int r, s;
        s = 0;
        for (r = 0; r < 16; r = r + 1) begin
            s = s + int'(w_elem(mat_id, r, col)) * int'(x_elem(vec_id, r));
        end
        golden_gemm = s;
    endfunction

    function automatic logic signed [31:0] sig_q8(input logic signed [31:0] z);
        logic signed [31:0] s;
        s = 32'sd128 + (z >>> 2);
        if (s < 32'sd0)        sig_q8 = 32'sd0;
        else if (s > 32'sd256) sig_q8 = 32'sd256;
        else                   sig_q8 = s;
    endfunction

    // Continuous monitors (non-tautological analog wrapper state probes)
    wire [2:0] phys_state_mon = u_dut.u_cim_array.gen_phys_cim.u_phys_cim.state;
    integer total_cycles;
    integer cur_mac_cycles;
    integer mac_count;
    integer mac_cycles_log [0:15];
    integer pre_fall_eval_cnt;
    integer mid_eval_2cyc_cnt;
    integer dig_clk_at_pre_fall;
    integer dig_clk_at_mid_eval;
    integer dma_wr_during_quiet_edge;
    integer dma_bank1_writes;
    integer conc_bank1_writes [0:15]; // Bank 1 DMA writes that landed during each MAC
    integer dma_active_bank2_stalls;
    integer dma_bank2_post_mac_writes;
    integer illegal_active_bank_dma_wr;
    integer i_conc;

    always @(posedge clk) begin
        if (!rst_n) begin
            total_cycles                <= 0;
            cur_mac_cycles              <= 0;
            pre_fall_eval_cnt           <= 0;
            mid_eval_2cyc_cnt           <= 0;
            dma_wr_during_quiet_edge    <= 0;
            dma_bank1_writes            <= 0;
            for (i_conc = 0; i_conc < 16; i_conc = i_conc + 1) conc_bank1_writes[i_conc] <= 0;
            dma_active_bank2_stalls     <= 0;
            dma_bank2_post_mac_writes   <= 0;
            illegal_active_bank_dma_wr  <= 0;
        end else if (!halted) begin
            total_cycles <= total_cycles + 1;
            if (cim_busy) cur_mac_cycles <= cur_mac_cycles + 1;
            if (cim_done) begin
                if (mac_count < 16) mac_cycles_log[mac_count] <= cur_mac_cycles + 1;
                mac_count      <= mac_count + 1;
                cur_mac_cycles <= 0;
            end
            if (u_dut.sar_quiet_eval_en) begin
                if (phys_state_mon == 3'd1) begin
                    pre_fall_eval_cnt <= pre_fall_eval_cnt + 1;
                    if (u_dut.u_cim_array.use_dma_wr)
                        dma_wr_during_quiet_edge <= dma_wr_during_quiet_edge + 1;
                end
                if (phys_state_mon == 3'd2) begin
                    mid_eval_2cyc_cnt <= mid_eval_2cyc_cnt + 1;
                    if (u_dut.u_cim_array.use_dma_wr)
                        dma_wr_during_quiet_edge <= dma_wr_during_quiet_edge + 1;
                end
            end
            if (cim_busy && u_dut.u_cim_array.use_dma_wr) begin
                if (u_dut.u_cim_array.dma_cmd_bank == u_dut.u_cim_array.bank_latched) begin
                    illegal_active_bank_dma_wr <= illegal_active_bank_dma_wr + 1;
                end else if (u_dut.u_cim_array.dma_cmd_bank == 3'd1 && u_dut.u_cim_array.bank_latched == 3'd0) begin
                    conc_bank1_writes[mac_count] <= conc_bank1_writes[mac_count] + 1;
                end
            end
            if (u_dut.u_cim_array.use_dma_wr && (u_dut.u_cim_array.dma_cmd_bank == 3'd1))
                dma_bank1_writes <= dma_bank1_writes + 1;
            if (!cim_busy && u_dut.u_cim_array.use_dma_wr && (u_dut.u_cim_array.dma_cmd_bank == 3'd2) &&
                ((mac_count == 4) || ((mac_count == 3) && cim_done))) begin
                dma_bank2_post_mac_writes <= dma_bank2_post_mac_writes + 1;
            end
            if (cim_busy && (u_dut.u_cim_array.bank_latched == 3'd2) &&
                u_dut.dma_busy && u_dut.cim_dma_stall) begin
                dma_active_bank2_stalls <= dma_active_bank2_stalls + 1;
            end
        end
    end

    always @(posedge u_dut.dig_clk) begin
        if (rst_n && u_dut.sar_quiet_eval_en) begin
            if (phys_state_mon == 3'd1)
                dig_clk_at_pre_fall <= dig_clk_at_pre_fall + 1;
            if (phys_state_mon == 3'd2)
                dig_clk_at_mid_eval <= dig_clk_at_mid_eval + 1;
        end
    end

    integer i, r, g, c, err_cnt, lp_dma, lp_sfu, phase2_pc;
    logic [31:0] pk;
    int exp_v, got_v, exp_q8, exp_gelu, exp_silu, exp_res, exp_rq;
    int sm_sum, sm_val, ln_sum, ln_val, max_in_col, max_sm_col, max_in_v, max_sm_v;

    initial begin
        err_cnt              = 0;
        mac_count            = 0;
        dig_clk_at_pre_fall  = 0;
        dig_clk_at_mid_eval  = 0;
        rst_n                = 1'b0;
        #1; // Wait past cim_soc_top initial preload & verify async rst_sync_n=0 at t=1ps
        if (u_dut.rst_sync_n !== 1'b0) begin
            $display("FAIL T0: rst_sync_n not asynchronously cleared at t=0");
            err_cnt = err_cnt + 1;
        end

        // Clear IMEM/EXT
        for (i = 0; i < IMEM_WORDS; i = i + 1) begin
            if (i < 512) u_dut.u_imem_b0.mem[i]       = 32'h00000013;
            else         u_dut.u_imem_b1.mem[i - 512] = 32'h00000013;
        end
        for (i = 0; i < EXT_WORDS; i = i + 1) u_dut.ext_mem[i] = 32'd0;

        // Preload EXT_MEM matrices & vectors
        for (r = 0; r < 16; r = r + 1) begin
            for (g = 0; g < 4; g = g + 1) begin
                // W0 INT8 @ EXT[0..63] (0x1000_0000)
                pk = 32'd0;
                for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = w_elem(0, r, 4*g + c);
                u_dut.ext_mem[r*4 + g] = pk;

                // W1 INT4 with upper-nibble garbage @ EXT[128..191] (0x1000_0200)
                pk = 32'd0;
                for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = w_ext_byte(1, r, 4*g + c);
                u_dut.ext_mem[128 + r*4 + g] = pk;

                // W2 INT8 @ EXT[256..319] (0x1000_0400)
                pk = 32'd0;
                for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = w_ext_byte(2, r, 4*g + c);
                u_dut.ext_mem[256 + r*4 + g] = pk;

                // W2_NEW distinct INT8 overwrite matrix @ EXT[384..447] (0x1000_0600)
                pk = 32'd0;
                for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = w_ext_byte(3, r, 4*g + c);
                u_dut.ext_mem[384 + r*4 + g] = pk;
            end
        end
        for (g = 0; g < 4; g = g + 1) begin
            // X0 INT8 @ EXT[64..67] (0x1000_0100)
            pk = 32'd0;
            for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = x_ext_byte(0, 4*g + c);
            u_dut.ext_mem[64 + g] = pk;

            // X1 INT4 with upper-nibble garbage @ EXT[192..195] (0x1000_0300)
            pk = 32'd0;
            for (c = 0; c < 4; c = c + 1) pk[8*c +: 8] = x_ext_byte(1, 4*g + c);
            u_dut.ext_mem[192 + g] = pk;
        end
        // Residual/beta vector @ EXT[320..335] (0x1000_0500)
        for (c = 0; c < 16; c = c + 1) begin
            u_dut.ext_mem[320 + c] = (c * 13) - 64;
        end

        // ---------------------------------------------------------------------
        // Program 1 (Tests T1..T6)
        // Base regs: x8=DMA(0x4000_0000), x9=SFU(0x4000_0100), x10=SAR(0x4000_0200)
        // ---------------------------------------------------------------------
        pc_w = 0;
        emit_li(5'd8,  32'h4000_0000);
        emit_li(5'd9,  32'h4000_0100);
        emit_li(5'd10, 32'h4000_0200);

        // Load Bank 0 weights W0 and Bank 2 weights W2 + X0
        emit_dma(32'h1000_0000, 32'h3000_0000, 16, 4, 16, 16);
        emit_dma(32'h1000_0400, 32'h3000_0200, 16, 4, 16, 16);
        emit_dma(32'h1000_0100, 32'h3000_1000, 1,  4, 16, 16); // X0 -> act_buf

        // T1: Default 2-cyc physical WFS (SAR_CTRL = 0x1009), INT8xINT8 Bank 0
        emit_li(5'd6, 32'h0000_1009);
        emit(enc_s(12'h000, 5'd6, 5'd10, 3'b010, OP_STORE));
        emit(enc_i(12'h000, 5'd10, 3'b010, 5'd7, OP_LOAD));
        emit(enc_s(12'd96*4, 5'd7, 5'd0, 3'b010, OP_STORE));  // DMEM[96] = 0x1009
        emit(enc_i(12'h000, 5'd0, 3'b000, 5'd0, OP_CIM));     // cim.cfg 0 (INT8xINT8)
        emit(enc_i(12'd0, 5'd0, 3'b011, 5'd0, OP_CIM));       // cim.mac 0, bank 0
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));       // cim.sync
        emit_rd_cols(0);                                      // DMEM[0..15]

        // T2: Ask for the removed 1-cycle evaluation (SAR_CTRL = 0x3009), INT8xINT8 Bank 0
        emit_li(5'd6, 32'h0000_3009);
        emit(enc_s(12'h000, 5'd6, 5'd10, 3'b010, OP_STORE));
        emit(enc_i(12'h000, 5'd10, 3'b010, 5'd7, OP_LOAD));
        emit(enc_s(12'd97*4, 5'd7, 5'd0, 3'b010, OP_STORE));  // DMEM[97] = 0x1a49 (bit 13 locked at 0)
        emit(enc_i(12'd0, 5'd0, 3'b011, 5'd0, OP_CIM));       // cim.mac 0, bank 0
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));       // cim.sync
        emit_rd_cols(16);                                     // DMEM[16..31]

        // T3a: Concurrent inactive-subbank DMA (Bank 1 W1_i4 rows 0..7) while MAC runs on Bank 0.
        //      32 words at 3 cycles each fit inside the 194-cycle MAC; all 64 would not.
        emit_li(5'd6, 32'h0000_1009);
        emit(enc_s(12'h000, 5'd6, 5'd10, 3'b010, OP_STORE));
        emit_li(5'd6, 32'h1000_0200); emit(enc_s(12'h000, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit_li(5'd6, 32'h3000_0100); emit(enc_s(12'h004, 5'd6, 5'd8, 3'b010, OP_STORE)); // Bank 1!
        emit_li(5'd6, 32'h0008_0004); emit(enc_s(12'h008, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit_li(5'd6, 32'd16);        emit(enc_s(12'h00C, 5'd6, 5'd8, 3'b010, OP_STORE));
                                      emit(enc_s(12'h010, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit(enc_i(12'h001, 5'd0, 3'b000, 5'd6, OP_ALUI));
        emit(enc_i(12'd0, 5'd0, 3'b011, 5'd0, OP_CIM));       // START CIM MAC on Bank 0!
        emit(enc_s(12'h014, 5'd6, 5'd8, 3'b010, OP_STORE));   // START DMA to Bank 1!
        lp_dma = pc_w;
        emit(enc_i(12'h014, 5'd8, 3'b010, 5'd7, OP_LOAD));
        emit(enc_i(12'h001, 5'd7, 3'b111, 5'd7, OP_ALUI));
        emit(enc_b((lp_dma - pc_w) * 4, 5'd0, 5'd7, BR_NE));
        // Sample CSR_CIM_STATUS right after concurrent DMA finished (expect bit 0 cim_busy==1)
        emit(enc_i(CSR_CIM_STATUS, 5'd0, 3'b010, 5'd7, OP_SYS));
        emit(enc_s(12'd98*4, 5'd7, 5'd0, 3'b010, OP_STORE));  // DMEM[98]
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));       // cim.sync
        emit_rd_cols(32);                                     // DMEM[32..47] = Bank 0 uncorrupted
        emit_dma(32'h1000_0280, 32'h3000_0180, 8, 4, 16, 16); // Bank 1 rows 8..15

        // T3b: Active-bank DMA stall safety: MAC on Bank 2 (old W2) while DMA writes W2_NEW -> Bank 2
        emit_li(5'd6, 32'h1000_0600); emit(enc_s(12'h000, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit_li(5'd6, 32'h3000_0200); emit(enc_s(12'h004, 5'd6, 5'd8, 3'b010, OP_STORE)); // Bank 2!
        emit_li(5'd6, 32'h0010_0004); emit(enc_s(12'h008, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit(enc_i(12'h001, 5'd0, 3'b000, 5'd6, OP_ALUI));
        emit(enc_i(12'd4, 5'd0, 3'b011, 5'd0, OP_CIM));       // cim.mac 0, bank 2 (imm=(2<<1)|0=4)
        emit(enc_s(12'h014, 5'd6, 5'd8, 3'b010, OP_STORE));   // START DMA (W2_NEW) to Bank 2 -> MUST STALL!
        lp_dma = pc_w;
        emit(enc_i(12'h014, 5'd8, 3'b010, 5'd7, OP_LOAD));
        emit(enc_i(12'h001, 5'd7, 3'b111, 5'd7, OP_ALUI));
        emit(enc_b((lp_dma - pc_w) * 4, 5'd0, 5'd7, BR_NE));
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));
        emit_rd_cols(144);                                    // DMEM[144..159] = old W2*X0 uncorrupted!

        // T4: INT4xINT4, INT4xINT8, INT8xINT4 Precision Modes (with upper-nibble garbage on INT4 operands)
        emit_dma(32'h1000_0300, 32'h3000_1000, 1, 4, 16, 16); // X1_i4 (garbage [7:4]) -> act_buf
        // T4a: INT4xINT4 (Bank 1 W1_i4 * X1_i4, cfg = 0x200)
        emit(enc_i(12'h200, 5'd0, 3'b000, 5'd0, OP_CIM));
        emit(enc_i(12'd2, 5'd0, 3'b011, 5'd0, OP_CIM));       // cim.mac 0, bank 1 (imm=(1<<1)|0=2)
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));
        emit_rd_cols(48);                                     // DMEM[48..63]

        // T4b: INT4xINT8 (Bank 2 W2_NEW * X1_i4, cfg = 0x600)
        emit(enc_i(12'h600, 5'd0, 3'b000, 5'd0, OP_CIM));
        emit(enc_i(12'd4, 5'd0, 3'b011, 5'd0, OP_CIM));       // cim.mac 0, bank 2
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));
        emit_rd_cols(64);                                     // DMEM[64..79]

        // T4c: INT8xINT4 (Bank 1 W1_i4 * X0_i8, cfg = 0x400)
        emit_dma(32'h1000_0100, 32'h3000_1000, 1, 4, 16, 16); // X0_i8 -> act_buf
        emit(enc_i(12'h400, 5'd0, 3'b000, 5'd0, OP_CIM));
        emit(enc_i(12'd2, 5'd0, 3'b011, 5'd0, OP_CIM));       // cim.mac 0, bank 1
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));
        emit_rd_cols(80);                                     // DMEM[80..95]

        // T5a: quiet_eval_en = 1, bit 13 also set (SAR_CTRL = 0x7009) + overlapped CPU + DMA
        emit_li(5'd6, 32'h0000_7009);
        emit(enc_s(12'h000, 5'd6, 5'd10, 3'b010, OP_STORE));
        emit(enc_i(12'h000, 5'd10, 3'b010, 5'd7, OP_LOAD));
        emit(enc_s(12'd99*4, 5'd7, 5'd0, 3'b010, OP_STORE));  // DMEM[99] = 0x5a49 (bit 13 locked at 0)
        emit(enc_i(12'h000, 5'd0, 3'b000, 5'd0, OP_CIM));     // cfg = INT8xINT8
        // Setup concurrent Bank 1 DMA while quiet_eval_en=1 is active on Bank 0
        emit_li(5'd6, 32'h1000_0200); emit(enc_s(12'h000, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit_li(5'd6, 32'h3000_0100); emit(enc_s(12'h004, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit_li(5'd6, 32'h0010_0004); emit(enc_s(12'h008, 5'd6, 5'd8, 3'b010, OP_STORE));
        emit(enc_i(12'h001, 5'd0, 3'b000, 5'd6, OP_ALUI));
        emit(enc_i(12'd0, 5'd0, 3'b011, 5'd0, OP_CIM));       // START MAC Bank 0 (64 evals)
        emit(enc_s(12'h014, 5'd6, 5'd8, 3'b010, OP_STORE));   // START DMA Bank 1
        // Overlapped CPU arithmetic sum (sum 1..10 = 55) during quiet_eval_en pauses!
        emit(enc_i(12'd0, 5'd0, 3'b000, 5'd20, OP_ALUI));
        emit(enc_i(12'd1, 5'd0, 3'b000, 5'd21, OP_ALUI));
        emit(enc_i(12'd11, 5'd0, 3'b000, 5'd22, OP_ALUI));
        lp_sfu = pc_w;
        emit(enc_r(7'd0, 5'd21, 5'd20, 3'b000, 5'd20, OP_ALU));
        emit(enc_i(12'd1, 5'd21, 3'b000, 5'd21, OP_ALUI));
        emit(enc_b((lp_sfu - pc_w) * 4, 5'd22, 5'd21, BR_NE));
        emit(enc_s(12'd116*4, 5'd20, 5'd0, 3'b010, OP_STORE)); // DMEM[116] = 55
        lp_dma = pc_w;
        emit(enc_i(12'h014, 5'd8, 3'b010, 5'd7, OP_LOAD));
        emit(enc_i(12'h001, 5'd7, 3'b111, 5'd7, OP_ALUI));
        emit(enc_b((lp_dma - pc_w) * 4, 5'd0, 5'd7, BR_NE));
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));
        emit_rd_cols(100);                                     // DMEM[100..115]

        // T5b: quiet_eval_en = 1 + 2-cyc mode (SAR_CTRL = 0x5009), INT4xINT4 on Bank 1 (16 evals)
        emit_li(5'd6, 32'h0000_5009);
        emit(enc_s(12'h000, 5'd6, 5'd10, 3'b010, OP_STORE));
        emit(enc_i(12'h000, 5'd10, 3'b010, 5'd7, OP_LOAD));
        emit(enc_s(12'd176*4, 5'd7, 5'd0, 3'b010, OP_STORE)); // DMEM[176] = 0x5a49
        emit_dma(32'h1000_0300, 32'h3000_1000, 1, 4, 16, 16); // X1_i4
        emit(enc_i(12'h200, 5'd0, 3'b000, 5'd0, OP_CIM));     // cfg = INT4xINT4
        emit(enc_i(12'd2, 5'd0, 3'b011, 5'd0, OP_CIM));       // cim.mac 0, bank 1 (16 evals)
        emit(enc_i(12'd0, 5'd0, 3'b110, 5'd0, OP_CIM));
        emit_rd_cols(160);                                     // DMEM[160..175]
        emit(enc_s(12'h000, 5'd0, 5'd10, 3'b010, OP_STORE));   // Clear SAR_CTRL = 0

        // T6: All-op tpu_sfu regression (GELU, SiLU, RES_ADD, REQUANT_I8, SOFTMAX, LAYERNORM)
        // Copy DMEM[0..15] >>> 5 into SPAD0[0..15]
        emit(enc_i(12'd0, 5'd0, 3'b000, 5'd28, OP_ALUI));
        emit(enc_i(12'd64, 5'd0, 3'b000, 5'd29, OP_ALUI));     // 16*4=64 bytes
        emit_li(5'd30, 32'h2000_0000);
        lp_sfu = pc_w;
        emit(enc_i(12'd0, 5'd28, 3'b010, 5'd6, OP_LOAD));
        emit(enc_i({7'h20, 5'd5}, 5'd6, 3'b101, 5'd6, OP_ALUI)); // srai x6, x6, 5
        emit(enc_s(12'd0, 5'd6, 5'd30, 3'b010, OP_STORE));
        emit(enc_i(12'd4, 5'd28, 3'b000, 5'd28, OP_ALUI));
        emit(enc_i(12'd4, 5'd30, 3'b000, 5'd30, OP_ALUI));
        emit(enc_b((lp_sfu - pc_w) * 4, 5'd29, 5'd28, BR_NE));
        emit_dma(32'h1000_0500, 32'h2000_0040, 1, 16, 64, 64); // beta -> SPAD0[16..31]
        emit_sfu(32'h2000_0000, 32'h2000_0040, 32'h2000_1000, 16, 32'h0001_0000, 1);  // GELU
        emit_sfu(32'h2000_0000, 32'h2000_0040, 32'h2000_1040, 16, 32'h0001_0000, 3);  // SiLU
        emit_sfu(32'h2000_1000, 32'h2000_0040, 32'h2000_1080, 16, 32'h0001_0000, 5);  // RES_ADD
        emit_sfu(32'h0000_0000, 32'h2000_0040, 32'h2000_10C0, 16, 32'h0001_FF05, 11); // REQUANT(shift=5, zp=-1)
        emit_sfu(32'h2000_0000, 32'h2000_0040, 32'h2000_1100, 16, 32'h0001_0000, 7);  // SOFTMAX
        emit_sfu(32'h2000_0000, 32'h2000_0040, 32'h2000_1140, 16, 32'h0001_0000, 9);  // LAYERNORM

        emit(enc_i(12'd0, 5'd0, 3'b000, 5'd0, OP_SYS));       // HALT!

        // =====================================================================
        // T0: Initial 2-FF Reset Synchronizer Check
        // =====================================================================
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        #1;
        if (u_dut.rst_sync_n !== 1'b0) begin
            $display("FAIL T0: rst_sync_n released asynchronously without clk");
            err_cnt = err_cnt + 1;
        end
        @(posedge clk); #1;
        if (u_dut.rst_sync_n !== 1'b0) begin
            $display("FAIL T0: rst_sync_n released after 1 clk edge instead of 2");
            err_cnt = err_cnt + 1;
        end
        @(posedge clk); #1;
        if (u_dut.rst_sync_n !== 1'b1) begin
            $display("FAIL T0: rst_sync_n still low after 2 clk edges");
            err_cnt = err_cnt + 1;
        end

        while (!halted && (total_cycles < 20000)) @(posedge clk);
        repeat (3) @(posedge clk);
        if (!halted) begin
            $display("FAIL: Phase 1 did not halt within 20000 cycles (pc_w=%0d)!", pc_w);
            $fatal(1);
        end

        // Check T1 & T2 readback and MAC durations
        if (u_dut.u_dmem_b0.mem[96] !== 32'h0000_1a49) begin
            $display("FAIL T1: SAR_CTRL readback expected 0x1a49, got 0x%08x", u_dut.u_dmem_b0.mem[96]);
            err_cnt = err_cnt + 1;
        end
        if (u_dut.u_dmem_b0.mem[97] !== 32'h0000_1a49) begin
            $display("FAIL T2: SAR_CTRL readback expected 0x1a49, got 0x%08x", u_dut.u_dmem_b0.mem[97]);
            err_cnt = err_cnt + 1;
        end
        if (u_dut.u_dmem_b0.mem[98][0] !== 1'b1) begin
            $display("FAIL T3a: Expected cim_busy==1 when concurrent Bank-1 DMA finished, got status=0x%08x", u_dut.u_dmem_b0.mem[98]);
            err_cnt = err_cnt + 1;
        end
        if (u_dut.u_dmem_b0.mem[99] !== 32'h0000_5a49) begin
            $display("FAIL T5a: SAR_CTRL readback expected 0x5a49, got 0x%08x", u_dut.u_dmem_b0.mem[99]);
            err_cnt = err_cnt + 1;
        end
        if (u_dut.u_dmem_b0.mem[176] !== 32'h0000_5a49) begin
            $display("FAIL T5b: SAR_CTRL readback expected 0x5a49, got 0x%08x", u_dut.u_dmem_b0.mem[176]);
            err_cnt = err_cnt + 1;
        end
        if (u_dut.u_dmem_b0.mem[116] !== 32'd55) begin
            $display("FAIL T5: Overlapped CPU sum during quiet_eval_en expected 55, got %0d", u_dut.u_dmem_b0.mem[116]);
            err_cnt = err_cnt + 1;
        end

        // cim_busy cycles + 1 (the cim_done cycle). Busy = 1 to load the first plane, 3 per plane,
        // 1 to add the last one: 64 planes for INT8xINT8, 32 for mixed, 16 for INT4xINT4.
        if ((mac_count !== 9) ||
            (mac_cycles_log[0] !== 195) || (mac_cycles_log[1] !== 195) ||
            (mac_cycles_log[2] !== 195) || (mac_cycles_log[3] !== 195) ||
            (mac_cycles_log[4] !== 51)  ||
            (mac_cycles_log[5] !== 99)  || (mac_cycles_log[6] !== 99) ||
            (mac_cycles_log[7] !== 195) ||
            (mac_cycles_log[8] !== 51)) begin
            $display("FAIL SPEED: mac_count=%0d cycs=[%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d]",
                     mac_count, mac_cycles_log[0], mac_cycles_log[1], mac_cycles_log[2],
                     mac_cycles_log[3], mac_cycles_log[4], mac_cycles_log[5], mac_cycles_log[6],
                     mac_cycles_log[7], mac_cycles_log[8]);
            err_cnt = err_cnt + 1;
        end

        // Bank 1 gets 32 + 32 words around T3a and 64 in T5a. All of T3a's first 32 land during its MAC.
        // In T5a the quiet MAC leaves the DMA one clock in three, so only part of the 64 land during it.
        if ((dma_bank1_writes !== 128) || (conc_bank1_writes[2] !== 32) || (conc_bank1_writes[7] < 16) ||
            (illegal_active_bank_dma_wr !== 0) ||
            (dma_active_bank2_stalls <= 0) || (dma_bank2_post_mac_writes !== 64)) begin
            $display("FAIL T3 DMA: bank1=%0d conc_T3a=%0d conc_T5a=%0d illegal=%0d bank2_stalls=%0d bank2_post=%0d",
                     dma_bank1_writes, conc_bank1_writes[2], conc_bank1_writes[7], illegal_active_bank_dma_wr,
                     dma_active_bank2_stalls, dma_bank2_post_mac_writes);
            err_cnt = err_cnt + 1;
        end
        for (r = 0; r < 16; r = r + 1) begin
            for (c = 0; c < 16; c = c + 1) begin
                if (u_dut.u_cim_array.w_mem[2][r][c] !== w_elem(3, r, c)) begin
                    $display("FAIL T3b Bank-2 W2_NEW w_mem[%0d][%0d]: exp=%0d got=%0d",
                             r, c, w_elem(3, r, c), u_dut.u_cim_array.w_mem[2][r][c]);
                    err_cnt = err_cnt + 1;
                end
            end
        end
        if ((pre_fall_eval_cnt !== 80) || (mid_eval_2cyc_cnt !== 80) ||
            (dig_clk_at_pre_fall !== 0) || (dig_clk_at_mid_eval !== 0) || (dma_wr_during_quiet_edge !== 0)) begin
            $display("FAIL T5 QUIET: pre_fall=%0d (dig_edges=%0d) mid_eval=%0d (dig_edges=%0d) dma_edges=%0d",
                     pre_fall_eval_cnt, dig_clk_at_pre_fall, mid_eval_2cyc_cnt, dig_clk_at_mid_eval, dma_wr_during_quiet_edge);
            err_cnt = err_cnt + 1;
        end

        // Check all 16-col MAC outputs & SFU outputs
        sm_sum = 0; ln_sum = 0;
        max_in_col = 0; max_sm_col = 0;
        max_in_v = -32'sd2147483648; max_sm_v = -32'sd2147483648;

        for (c = 0; c < 16; c = c + 1) begin
            exp_v = golden_gemm(0, 0, c);
            if ($signed(u_dut.u_dmem_b0.mem[c]) !== exp_v) begin
                $display("FAIL T1 col %0d: exp=%0d got=%0d", c, exp_v, $signed(u_dut.u_dmem_b0.mem[c])); err_cnt++;
            end
            if ($signed(u_dut.u_dmem_b0.mem[16 + c]) !== exp_v) begin
                $display("FAIL T2 col %0d: exp=%0d got=%0d", c, exp_v, $signed(u_dut.u_dmem_b0.mem[16 + c])); err_cnt++;
            end
            if ($signed(u_dut.u_dmem_b0.mem[32 + c]) !== exp_v) begin
                $display("FAIL T3a col %0d: exp=%0d got=%0d", c, exp_v, $signed(u_dut.u_dmem_b0.mem[32 + c])); err_cnt++;
            end
            if ($signed(u_dut.u_dmem_b0.mem[100 + c]) !== exp_v) begin
                $display("FAIL T5a col %0d: exp=%0d got=%0d", c, exp_v, $signed(u_dut.u_dmem_b0.mem[100 + c])); err_cnt++;
            end

            // T3b MAC used old W2*X0 before W2_NEW overwrote Bank 2
            got_v = $signed(u_dut.u_dmem_b0.mem[144 + c]);
            exp_v = golden_gemm(2, 0, c);
            if (got_v !== exp_v) begin
                $display("FAIL T3b Bank-2 pre-overwrite MAC col %0d: exp=%0d got=%0d", c, exp_v, got_v); err_cnt++;
            end

            got_v = $signed(u_dut.u_dmem_b0.mem[48 + c]);
            exp_v = golden_gemm(1, 1, c);
            if (got_v !== exp_v) begin
                $display("FAIL T4a INT4xINT4 col %0d: exp=%0d got=%0d", c, exp_v, got_v); err_cnt++;
            end
            got_v = $signed(u_dut.u_dmem_b0.mem[160 + c]);
            if (got_v !== exp_v) begin
                $display("FAIL T5b 2cyc-quiet INT4xINT4 col %0d: exp=%0d got=%0d", c, exp_v, got_v); err_cnt++;
            end
            got_v = $signed(u_dut.u_dmem_b0.mem[64 + c]);
            exp_v = golden_gemm(3, 1, c); // W2_NEW * X1_i4!
            if (got_v !== exp_v) begin
                $display("FAIL T4b INT4xINT8 col %0d: exp=%0d got=%0d", c, exp_v, got_v); err_cnt++;
            end
            got_v = $signed(u_dut.u_dmem_b0.mem[80 + c]);
            exp_v = golden_gemm(1, 0, c);
            if (got_v !== exp_v) begin
                $display("FAIL T4c INT8xINT4 col %0d: exp=%0d got=%0d", c, exp_v, got_v); err_cnt++;
            end

            // T6 SFU checks
            exp_v    = golden_gemm(0, 0, c);
            exp_q8   = exp_v >>> 5;
            exp_gelu = ($signed(exp_q8) * sig_q8(exp_q8 + (exp_q8 >>> 1) + (exp_q8 >>> 3))) >>> 8;
            exp_silu = ($signed(exp_q8) * sig_q8(exp_q8)) >>> 8;
            exp_res  = exp_gelu + ((c * 13) - 64);
            exp_rq   = exp_q8 - 1;
            if (exp_rq > 127) exp_rq = 127;
            else if (exp_rq < -128) exp_rq = -128;

            if ($signed(u_dut.u_spad1.mem[c])      !== exp_gelu) begin $display("FAIL T6 GELU[%0d]", c); err_cnt++; end
            if ($signed(u_dut.u_spad1.mem[16 + c]) !== exp_silu) begin $display("FAIL T6 SiLU[%0d]", c); err_cnt++; end
            if ($signed(u_dut.u_spad1.mem[32 + c]) !== exp_res)  begin $display("FAIL T6 RES[%0d]", c); err_cnt++; end
            if ($signed(u_dut.u_spad1.mem[48 + c]) !== exp_rq)   begin $display("FAIL T6 REQUANT[%0d]", c); err_cnt++; end

            sm_val = $signed(u_dut.u_spad1.mem[64 + c]);
            sm_sum = sm_sum + sm_val;
            if (exp_q8 > max_in_v) begin max_in_v = exp_q8; max_in_col = c; end
            if (sm_val > max_sm_v) begin max_sm_v = sm_val; max_sm_col = c; end
            ln_val = $signed(u_dut.u_spad1.mem[80 + c]) - ((c * 13) - 64);
            ln_sum = ln_sum + ln_val;
        end
        if ((sm_sum < 32500) || (sm_sum > 32900) || (max_sm_col !== max_in_col)) begin
            $display("FAIL T6 SOFTMAX: sum=%0d argmax=%0d exp=%0d", sm_sum, max_sm_col, max_in_col); err_cnt++;
        end
        if ((ln_sum < -32) || (ln_sum > 32)) begin
            $display("FAIL T6 LAYERNORM: sum=%0d", ln_sum); err_cnt++;
        end

        // =====================================================================
        // T7: Mid-Cycle Async rst_n Assertion & Post-Reset Recovery
        // =====================================================================
        @(posedge clk); #7;
        rst_n = 1'b0; #1;
        if ((u_dut.rst_sync_n !== 1'b0) || (u_dut.rst_sync_meta !== 1'b0) || (halted !== 1'b0)) begin
            $display("FAIL T7: async rst_n did not clear rst_sync_n / halted mid-cycle");
            err_cnt = err_cnt + 1;
        end
        // Program small post-reset verification kernel into IMEM (uses garbage [7:4] X1_i4!)
        for (i = 0; i < 512; i = i + 1) u_dut.u_imem_b0.mem[i] = 32'h00000013;
        pc_w = 0;
        emit_li(5'd8,  32'h4000_0000);
        emit_li(5'd10, 32'h4000_0200);
        emit_li(5'd6,  32'h0000_3009);
        emit(enc_s(12'h000, 5'd6, 5'd10, 3'b010, OP_STORE));
        emit_dma(32'h1000_0300, 32'h3000_1000, 1, 4, 16, 16); // X1_i4
        emit(enc_i(12'h200, 5'd0, 3'b000, 5'd0, OP_CIM));     // INT4xINT4
        emit(enc_i(12'd2,   5'd0, 3'b011, 5'd0, OP_CIM));     // Bank 1 (already holding W1_i4)
        emit(enc_i(12'd0,   5'd0, 3'b110, 5'd0, OP_CIM));
        emit_rd_cols(128);                                    // DMEM[128..143]
        emit_li(5'd6, 32'hCAFE_BEEF);
        emit(enc_s(12'd120*4, 5'd6, 5'd0, 3'b010, OP_STORE));
        emit(enc_i(12'd0, 5'd0, 3'b000, 5'd0, OP_SYS));

        @(negedge clk); #3;
        rst_n = 1'b1; #1;
        if (u_dut.rst_sync_n !== 1'b0) begin
            $display("FAIL T7: rst_sync_n released asynchronously"); err_cnt++;
        end
        @(posedge clk); #1;
        if (u_dut.rst_sync_n !== 1'b0) begin
            $display("FAIL T7: rst_sync_n released in 1 cycle"); err_cnt++;
        end
        @(posedge clk); #1;
        if (u_dut.rst_sync_n !== 1'b1) begin
            $display("FAIL T7: rst_sync_n failed to release after 2 cycles"); err_cnt++;
        end
        for (i = 0; !halted && i < 4000; i = i + 1) @(posedge clk);
        repeat (2) @(posedge clk);
        if (!halted || (u_dut.u_dmem_b0.mem[120] !== 32'hCAFE_BEEF)) begin
            $display("FAIL T7 RECOVERY: halted=%0b sig=0x%08x", halted, u_dut.u_dmem_b0.mem[120]);
            err_cnt = err_cnt + 1;
        end
        for (c = 0; c < 16; c = c + 1) begin
            exp_v = golden_gemm(1, 1, c);
            if ($signed(u_dut.u_dmem_b0.mem[128 + c]) !== exp_v) begin
                $display("FAIL T7 MAC col %0d: exp=%0d got=%0d", c, exp_v, $signed(u_dut.u_dmem_b0.mem[128 + c]));
                err_cnt = err_cnt + 1;
            end
        end

        if (err_cnt == 0) begin
            $display("=====================================================================");
            $display("CIM_V2_FEATURES PASSED! errors=0");
            $display("  MAC Cycles: 2cyc_i8=%0d, bit13_i8=%0d, conc_b1=%0d, stall_b2=%0d, i4x4=%0d, i4x8=%0d, i8x4=%0d, q1_i8=%0d, q2_i4=%0d",
                     mac_cycles_log[0], mac_cycles_log[1], mac_cycles_log[2], mac_cycles_log[3],
                     mac_cycles_log[4], mac_cycles_log[5], mac_cycles_log[6], mac_cycles_log[7], mac_cycles_log[8]);
            $display("  Bank-1 DMA writes during a MAC: T3a=%0d/32, quiet T5a=%0d/64 (illegal=%0d) | Bank-2 active stalls=%0d, post-MAC writes=%0d (W2_NEW exact)",
                     conc_bank1_writes[2], conc_bank1_writes[7], illegal_active_bank_dma_wr, dma_active_bank2_stalls, dma_bank2_post_mac_writes);
            $display("  Quiet-Eval blocked edges: pre_fall=%0d (dig_edges=%0d), mid_2cyc=%0d (dig_edges=%0d), dma_edges=%0d | Post-reset MAC=16/16",
                     pre_fall_eval_cnt, dig_clk_at_pre_fall, mid_eval_2cyc_cnt, dig_clk_at_mid_eval, dma_wr_during_quiet_edge);
            $display("=====================================================================");
        end else begin
            $display("CIM_V2_FEATURES FAILED with %0d errors!", err_cnt);
            $fatal(1);
        end
        $finish;
    end

endmodule : tb_cim_v2_features

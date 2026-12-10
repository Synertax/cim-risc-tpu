`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_arb_collision
// Description: Directed arbitration collision test verifying that same-cycle
//              write collisions between:
//                1. CPU vs DMA on shared DMEM (CPU > DMA; DMA stalls, 0 drops)
//                2. CPU vs SFU on shared SPAD0 (CPU > SFU; SFU stalls, 0 drops)
//                3. DMA vs SFU on shared SPAD1 (DMA > SFU; SFU stalls, 0 drops)
//                4. CPU vs DMA on CIM command port (CPU > DMA; DMA stalls, 0 drops)
//              never silently drop any write.
// =============================================================================
module tb_arb_collision;
    import cim_isa_pkg::*;

    logic clk;
    logic rst_n;
    logic halted;
    logic cim_busy;
    logic cim_done;
    logic dma_busy;
    logic sfu_busy;
    logic active_bank;

    cim_soc_top u_dut (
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
    always #14 clk = ~clk; // 28 ns SoC clock

    // Assembly helper encoders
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

    // Collision & Tier-1 CIM feature counters
    integer cpu_dma_dmem_stalls;
    integer cpu_sfu_sp0_stalls;
    integer dma_sfu_sp1_stalls;
    integer cpu_dma_cim_stalls;
    integer three_way_ext_stalls;
    integer sfu_1rw1r_rd_stalls;
    integer case6_same_addr_stalls;
    integer sp0_p0_p1_hazards;
    integer sfu_partial_rd_stalls;
    integer wfs_sar_starts;
    integer wfs_bl_violations;
    integer cur_mac_cycles;
    integer prev2_mac_cycles;
    integer prev_mac_cycles;
    integer last_mac_cycles;
    integer total_cycles;
    integer c_mon;
    logic signed [31:0] bl_mon;

    always @(posedge clk) begin
        if (!rst_n) begin
            cpu_dma_dmem_stalls    <= 0;
            cpu_sfu_sp0_stalls     <= 0;
            dma_sfu_sp1_stalls     <= 0;
            cpu_dma_cim_stalls     <= 0;
            three_way_ext_stalls   <= 0;
            sfu_1rw1r_rd_stalls    <= 0;
            case6_same_addr_stalls <= 0;
            sp0_p0_p1_hazards      <= 0;
            sfu_partial_rd_stalls  <= 0;
            wfs_sar_starts         <= 0;
            wfs_bl_violations      <= 0;
            cur_mac_cycles         <= 0;
            prev2_mac_cycles       <= 0;
            prev_mac_cycles        <= 0;
            last_mac_cycles        <= 0;
            total_cycles           <= 0;
        end else if (!halted) begin
            total_cycles <= total_cycles + 1;
            if (u_dut.dma_wr_dmem && !u_dut.dma_wr_gnt) cpu_dma_dmem_stalls <= cpu_dma_dmem_stalls + 1;
            if (u_dut.dma_wr_dmem && !u_dut.dma_wr_gnt &&
                (u_dut.dma_wr_addr[11:2] == 10'd96) && (u_dut.cpu_addr[11:2] == 10'd96))
                case6_same_addr_stalls <= case6_same_addr_stalls + 1;
            if (u_dut.sfu_wr_sp0  && !u_dut.sfu_wr_gnt) cpu_sfu_sp0_stalls  <= cpu_sfu_sp0_stalls + 1;
            if (u_dut.sfu_wr_sp1  && !u_dut.sfu_wr_gnt) dma_sfu_sp1_stalls  <= dma_sfu_sp1_stalls + 1;
            if (u_dut.cim_dma_valid && !u_dut.cim_dma_gnt) cpu_dma_cim_stalls <= cpu_dma_cim_stalls + 1;
            if (u_dut.cpu_wr_ext && u_dut.dma_wr_ext && u_dut.sfu_wr_ext) three_way_ext_stalls <= three_way_ext_stalls + 1;
            if (u_dut.sfu_rd_a_re && u_dut.sfu_rd_b_re && !u_dut.sfu_rd_gnt) sfu_1rw1r_rd_stalls <= sfu_1rw1r_rd_stalls + 1;
            if (u_dut.u_arb_spad0.p0_p1_hazard) sp0_p0_p1_hazards <= sp0_p0_p1_hazards + 1;
            if (u_dut.sfu_rd_a_re && u_dut.sfu_rd_b_re &&
                (u_dut.sp0_sfua_rg ^ u_dut.sp1_sfub_rg))
                sfu_partial_rd_stalls <= sfu_partial_rd_stalls + 1;
            // Monitor WFS half-rail bitline bound: bl_charge MUST be in [0..8] (<= VDD/2)
            if (u_dut.sar_start && u_dut.sar_wfs_enable) begin
                wfs_sar_starts <= wfs_sar_starts + 1;
                for (c_mon = 0; c_mon < 16; c_mon = c_mon + 1) begin
                    bl_mon = $signed(u_dut.bl_charge_flat[c_mon*32 +: 32]);
                    if ((bl_mon < 0) || (bl_mon > 8)) begin
                        wfs_bl_violations <= wfs_bl_violations + 1;
                    end
                end
            end
            // Track consecutive CIM.MAC durations for bit-plane zero-skip speedup check
            if (cim_busy) begin
                cur_mac_cycles <= cur_mac_cycles + 1;
            end
            if (cim_done) begin
                prev2_mac_cycles <= prev_mac_cycles;
                prev_mac_cycles  <= last_mac_cycles;
                last_mac_cycles  <= cur_mac_cycles + 1;
                cur_mac_cycles   <= 0;
            end
        end
    end

    integer pc_w;
    task automatic emit(input logic [31:0] ins);
        begin
            if (pc_w < 512) u_dut.u_imem_b0.mem[pc_w]       = ins;
            else            u_dut.u_imem_b1.mem[pc_w - 512] = ins;
            pc_w = pc_w + 1;
        end
    endtask

    integer i, err_cnt, loop_pc;
    logic [31:0] got_v, exp_v;

    initial begin
        rst_n = 1'b0;
        #1;

        // Preload source data in EXT_MEM:
        //   EXT_MEM[0..15]  (0x1000_0000): 0xAAAA_0000 + i  (DMA -> DMEM[0..15])
        //   EXT_MEM[16..31] (0x1000_0040): 100 + i          (SFU SRC_A)
        //   EXT_MEM[32..47] (0x1000_0080): 200 + i          (SFU SRC_B)
        //   EXT_MEM[48..63] (0x1000_00C0): 0xBBBB_0000 + i  (DMA -> SPAD1[64..79])
        //   EXT_MEM[64..79] (0x1000_0100): 4x packed bytes for CIM weight rows 0..3
        for (i = 0; i < 16; i = i + 1) begin
            u_dut.ext_mem[i]      = 32'hAAAA_0000 + i;
            u_dut.ext_mem[16 + i] = 32'd100 + i;
            u_dut.ext_mem[32 + i] = 32'd200 + i;
            u_dut.ext_mem[48 + i] = 32'hBBBB_0000 + i;
            u_dut.ext_mem[64 + i] = {8'd40 + i[7:0], 8'd30 + i[7:0], 8'd20 + i[7:0], 8'd10 + i[7:0]};
            // Case 10a: Bank 3 weights (rows 0..3 = +2 in all 16 columns) at EXT[336..351] (byte 0x540)
            u_dut.ext_mem[336 + i] = 32'h0202_0202;
        end
        // Case 10b: Bank 4 dense weights (12 rows of -1 = 0xFF, 4 rows of 0) at EXT[352..415] (byte 0x580)
        // Forces w_ones=12 > 8 -> WFS flips every column so physical bl_charge <= 4 <= 8 (<= VDD/2)!
        for (i = 0; i < 64; i = i + 1) begin
            u_dut.ext_mem[352 + i] = (i < 48) ? 32'hFFFF_FFFF : 32'h0000_0000;
        end
        // Case 9a: Preload SPAD0[176..183] (LayerNorm x = [-16,-16,-16,-16,+16,+16,+16,+16])
        //          and SPAD0[184..191] (beta = [1..8])
        for (i = 0; i < 8; i = i + 1) begin
            u_dut.u_spad0.mem[176 + i] = (i < 4) ? 32'hFFFF_FFF0 : 32'd16;
            u_dut.u_spad0.mem[184 + i] = 32'd1 + i;
        end

        // Build small program in IMEM exercising all 4 collision scenarios!
        // Regs: x1 = DMA base (0x40000000), x2 = SFU base (0x40000100),
        //       x3 = EXT base (0x10000000), x4 = SPAD0 (0x20000000), x5 = SPAD1 (0x20001000)
        pc_w = 0;
        emit(enc_u(32'h4000_0000, 5'd1, OP_LUI));                  // x1 = 0x40000000 (DMA)
        emit(enc_i(12'h100, 5'd1, 3'b000, 5'd2, OP_ALUI));         // x2 = 0x40000100 (SFU)
        emit(enc_u(32'h1000_0000, 5'd3, OP_LUI));                  // x3 = 0x10000000 (EXT)
        emit(enc_u(32'h2000_0000, 5'd4, OP_LUI));                  // x4 = 0x20000000 (SPAD0)
        emit(enc_u(32'h2000_1000, 5'd5, OP_LUI));                  // x5 = 0x20001000 (SPAD1)

        // ---------------------------------------------------------------------
        // CASE 1: CPU vs DMA same-cycle write collision on DMEM
        // DMA writes EXT[0..15] -> DMEM[0..15] while CPU blasts writes to DMEM[64..79]
        // ---------------------------------------------------------------------
        emit(enc_s(12'h000, 5'd3, 5'd1, 3'b010, OP_STORE));        // DMA_SRC = 0x10000000
        emit(enc_s(12'h004, 5'd0, 5'd1, 3'b010, OP_STORE));        // DMA_DST = 0x00000000 (DMEM)
        emit(enc_u(32'h0001_0000, 5'd6, OP_LUI));
        emit(enc_i(12'h010, 5'd6, 3'b000, 5'd6, OP_ALUI));         // x6 = {rows=1, words=16}
        emit(enc_s(12'h008, 5'd6, 5'd1, 3'b010, OP_STORE));        // DMA_DIM
        emit(enc_i(12'h001, 5'd0, 3'b000, 5'd7, OP_ALUI));         // x7 = 1
        emit(enc_s(12'h014, 5'd7, 5'd1, 3'b010, OP_STORE));        // START DMA -> DMEM!
        // Immediately blast 16 consecutive CPU stores to DMEM[64..79] (byte 256..316)
        emit(enc_u(32'hCCCC_0000, 5'd8, OP_LUI));
        for (i = 0; i < 16; i = i + 1) begin
            emit(enc_i(i[11:0], 5'd8, 3'b000, 5'd9, OP_ALUI));     // x9 = 0xCCCC_0000 + i
            emit(enc_s(12'd256 + (i * 4), 5'd9, 5'd0, 3'b010, OP_STORE));
        end
        // Wait for DMA done
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));        // lw x10, 20(x1)
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));       // andi x10, x10, 1
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));     // bne x10, x0, loop

        // ---------------------------------------------------------------------
        // CASE 2: CPU vs SFU same-cycle write collision on SPAD0
        // SFU RES_ADD EXT[16..31] + EXT[32..47] -> SPAD0[0..15] while CPU writes SPAD0[64..79]
        // ---------------------------------------------------------------------
        emit(enc_i(12'h040, 5'd3, 3'b000, 5'd11, OP_ALUI));        // x11 = 0x10000040
        emit(enc_i(12'h080, 5'd3, 3'b000, 5'd12, OP_ALUI));        // x12 = 0x10000080
        emit(enc_s(12'h000, 5'd11, 5'd2, 3'b010, OP_STORE));       // SFU_SRC_A
        emit(enc_s(12'h004, 5'd12, 5'd2, 3'b010, OP_STORE));       // SFU_SRC_B
        emit(enc_s(12'h008, 5'd4,  5'd2, 3'b010, OP_STORE));       // SFU_DST = SPAD0[0]
        emit(enc_i(12'h010, 5'd0,  3'b000, 5'd13, OP_ALUI));       // len = 16
        emit(enc_s(12'h00C, 5'd13, 5'd2, 3'b010, OP_STORE));       // SFU_LEN
        emit(enc_i(12'h005, 5'd0,  3'b000, 5'd14, OP_ALUI));       // op=RES_ADD(2)<<1 | start=1 = 5
        emit(enc_s(12'h014, 5'd14, 5'd2, 3'b010, OP_STORE));       // START SFU -> SPAD0!
        // Blast 32 back-to-back CPU stores to SPAD0[64..79] (two passes to guarantee collisions)
        emit(enc_u(32'hDDDD_0000, 5'd8, OP_LUI));
        for (i = 0; i < 16; i = i + 1) begin
            emit(enc_i(i[11:0], 5'd8, 3'b000, 5'd9, OP_ALUI));
            emit(enc_s(12'd256 + (i * 4), 5'd9, 5'd4, 3'b010, OP_STORE));
            emit(enc_s(12'd256 + (i * 4), 5'd9, 5'd4, 3'b010, OP_STORE));
        end
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd2, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 3: DMA vs SFU same-cycle write collision on SPAD1
        // SFU RES_ADD -> SPAD1[0..15] concurrently with DMA EXT[48..63] -> SPAD1[64..79]
        // ---------------------------------------------------------------------
        emit(enc_s(12'h008, 5'd5,  5'd2, 3'b010, OP_STORE));       // SFU_DST = SPAD1[0]
        emit(enc_i(12'h0C0, 5'd3,  3'b000, 5'd15, OP_ALUI));       // x15 = 0x100000C0
        emit(enc_i(12'h100, 5'd5,  3'b000, 5'd16, OP_ALUI));       // x16 = SPAD1 + 256 (word 64)
        emit(enc_s(12'h000, 5'd15, 5'd1, 3'b010, OP_STORE));       // DMA_SRC
        emit(enc_s(12'h004, 5'd16, 5'd1, 3'b010, OP_STORE));       // DMA_DST = SPAD1[64]
        emit(enc_s(12'h008, 5'd6,  5'd1, 3'b010, OP_STORE));       // DMA_DIM = 1x16
        emit(enc_s(12'h014, 5'd14, 5'd2, 3'b010, OP_STORE));       // START SFU -> SPAD1!
        emit(enc_s(12'h014, 5'd7,  5'd1, 3'b010, OP_STORE));       // START DMA -> SPAD1!
        // Wait for both DMA and SFU
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd2, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 4: CPU vs DMA same-cycle collision on CIM command port
        // DMA streams EXT[64..79] -> CIM weights rows 0..3 (0x3000_0000, 4x4 words)
        // while CPU blasts CIM.LDW to rows 8..11!
        // ---------------------------------------------------------------------
        emit(enc_i(12'h100, 5'd3, 3'b000, 5'd17, OP_ALUI));        // x17 = 0x10000100
        emit(enc_u(32'h3000_0000, 5'd18, OP_LUI));                 // x18 = 0x30000000 (CIM WGT)
        emit(enc_u(32'h0004_0000, 5'd19, OP_LUI));
        emit(enc_i(12'h004, 5'd19, 3'b000, 5'd19, OP_ALUI));       // rows=4, words=4
        emit(enc_i(12'h010, 5'd0,  3'b000, 5'd20, OP_ALUI));       // stride = 16
        emit(enc_s(12'h000, 5'd17, 5'd1, 3'b010, OP_STORE));       // DMA_SRC
        emit(enc_s(12'h004, 5'd18, 5'd1, 3'b010, OP_STORE));       // DMA_DST = CIM WGT
        emit(enc_s(12'h008, 5'd19, 5'd1, 3'b010, OP_STORE));       // DMA_DIM = 4x4
        emit(enc_s(12'h00C, 5'd20, 5'd1, 3'b010, OP_STORE));       // src_stride = 16
        emit(enc_s(12'h010, 5'd20, 5'd1, 3'b010, OP_STORE));       // dst_stride = 16
        emit(enc_u(32'h1122_3344, 5'd21, OP_LUI));
        emit(enc_i(12'h344, 5'd21, 3'b000, 5'd21, OP_ALUI));       // x21 = 0x11223344
        emit(enc_i(12'h008, 5'd0,  3'b000, 5'd22, OP_ALUI));       // x22 = row 8
        emit(enc_s(12'h014, 5'd7,  5'd1, 3'b010, OP_STORE));       // START DMA -> CIM WGT!
        // Immediately execute 16 back-to-back CPU CIM.LDW instructions to rows 8..11
        for (i = 0; i < 4; i = i + 1) begin
            emit(enc_i(12'd8 + i[11:0], 5'd0, 3'b000, 5'd22, OP_ALUI));
            emit(enc_s(12'd0, 5'd21, 5'd22, CIM_LDW, OP_CIM));
            emit(enc_s(12'd1, 5'd21, 5'd22, CIM_LDW, OP_CIM));
            emit(enc_s(12'd2, 5'd21, 5'd22, CIM_LDW, OP_CIM));
            emit(enc_s(12'd3, 5'd21, 5'd22, CIM_LDW, OP_CIM));
        end
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 5: 3-way simultaneous contention on EXT_MEM + SFU ST_MUL_WB (GELU)
        //   SFU GELU: SPAD0[0..7] -> EXT_MEM[128..135] (byte 0x200)
        //   DMA:      EXT[0..15]  -> EXT_MEM[192..207] (byte 0x300)
        //   CPU:      blasts writes to EXT_MEM[256..271] (byte 0x400)
        // ---------------------------------------------------------------------
        emit(enc_i(12'h200, 5'd3,  3'b000, 5'd23, OP_ALUI));       // x23 = EXT + 0x200 (word 128)
        emit(enc_i(12'h300, 5'd3,  3'b000, 5'd24, OP_ALUI));       // x24 = EXT + 0x300 (word 192)
        emit(enc_i(12'h400, 5'd3,  3'b000, 5'd25, OP_ALUI));       // x25 = EXT + 0x400 (word 256)
        emit(enc_s(12'h000, 5'd4,  5'd2,   3'b010, OP_STORE));     // SFU_SRC_A = SPAD0[0] (vals 300+2*i)
        emit(enc_s(12'h008, 5'd23, 5'd2,   3'b010, OP_STORE));     // SFU_DST = EXT[128]
        emit(enc_i(12'h008, 5'd0,  3'b000, 5'd13, OP_ALUI));       // len = 8
        emit(enc_s(12'h00C, 5'd13, 5'd2,   3'b010, OP_STORE));     // SFU_LEN = 8
        emit(enc_s(12'h000, 5'd3,  5'd1,   3'b010, OP_STORE));     // DMA_SRC = EXT[0]
        emit(enc_s(12'h004, 5'd24, 5'd1,   3'b010, OP_STORE));     // DMA_DST = EXT[192]
        emit(enc_s(12'h008, 5'd6,  5'd1,   3'b010, OP_STORE));     // DMA_DIM = 1x16
        // Start SFU GELU (op=0<<1 | start=1 = 1), wait 6 cycles so first ST_MUL_WB aligns with DMA+CPU!
        emit(enc_s(12'h014, 5'd7,  5'd2,   3'b010, OP_STORE));     // START SFU GELU -> EXT[128]!
        emit(enc_u(32'hEEEE_0000, 5'd8, OP_LUI));
        emit(enc_i(12'h000, 5'd0,  3'b000, 5'd0, OP_ALUI));        // NOP
        emit(enc_i(12'h000, 5'd0,  3'b000, 5'd0, OP_ALUI));        // NOP
        emit(enc_s(12'h014, 5'd7,  5'd1,   3'b010, OP_STORE));     // START DMA -> EXT[192]!
        for (i = 0; i < 16; i = i + 1) begin
            emit(enc_i(i[11:0], 5'd8, 3'b000, 5'd9, OP_ALUI));
            emit(enc_s(i * 4, 5'd9, 5'd25, 3'b010, OP_STORE));     // CPU -> EXT[256 + i]
        end
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd2, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 6: Same-address CPU vs DMA collision on DMEM[96] (byte 0x180)
        //   DMA writes EXT[0] (0xAAAA0000) -> DMEM[96] while CPU writes 0x55550000 -> DMEM[96]
        //   With 3-state sync DMA (RD_REQ -> RD_CAP -> WR), 2 NOPs align CPU SW to DMA ST_WR!
        //   CPU wins cycle T, DMA stalls and retries cycle T+1 -> final value is DMA's 0xAAAA0000
        // ---------------------------------------------------------------------
        emit(enc_i(12'h180, 5'd0,  3'b000, 5'd26, OP_ALUI));       // x26 = DMEM byte 0x180 (word 96)
        emit(enc_u(32'h0001_0000, 5'd27, OP_LUI));
        emit(enc_i(12'h001, 5'd27, 3'b000, 5'd27, OP_ALUI));       // 1x1 transfer
        emit(enc_s(12'h000, 5'd3,  5'd1,   3'b010, OP_STORE));     // DMA_SRC = EXT[0]
        emit(enc_s(12'h004, 5'd26, 5'd1,   3'b010, OP_STORE));     // DMA_DST = DMEM[96]
        emit(enc_s(12'h008, 5'd27, 5'd1,   3'b010, OP_STORE));     // DMA_DIM = 1x1
        emit(enc_u(32'h5555_0000, 5'd28, OP_LUI));
        emit(enc_s(12'h014, 5'd7,  5'd1,   3'b010, OP_STORE));     // START DMA -> DMEM[96]
        emit(enc_i(12'h000, 5'd0,  3'b000, 5'd0,   OP_ALUI));      // NOP (DMA ST_RD_REQ)
        emit(enc_i(12'h000, 5'd0,  3'b000, 5'd0,   OP_ALUI));      // NOP (DMA ST_RD_CAP)
        emit(enc_s(12'h000, 5'd28, 5'd26,  3'b010, OP_STORE));     // Same-cycle CPU store -> DMEM[96]!
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 7: Same-bank 1RW1R 3-access/cycle contention in SFU RES_ADD!
        //   SRC_A = SPAD0[0..15]  (vals 300+2*i from Case 2)
        //   SRC_B = SPAD0[64..79] (vals 0xDDDD0000+i from Case 2)
        //   DST   = SPAD0[128..143] (byte 0x200)
        //   All 3 pointers hit the single 1RW1R OpenRAM macro u_spad0!
        // ---------------------------------------------------------------------
        emit(enc_i(12'h100, 5'd4,  3'b000, 5'd29, OP_ALUI));       // x29 = SPAD0 + 0x100 (word 64)
        emit(enc_i(12'h200, 5'd4,  3'b000, 5'd30, OP_ALUI));       // x30 = SPAD0 + 0x200 (word 128)
        emit(enc_s(12'h000, 5'd4,  5'd2,   3'b010, OP_STORE));     // SFU_SRC_A = SPAD0[0]
        emit(enc_s(12'h004, 5'd29, 5'd2,   3'b010, OP_STORE));     // SFU_SRC_B = SPAD0[64]
        emit(enc_s(12'h008, 5'd30, 5'd2,   3'b010, OP_STORE));     // SFU_DST   = SPAD0[128]
        emit(enc_i(12'h010, 5'd0,  3'b000, 5'd13, OP_ALUI));       // len = 16
        emit(enc_s(12'h00C, 5'd13, 5'd2,   3'b010, OP_STORE));     // SFU_LEN = 16
        emit(enc_s(12'h014, 5'd14, 5'd2,   3'b010, OP_STORE));     // START SFU RES_ADD (all in SPAD0!)
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd2, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 8: Same-cycle p0_p1_hazard write-first bypass on OpenRAM SPAD0[160]
        //   Start 1x1 DMA reading SPAD0[160] (0x2000_0280) -> EXT[320] (0x1000_0500).
        //   Immediately on the next instruction (DMA ST_RD_REQ cycle!), CPU stores
        //   0x7777_1234 to SPAD0[160]. Arbiter triggers p0_p1_hazard=1, suppresses
        //   OpenRAM csb1 (0 RW-collision warnings!), and forwards 0x7777_1234!
        // ---------------------------------------------------------------------
        emit(enc_i(12'h280, 5'd4,  3'b000, 5'd29, OP_ALUI));       // x29 = SPAD0[160]
        emit(enc_i(12'h500, 5'd3,  3'b000, 5'd30, OP_ALUI));       // x30 = EXT[320]
        emit(enc_s(12'h000, 5'd29, 5'd1,   3'b010, OP_STORE));     // DMA_SRC = SPAD0[160]
        emit(enc_s(12'h004, 5'd30, 5'd1,   3'b010, OP_STORE));     // DMA_DST = EXT[320]
        emit(enc_s(12'h008, 5'd27, 5'd1,   3'b010, OP_STORE));     // DMA_DIM = 1x1
        emit(enc_u(32'h7777_1000, 5'd28, OP_LUI));
        emit(enc_i(12'h234, 5'd28, 3'b000, 5'd28, OP_ALUI));       // x28 = 0x7777_1234
        emit(enc_s(12'h014, 5'd7,  5'd1,   3'b010, OP_STORE));     // START DMA (T: ST_IDLE->ST_RD_REQ)
        emit(enc_s(12'h000, 5'd28, 5'd29,  3'b010, OP_STORE));     // T+1: CPU SW SPAD0[160] == DMA RD!
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 9a: SFU_LAYERNORM Pass 3 same-bank 3-access/cycle on SPAD0
        //   SRC_A = SPAD0[176..183] (0x2C0), SRC_B = SPAD0[184..191] (0x2E0),
        //   DST   = SPAD0[192..199] (0x300), LEN = 8
        // ---------------------------------------------------------------------
        emit(enc_i(12'h2C0, 5'd4,  3'b000, 5'd29, OP_ALUI));
        emit(enc_i(12'h2E0, 5'd4,  3'b000, 5'd30, OP_ALUI));
        emit(enc_i(12'h300, 5'd4,  3'b000, 5'd31, OP_ALUI));
        emit(enc_s(12'h000, 5'd29, 5'd2,   3'b010, OP_STORE));     // SFU_SRC_A
        emit(enc_s(12'h004, 5'd30, 5'd2,   3'b010, OP_STORE));     // SFU_SRC_B
        emit(enc_s(12'h008, 5'd31, 5'd2,   3'b010, OP_STORE));     // SFU_DST
        emit(enc_i(12'h008, 5'd0,  3'b000, 5'd13, OP_ALUI));
        emit(enc_s(12'h00C, 5'd13, 5'd2,   3'b010, OP_STORE));     // SFU_LEN = 8
        emit(enc_i(12'h009, 5'd0,  3'b000, 5'd28, OP_ALUI));       // op=LAYERNORM(4)<<1 | start=1 = 9
        emit(enc_s(12'h014, 5'd28, 5'd2,   3'b010, OP_STORE));     // START SFU LAYERNORM
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd2, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 9b: Cross-bank partial read-grant stall (SRC_A=SPAD0, SRC_B=SPAD1)
        //   SFU RES_ADD SPAD0[0..7] + SPAD1[0..7] -> SPAD0[208..215] (0x340)
        //   concurrently with DMA reading SPAD1[0..15] (Port 1) + CPU writing
        //   SPAD1[200] (Port 0), starving SFU SRC_B on SPAD1 while SPAD0 grants SRC_A!
        // ---------------------------------------------------------------------
        emit(enc_i(12'h340, 5'd4,  3'b000, 5'd31, OP_ALUI));       // SPAD0[208]
        emit(enc_i(12'h700, 5'd3,  3'b000, 5'd29, OP_ALUI));       // EXT[448]
        emit(enc_s(12'h000, 5'd5,  5'd1,   3'b010, OP_STORE));     // DMA_SRC = SPAD1[0]
        emit(enc_s(12'h004, 5'd29, 5'd1,   3'b010, OP_STORE));     // DMA_DST = EXT[448]
        emit(enc_s(12'h008, 5'd6,  5'd1,   3'b010, OP_STORE));     // DMA_DIM = 1x16
        emit(enc_s(12'h000, 5'd4,  5'd2,   3'b010, OP_STORE));     // SFU_SRC_A = SPAD0[0]
        emit(enc_s(12'h004, 5'd5,  5'd2,   3'b010, OP_STORE));     // SFU_SRC_B = SPAD1[0]
        emit(enc_s(12'h008, 5'd31, 5'd2,   3'b010, OP_STORE));     // SFU_DST   = SPAD0[208]
        emit(enc_s(12'h00C, 5'd13, 5'd2,   3'b010, OP_STORE));     // SFU_LEN   = 8
        emit(enc_s(12'h014, 5'd7,  5'd1,   3'b010, OP_STORE));     // START DMA reading SPAD1 (T+1, T+4, ...)
        emit(enc_i(12'h000, 5'd0,  3'b000, 5'd0,   OP_ALUI));      // NOP (align 3-cycle DMA & SFU phase!)
        emit(enc_i(12'h000, 5'd0,  3'b000, 5'd0,   OP_ALUI));      // NOP
        emit(enc_s(12'h014, 5'd14, 5'd2,   3'b010, OP_STORE));     // START SFU RES_ADD (T+4, T+7, ...)
        // CPU blasts stores to SPAD1[200] (Port 0) while DMA reads SPAD1 (Port 1) -> stalls SFU SRC_B!
        for (i = 0; i < 24; i = i + 1) begin
            emit(enc_s(12'h320, 5'd7, 5'd5, 3'b010, OP_STORE));    // sw x7, 0x320(SPAD1)
        end
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd2, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // ---------------------------------------------------------------------
        // CASE 10: Tier-1 CIM Paper Upgrades
        //   10a: 8 Local Weight Sub-Banks (Bank 2 via CPU CIM.LDW, Bank 3 via DMA 0x3000_0300)
        //        1-cycle switch between Bank 2 and Bank 3 with zero reload!
        //   10b: WFS Coding + 5-bit pMOS-only SAR (CTRL = 0x1519) on dense Bank 4 weights:
        //        asserts bl_charge in [0..8] on all 16 cols AND bit-exact GEMV (-60)!
        //   10c: Bit-Plane Zero-Skipping (cim_cfg[8] = 1 -> 0x100) on sparse ReLU activations:
        //        asserts bit-exact GEMV (-60) AND >50% cycle speedup vs dense!
        // ---------------------------------------------------------------------
        // 10a: Stream Bank 3 weights (4x4 words of +2) from EXT[336..351] -> 0x3000_0300
        emit(enc_i(12'h540, 5'd3,  3'b000, 5'd29, OP_ALUI));       // EXT + 0x540
        emit(enc_i(12'h300, 5'd18, 3'b000, 5'd30, OP_ALUI));       // 0x3000_0300 (CIM Bank 3!)
        emit(enc_s(12'h000, 5'd29, 5'd1,   3'b010, OP_STORE));     // DMA_SRC
        emit(enc_s(12'h004, 5'd30, 5'd1,   3'b010, OP_STORE));     // DMA_DST = CIM Bank 3
        emit(enc_s(12'h008, 5'd19, 5'd1,   3'b010, OP_STORE));     // DMA_DIM = 4x4
        emit(enc_s(12'h00C, 5'd20, 5'd1,   3'b010, OP_STORE));     // src_stride = 16
        emit(enc_s(12'h010, 5'd20, 5'd1,   3'b010, OP_STORE));     // dst_stride = 16
        emit(enc_s(12'h014, 5'd7,  5'd1,   3'b010, OP_STORE));     // START DMA -> Bank 3
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // Load Bank 2 row 0 via CPU CIM.LDW (imm = (bank=2 << 2) | grp = 8..11) with +1s
        emit(enc_u(32'h0101_0000, 5'd28, OP_LUI));
        emit(enc_i(12'h101, 5'd28, 3'b000, 5'd28, OP_ALUI));       // x28 = 0x01010101
        emit(enc_s(12'd8,  5'd28, 5'd0, CIM_LDW, OP_CIM));         // Bank 2, row 0, grp 0
        emit(enc_s(12'd9,  5'd28, 5'd0, CIM_LDW, OP_CIM));         // Bank 2, row 0, grp 1
        emit(enc_s(12'd10, 5'd28, 5'd0, CIM_LDW, OP_CIM));         // Bank 2, row 0, grp 2
        emit(enc_s(12'd11, 5'd28, 5'd0, CIM_LDW, OP_CIM));         // Bank 2, row 0, grp 3

        // Load activations: grp 0 = [10,10,10,10], grp 1..3 = 0
        emit(enc_u(32'h0A0A_1000, 5'd28, OP_LUI));
        emit(enc_i(-12'd1526, 5'd28, 3'b000, 5'd28, OP_ALUI));     // 0x0A0A1000 - 0x5F6 = 0x0A0A0A0A
        emit(enc_s(12'd0, 5'd28, 5'd0, CIM_LDA, OP_CIM));          // act[0..3] = 10
        emit(enc_s(12'd1, 5'd0,  5'd0, CIM_LDA, OP_CIM));          // act[4..7] = 0
        emit(enc_s(12'd2, 5'd0,  5'd0, CIM_LDA, OP_CIM));          // act[8..11] = 0
        emit(enc_s(12'd3, 5'd0,  5'd0, CIM_LDA, OP_CIM));          // act[12..15] = 0

        // MAC Bank 2 (imm = (2<<1)|0 = 4) -> expect col 0 = 1*10 = 10
        emit(enc_i(12'd4, 5'd0, CIM_MAC, 5'd0, OP_CIM));
        emit(enc_i(12'd0, 5'd0, CIM_RD,  5'd29, OP_CIM));
        emit(enc_s(12'd480, 5'd29, 5'd0, 3'b010, OP_STORE));       // DMEM[120] = 10
        // Switch to Bank 3 with ZERO weight reload (imm = (3<<1)|0 = 6) -> expect col 0 = 4*2*10 = 80
        emit(enc_i(12'd6, 5'd0, CIM_MAC, 5'd0, OP_CIM));
        emit(enc_i(12'd0, 5'd0, CIM_RD,  5'd30, OP_CIM));
        emit(enc_s(12'd484, 5'd30, 5'd0, 3'b010, OP_STORE));       // DMEM[121] = 80

        // 10b + 10c: Stream Bank 4 dense weights (16x4 words) from EXT[352..415] -> 0x3000_0400
        emit(enc_i(12'h580, 5'd3,  3'b000, 5'd29, OP_ALUI));       // EXT + 0x580
        emit(enc_i(12'h400, 5'd18, 3'b000, 5'd30, OP_ALUI));       // 0x3000_0400 (CIM Bank 4!)
        emit(enc_u(32'h0010_0000, 5'd31, OP_LUI));
        emit(enc_i(12'h004, 5'd31, 3'b000, 5'd31, OP_ALUI));       // rows=16, words=4
        emit(enc_s(12'h000, 5'd29, 5'd1,   3'b010, OP_STORE));     // DMA_SRC
        emit(enc_s(12'h004, 5'd30, 5'd1,   3'b010, OP_STORE));     // DMA_DST = CIM Bank 4
        emit(enc_s(12'h008, 5'd31, 5'd1,   3'b010, OP_STORE));     // DMA_DIM = 16x4
        emit(enc_s(12'h014, 5'd7,  5'd1,   3'b010, OP_STORE));     // START DMA -> Bank 4
        loop_pc = pc_w;
        emit(enc_i(12'h014, 5'd1, 3'b010, 5'd10, OP_LOAD));
        emit(enc_i(12'h001, 5'd10, 3'b111, 5'd10, OP_ALUI));
        emit(enc_b((loop_pc - pc_w) * 4, 5'd0, 5'd10, BR_NE));

        // Load sparse ReLU activations: act[0..15] = 5 (0x05050505 -> only bits 0 & 2 are non-zero!)
        emit(enc_u(32'h0505_0000, 5'd28, OP_LUI));
        emit(enc_i(12'h505, 5'd28, 3'b000, 5'd28, OP_ALUI));       // x28 = 0x05050505
        emit(enc_s(12'd0, 5'd28, 5'd0, CIM_LDA, OP_CIM));
        emit(enc_s(12'd1, 5'd28, 5'd0, CIM_LDA, OP_CIM));
        emit(enc_s(12'd2, 5'd28, 5'd0, CIM_LDA, OP_CIM));
        emit(enc_s(12'd3, 5'd28, 5'd0, CIM_LDA, OP_CIM));

        // Enable WFS 5-bit pMOS-only SAR: SAR CTRL (0x4000_0200) = 0x1519
        //   [12]=wfs_enable=1, [11:8]=5b, [7:4]=clk_div=1, [3]=bitsliced_1b=1, [0]=sar_enable=1
        emit(enc_i(12'h200, 5'd1,  3'b000, 5'd29, OP_ALUI));       // x29 = 0x4000_0200 (SAR MMIO)
        emit(enc_u(32'h0000_1000, 5'd30, OP_LUI));
        emit(enc_i(12'h519, 5'd30, 3'b000, 5'd30, OP_ALUI));       // x30 = 0x1519
        emit(enc_s(12'h000, 5'd30, 5'd29, 3'b010, OP_STORE));      // SAR CTRL = 0x1519

        // 10b: WFS 5b SAR dense MAC on Bank 4 (zero_skip=0, imm=(4<<1)|0 = 8) -> expect -60
        emit(enc_i(12'h000, 5'd0, CIM_CFG, 5'd0, OP_CIM));         // cfg = 0 (zero_skip=0)
        emit(enc_i(12'd8,   5'd0, CIM_MAC, 5'd0, OP_CIM));         // MAC Bank 4 (dense WFS)
        emit(enc_i(12'd0,   5'd0, CIM_RD,  5'd31, OP_CIM));        // col 0
        emit(enc_s(12'd488, 5'd31, 5'd0, 3'b010, OP_STORE));       // DMEM[122] = -60
        emit(enc_i(12'd15,  5'd0, CIM_RD,  5'd31, OP_CIM));        // col 15
        emit(enc_s(12'd492, 5'd31, 5'd0, 3'b010, OP_STORE));       // DMEM[123] = -60

        // 10c: Enable Bit-Plane Zero-Skipping (cim_cfg[8]=1 -> 0x100) + WFS 5b SAR on Bank 4 -> expect -60 & >50% faster!
        //      Also write SAR CTRL=0 mid-MAC (right after CIM.MAC) to verify latched SAR/WFS mode immunity!
        emit(enc_i(12'h100, 5'd0, CIM_CFG, 5'd0, OP_CIM));         // cfg = 0x100 (zero_skip=1)
        emit(enc_i(12'd8,   5'd0, CIM_MAC, 5'd0, OP_CIM));         // MAC Bank 4 (zero-skip WFS)
        emit(enc_i(12'h000, 5'd0, 3'b000,  5'd0, OP_ALUI));        // NOP (ST_PRECHARGE)
        emit(enc_i(12'h000, 5'd0, 3'b000,  5'd0, OP_ALUI));        // NOP (ST_COMPUTE -> sar_start)
        emit(enc_s(12'h000, 5'd0, 5'd29, 3'b010, OP_STORE));       // Mid-conversion SAR CTRL write (ignored + latched!)
        emit(enc_i(12'd0,   5'd0, CIM_RD,  5'd31, OP_CIM));        // col 0
        emit(enc_s(12'd496, 5'd31, 5'd0, 3'b010, OP_STORE));       // DMEM[124] = -60

        // 10d: Weight-plane zero-skip + negative signed activations on Bank 3 (w=+2 -> 7 of 8 weight planes zero!)
        //      act[0..3] = -5 (0xFB = 0xFBFBFBFB), act[4..15] = 0 -> expect 4 rows * 2 * (-5) = -40
        emit(enc_s(12'h000, 5'd30, 5'd29, 3'b010, OP_STORE));      // Re-enable SAR CTRL = 0x1519 (WFS 5b)
        emit(enc_u(32'hFBFC_0000, 5'd28, OP_LUI));
        emit(enc_i(-12'd1029, 5'd28, 3'b000, 5'd28, OP_ALUI));     // 0xFBFC0000 - 0x405 = 0xFBFBFBFB (-5,-5,-5,-5)
        emit(enc_s(12'd0, 5'd28, 5'd0, CIM_LDA, OP_CIM));          // act[0..3] = -5
        emit(enc_s(12'd1, 5'd0,  5'd0, CIM_LDA, OP_CIM));
        emit(enc_s(12'd2, 5'd0,  5'd0, CIM_LDA, OP_CIM));
        emit(enc_s(12'd3, 5'd0,  5'd0, CIM_LDA, OP_CIM));
        emit(enc_i(12'd6, 5'd0, CIM_MAC, 5'd0, OP_CIM));           // MAC Bank 3 (zero_skip=1, WFS 5b, neg act!)
        emit(enc_i(12'd0, 5'd0, CIM_RD,  5'd31, OP_CIM));          // col 0 -> expect -40
        emit(enc_s(12'd500, 5'd31, 5'd0, 3'b010, OP_STORE));       // DMEM[125] = -40
        emit(enc_s(12'h000, 5'd0,  5'd29, 3'b010, OP_STORE));      // Disable SAR CTRL

        // HALT (OP_SYS, funct3=0)
        emit(32'h0000_0073);

        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        while (!halted && (total_cycles < 8000)) @(posedge clk);
        repeat (2) @(posedge clk);

        err_cnt = 0;
        if (halted !== 1'b1) begin
            $display("FAIL: tb_arb_collision timed out after %0d cycles!", total_cycles);
            $fatal(1);
        end

        // Verify collisions & Tier-1 features actually exercised!
        if (cpu_dma_dmem_stalls <= 0) begin
            $display("FAIL: Expected CPU-vs-DMA DMEM stalls > 0, got %0d", cpu_dma_dmem_stalls);
            err_cnt = err_cnt + 1;
        end
        if (cpu_sfu_sp0_stalls <= 0) begin
            $display("FAIL: Expected CPU-vs-SFU SPAD0 stalls > 0, got %0d", cpu_sfu_sp0_stalls);
            err_cnt = err_cnt + 1;
        end
        if (dma_sfu_sp1_stalls <= 0) begin
            $display("FAIL: Expected DMA-vs-SFU SPAD1 stalls > 0, got %0d", dma_sfu_sp1_stalls);
            err_cnt = err_cnt + 1;
        end
        if (cpu_dma_cim_stalls <= 0) begin
            $display("FAIL: Expected CPU-vs-DMA CIM stalls > 0, got %0d", cpu_dma_cim_stalls);
            err_cnt = err_cnt + 1;
        end
        if (sfu_1rw1r_rd_stalls <= 0) begin
            $display("FAIL: Expected SFU same-bank 1RW1R read stalls > 0, got %0d", sfu_1rw1r_rd_stalls);
            err_cnt = err_cnt + 1;
        end
        if (case6_same_addr_stalls <= 0) begin
            $display("FAIL: Expected Case 6 same-address DMEM[96] collision stalls > 0, got %0d", case6_same_addr_stalls);
            err_cnt = err_cnt + 1;
        end
        if (sp0_p0_p1_hazards <= 0) begin
            $display("FAIL: Expected Case 8 p0_p1_hazard bypass triggers > 0, got %0d", sp0_p0_p1_hazards);
            err_cnt = err_cnt + 1;
        end
        if (sfu_partial_rd_stalls <= 0) begin
            $display("FAIL: Expected Case 9b cross-bank partial read stalls > 0, got %0d", sfu_partial_rd_stalls);
            err_cnt = err_cnt + 1;
        end
        if (wfs_sar_starts <= 0) begin
            $display("FAIL: Expected Case 10b WFS SAR starts > 0, got %0d", wfs_sar_starts);
            err_cnt = err_cnt + 1;
        end
        if (wfs_bl_violations != 0) begin
            $display("FAIL: WFS bitline exceeded half-rail bound [0..8] %0d times!", wfs_bl_violations);
            err_cnt = err_cnt + 1;
        end
        if ((prev_mac_cycles <= 0) || (prev_mac_cycles * 2 >= prev2_mac_cycles) ||
            (last_mac_cycles <= 0) || (last_mac_cycles * 2 >= prev2_mac_cycles)) begin
            $display("FAIL: Expected >50%% bit-plane zero-skip speedup! dense=%0d, act_skip=%0d, wgt_skip=%0d",
                     prev2_mac_cycles, prev_mac_cycles, last_mac_cycles);
            err_cnt = err_cnt + 1;
        end

        // Verify Case 1 data (both DMA and CPU writes intact)
        for (i = 0; i < 16; i = i + 1) begin
            if (u_dut.u_dmem_b0.mem[i] !== (32'hAAAA_0000 + i)) begin
                $display("FAIL CASE1 DMA DMEM[%0d]: exp=0x%08x got=0x%08x", i, 32'hAAAA_0000 + i, u_dut.u_dmem_b0.mem[i]);
                err_cnt = err_cnt + 1;
            end
            if (u_dut.u_dmem_b0.mem[64 + i] !== (32'hCCCC_0000 + i)) begin
                $display("FAIL CASE1 CPU DMEM[%0d]: exp=0x%08x got=0x%08x", 64 + i, 32'hCCCC_0000 + i, u_dut.u_dmem_b0.mem[64 + i]);
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 2 data (both SFU and CPU writes intact on SPAD0)
        for (i = 0; i < 16; i = i + 1) begin
            exp_v = (32'd100 + i) + (32'd200 + i);
            if (u_dut.u_spad0.mem[i] !== exp_v) begin
                $display("FAIL CASE2 SFU SPAD0[%0d]: exp=%0d got=%0d", i, exp_v, u_dut.u_spad0.mem[i]);
                err_cnt = err_cnt + 1;
            end
            if (u_dut.u_spad0.mem[64 + i] !== (32'hDDDD_0000 + i)) begin
                $display("FAIL CASE2 CPU SPAD0[%0d]: exp=0x%08x got=0x%08x", 64 + i, 32'hDDDD_0000 + i, u_dut.u_spad0.mem[64 + i]);
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 3 data (both SFU and DMA writes intact on SPAD1)
        for (i = 0; i < 16; i = i + 1) begin
            exp_v = (32'd100 + i) + (32'd200 + i);
            if (u_dut.u_spad1.mem[i] !== exp_v) begin
                $display("FAIL CASE3 SFU SPAD1[%0d]: exp=%0d got=%0d", i, exp_v, u_dut.u_spad1.mem[i]);
                err_cnt = err_cnt + 1;
            end
            if (u_dut.u_spad1.mem[64 + i] !== (32'hBBBB_0000 + i)) begin
                $display("FAIL CASE3 DMA SPAD1[%0d]: exp=0x%08x got=0x%08x", 64 + i, 32'hBBBB_0000 + i, u_dut.u_spad1.mem[64 + i]);
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 4 data (both DMA rows 0..3 and CPU rows 8..11 intact in CIM weight array Bank 0)
        for (i = 0; i < 16; i = i + 1) begin
            int r, g;
            r = i / 4;
            g = i % 4;
            exp_v = u_dut.ext_mem[64 + i];
            got_v = {u_dut.u_cim_array.w_mem[0][r][g*4+3],
                     u_dut.u_cim_array.w_mem[0][r][g*4+2],
                     u_dut.u_cim_array.w_mem[0][r][g*4+1],
                     u_dut.u_cim_array.w_mem[0][r][g*4+0]};
            if (got_v !== exp_v) begin
                $display("FAIL CASE4 DMA CIM w_mem[0][%0d][grp %0d]: exp=0x%08x got=0x%08x", r, g, exp_v, got_v);
                err_cnt = err_cnt + 1;
            end
            got_v = {u_dut.u_cim_array.w_mem[0][8 + r][g*4+3],
                     u_dut.u_cim_array.w_mem[0][8 + r][g*4+2],
                     u_dut.u_cim_array.w_mem[0][8 + r][g*4+1],
                     u_dut.u_cim_array.w_mem[0][8 + r][g*4+0]};
            if (got_v !== 32'h1122_3344) begin
                $display("FAIL CASE4 CPU CIM w_mem[0][%0d][grp %0d]: exp=0x11223344 got=0x%08x", 8 + r, g, got_v);
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 5 data (EXT_MEM 3-way contention: SFU GELU + DMA + CPU all intact)
        for (i = 0; i < 8; i = i + 1) begin
            int a_v, z_v, s_v;
            a_v = 300 + (2 * i);
            z_v = a_v + (a_v >>> 1) + (a_v >>> 3);
            s_v = 128 + (z_v >>> 2);
            if (s_v < 0) s_v = 0;
            else if (s_v > 256) s_v = 256;
            exp_v = (a_v * s_v) >>> 8;
            if (u_dut.ext_mem[128 + i] !== exp_v) begin
                $display("FAIL CASE5 SFU GELU EXT[%0d]: exp=%0d got=%0d", 128 + i, exp_v, u_dut.ext_mem[128 + i]);
                err_cnt = err_cnt + 1;
            end
        end
        for (i = 0; i < 16; i = i + 1) begin
            if (u_dut.ext_mem[192 + i] !== (32'hAAAA_0000 + i)) begin
                $display("FAIL CASE5 DMA EXT[%0d]: exp=0x%08x got=0x%08x", 192 + i, 32'hAAAA_0000 + i, u_dut.ext_mem[192 + i]);
                err_cnt = err_cnt + 1;
            end
            if (u_dut.ext_mem[256 + i] !== (32'hEEEE_0000 + i)) begin
                $display("FAIL CASE5 CPU EXT[%0d]: exp=0x%08x got=0x%08x", 256 + i, 32'hEEEE_0000 + i, u_dut.ext_mem[256 + i]);
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 6 data (same-address CPU vs DMA: stalled DMA retries T+1 -> 0xAAAA0000)
        if (u_dut.u_dmem_b0.mem[96] !== 32'hAAAA_0000) begin
            $display("FAIL CASE6 SAME-ADDR DMEM[96]: exp=0xAAAA0000 got=0x%08x", u_dut.u_dmem_b0.mem[96]);
            err_cnt = err_cnt + 1;
        end

        // Verify Case 7 data (same-bank 1RW1R SFU RES_ADD in u_spad0: 3 accesses/cycle)
        for (i = 0; i < 16; i = i + 1) begin
            exp_v = (32'd300 + (2 * i)) + (32'hDDDD_0000 + i);
            if (u_dut.u_spad0.mem[128 + i] !== exp_v) begin
                $display("FAIL CASE7 1RW1R SPAD0[%0d]: exp=0x%08x got=0x%08x", 128 + i, exp_v, u_dut.u_spad0.mem[128 + i]);
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 8 data (p0_p1_hazard same-address write-first bypass on SPAD0[160])
        if (u_dut.u_spad0.mem[160] !== 32'h7777_1234 || u_dut.ext_mem[320] !== 32'h7777_1234) begin
            $display("FAIL CASE8 p0_p1_hazard: SPAD0[160]=0x%08x EXT[320]=0x%08x exp=0x77771234",
                     u_dut.u_spad0.mem[160], u_dut.ext_mem[320]);
            err_cnt = err_cnt + 1;
        end

        // Verify Case 9a data (SFU_LAYERNORM Pass 3 same-bank 3-access/cycle on SPAD0)
        if ($signed(u_dut.u_sfu.ln_mean) !== 0 || ($signed(u_dut.u_sfu.ln_inv_std_q8) < 15) || ($signed(u_dut.u_sfu.ln_inv_std_q8) > 16)) begin
            $display("FAIL CASE9a LAYERNORM stats: mean=%0d inv_std=%0d", $signed(u_dut.u_sfu.ln_mean), $signed(u_dut.u_sfu.ln_inv_std_q8));
            err_cnt = err_cnt + 1;
        end
        for (i = 0; i < 8; i = i + 1) begin
            int d_v, ln_exp;
            d_v = (i < 4) ? -16 : 16;
            ln_exp = ((d_v * $signed(u_dut.u_sfu.ln_inv_std_q8)) >>> 8) + (i + 1);
            if ($signed(u_dut.u_spad0.mem[192 + i]) !== ln_exp) begin
                $display("FAIL CASE9a LAYERNORM SPAD0[%0d]: exp=%0d got=%0d", 192 + i, ln_exp, $signed(u_dut.u_spad0.mem[192 + i]));
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 9b data (Cross-bank partial read grant stall: SPAD0 + SPAD1 -> SPAD0[208..215])
        for (i = 0; i < 8; i = i + 1) begin
            exp_v = (32'd300 + (2 * i)) + (32'd300 + (2 * i));
            if (u_dut.u_spad0.mem[208 + i] !== exp_v) begin
                $display("FAIL CASE9b PARTIAL-RD SPAD0[%0d]: exp=%0d got=%0d", 208 + i, exp_v, u_dut.u_spad0.mem[208 + i]);
                err_cnt = err_cnt + 1;
            end
        end

        // Verify Case 10a data (8 Local Weight Sub-Banks: Bank 2=10, Bank 3=80, zero reload)
        if ($signed(u_dut.u_dmem_b0.mem[120]) !== 10 || $signed(u_dut.u_dmem_b0.mem[121]) !== 80) begin
            $display("FAIL CASE10a 8-BANKS: Bank2=%0d (exp 10), Bank3=%0d (exp 80)",
                     $signed(u_dut.u_dmem_b0.mem[120]), $signed(u_dut.u_dmem_b0.mem[121]));
            err_cnt = err_cnt + 1;
        end

        // Verify Case 10b/c/d data (WFS 5b SAR + Bit-Plane Zero-Skip + mid-MAC CTRL immunity + neg act/weight-skip)
        if ($signed(u_dut.u_dmem_b0.mem[122]) !== -60 || $signed(u_dut.u_dmem_b0.mem[123]) !== -60 ||
            $signed(u_dut.u_dmem_b0.mem[124]) !== -60 || $signed(u_dut.u_dmem_b0.mem[125]) !== -40) begin
            $display("FAIL CASE10b/c/d WFS+ZEROSKIP: col0=%0d col15=%0d zskip=%0d neg_wskip=%0d (exp -60/-60/-60/-40)",
                     $signed(u_dut.u_dmem_b0.mem[122]), $signed(u_dut.u_dmem_b0.mem[123]),
                     $signed(u_dut.u_dmem_b0.mem[124]), $signed(u_dut.u_dmem_b0.mem[125]));
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0) begin
            $display("===========================================================================");
            $display("ARB_COLLISION PASSED! Cycles=%0d | Stalls: CPU-DMA=%0d, CPU-SFU=%0d, DMA-SFU=%0d, CIM=%0d, Case6=%0d, P0P1Haz=%0d, PartRd=%0d, SFU1RW1R=%0d",
                     total_cycles, cpu_dma_dmem_stalls, cpu_sfu_sp0_stalls, dma_sfu_sp1_stalls, cpu_dma_cim_stalls,
                     case6_same_addr_stalls, sp0_p0_p1_hazards, sfu_partial_rd_stalls, sfu_1rw1r_rd_stalls);
            $display("TIER1_CIM PASSED! 8-Banks(10/80), WFS-5b-SAR(starts=%0d, bl_vios=%0d, val=-60/-40), ZeroSkip(dense=%0d->act=%0d/wgt=%0d cyc)",
                     wfs_sar_starts, wfs_bl_violations, prev2_mac_cycles, prev_mac_cycles, last_mac_cycles);
            $display("===========================================================================");
        end else begin
            $display("FAIL: tb_arb_collision finished with %0d errors!", err_cnt);
            $fatal(1);
        end
        $finish;
    end
endmodule : tb_arb_collision

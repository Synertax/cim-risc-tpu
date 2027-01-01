`timescale 1ns/1ps
// =============================================================================
// Module: cim_risc_core
// Description: 5-stage (IF -> ID -> EX -> MEM -> WB) pipelined 32-bit RISC core
//              with custom CIM instructions and non-blocking CIM execution.
//              RV32IM, machine mode only. Traps and interrupts are taken in EX,
//              where branches are decided: everything older finishes, the
//              instruction in EX and everything younger is dropped. As long as no
//              trap handler is set (mtvec = 0), a trap halts the CPU instead.
// =============================================================================
module cim_risc_core (
    input  logic        clk,
    input  logic        rst_n,

    // Instruction memory interface (the word two cycles after its address)
    output logic [31:0] imem_addr,
    input  logic [31:0] imem_rdata,

    // Data memory interface (read data two cycles after dmem_re, sync write via dmem_we)
    output logic        dmem_re,
    output logic        dmem_we,
    output logic [31:0] dmem_addr,
    output logic [31:0] dmem_wdata,
    output logic [3:0]  dmem_wmask,
    input  logic [31:0] dmem_rdata,

    // Charge-domain CIM SRAM array interface
    output logic        cim_cmd_valid,
    output logic [2:0]  cim_cmd_op,
    output logic [2:0]  cim_cmd_bank,
    output logic [3:0]  cim_cmd_row,
    output logic [1:0]  cim_cmd_grp,
    output logic [3:0]  cim_cmd_col,
    output logic        cim_cmd_accum,
    output logic        cim_cmd_rd_quant,
    output logic [31:0] cim_cmd_wdata,
    output logic [31:0] cim_cfg_out,
    input  logic        cim_busy,
    input  logic        cim_done,
    input  logic [31:0] cim_rd_data,

    // Interrupt sources: timer (level), DMA and SFU (when they finish). CIM uses cim_done
    input  logic        timer_irq,
    input  logic        dma_busy,
    input  logic        sfu_busy,

    output logic        halted
);
    import cim_isa_pkg::*;

    // =========================================================================
    // Pipeline Control / Hazard Signals
    // =========================================================================
    logic [1:0] fwd_a, fwd_b;
    logic       stall_if, stall_id, stall_ex, stall_mem;
    logic       flush_id, flush_ex, flush_mem, kill_ex_stage;

    // Architectural CSRs
    logic [31:0] csr_cycle;
    logic [31:0] csr_instret;
    logic [31:0] csr_cim_cfg;
    logic        cim_done_sticky;
    logic [31:0] csr_cycleh, csr_instreth;
    logic        mstatus_mie, mstatus_mpie;
    logic [31:2] csr_mtvec, csr_mepc;
    logic [31:0] csr_mscratch;
    logic        mcause_irq;
    logic [4:0]  mcause_code;
    logic [3:0]  mie, mip;              // {SFU, DMA, CIM, timer}
    logic        dma_busy_d1, sfu_busy_d1;

    assign cim_cfg_out = csr_cim_cfg;

    // =========================================================================
    // IF Stage. A word arrives two cycles after its address: the SRAM reads in the
    // next cycle, then its output register holds the word. So two fetches are under
    // way, and the two-word buffer takes them in when ID stalls. Straight code runs
    // at one instruction per cycle.
    // =========================================================================
    logic [31:0] pc;                    // of the next word for ID
    logic [31:0] ex_redirect_pc;
    logic        ex_redirect;
    logic        if_redirect;
    logic [31:0] if_req_pc;             // address the SRAM reads in this cycle
    logic        if_req_valid;          // ... and the word is wanted
    logic        if_out_valid;          // the output register holds a wanted word
    logic [1:0]  if_buf_valid;          // [0] is the older word
    logic [31:0] if_buf0, if_buf1;
    logic        if_full;
    logic        if_fetch_valid;
    logic [31:0] if_fetch_instr;

    assign if_redirect    = ex_redirect && !stall_ex && !kill_ex_stage;
    assign if_fetch_valid = if_buf_valid[0] || if_out_valid;
    assign if_fetch_instr = if_buf_valid[0] ? if_buf0 : imem_rdata;
    // Two words are under way or waiting: no room for a third unless ID takes one
    assign if_full        = if_buf_valid[1] || (if_buf_valid[0] && (if_out_valid || if_req_valid)) ||
                            (if_out_valid && if_req_valid);

    // The SRAM reads in every cycle. When the word is not wanted, the same address comes again
    always @* begin
        if (!rst_n)            imem_addr = 32'd0;
        else if (if_redirect)  imem_addr = ex_redirect_pc;
        else if (if_req_valid) imem_addr = if_req_pc + 32'd4;
        else                   imem_addr = if_req_pc;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc           <= 32'd0;
            if_req_pc    <= 32'd0;
            if_req_valid <= 1'b0;
            if_out_valid <= 1'b0;
            if_buf_valid <= 2'b00;
            if_buf0      <= 32'h00000013;
            if_buf1      <= 32'h00000013;
        end else begin
            if_req_pc <= imem_addr;
            if (if_redirect) begin
                pc           <= ex_redirect_pc;
                if_req_valid <= 1'b1;
                if_out_valid <= 1'b0;
                if_buf_valid <= 2'b00;
            end else begin
                if_req_valid <= !stall_if || !if_full;
                if_out_valid <= if_req_valid;
                if (!stall_if) begin
                    if (if_fetch_valid) pc <= pc + 32'd4;
                    // ID takes the oldest word, the next one moves up
                    if (if_buf_valid[0]) begin
                        if_buf0      <= if_buf_valid[1] ? if_buf1 : imem_rdata;
                        if_buf_valid <= {1'b0, if_buf_valid[1] || if_out_valid};
                    end
                end else if (if_out_valid) begin
                    if (!if_buf_valid[0]) begin
                        if_buf0         <= imem_rdata;
                        if_buf_valid[0] <= 1'b1;
                    end else begin
                        if_buf1         <= imem_rdata;
                        if_buf_valid[1] <= 1'b1;
                    end
                end
            end
        end
    end

    // =========================================================================
    // IF/ID Pipeline Register
    // =========================================================================
    logic        if_id_valid;
    logic [31:0] if_id_pc;
    logic [31:0] if_id_instr;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            if_id_valid <= 1'b0;
            if_id_pc    <= 32'd0;
            if_id_instr <= 32'h00000013; // NOP
        end else if (flush_id) begin
            if_id_valid <= 1'b0;
            if_id_instr <= 32'h00000013;
        end else if (!stall_id) begin
            if_id_valid <= if_fetch_valid;
            if_id_pc    <= pc;
            if_id_instr <= if_fetch_valid ? if_fetch_instr : 32'h00000013;
        end
    end

    // =========================================================================
    // ID Stage Decode & Register File
    // =========================================================================
    logic [6:0]  id_opcode;
    logic [4:0]  id_rd, id_rs1, id_rs2;
    logic [2:0]  id_funct3;
    logic [6:0]  id_funct7;
    logic [31:0] id_imm_i, id_imm_s, id_imm_b, id_imm_u, id_imm_j;
    logic [31:0] id_imm;

    assign id_opcode = if_id_instr[6:0];
    assign id_rd     = if_id_instr[11:7];
    assign id_funct3 = if_id_instr[14:12];
    assign id_rs1    = if_id_instr[19:15];
    assign id_rs2    = if_id_instr[24:20];
    assign id_funct7 = if_id_instr[31:25];

    assign id_imm_i = {{20{if_id_instr[31]}}, if_id_instr[31:20]};
    assign id_imm_s = {{20{if_id_instr[31]}}, if_id_instr[31:25], if_id_instr[11:7]};
    assign id_imm_b = {{19{if_id_instr[31]}}, if_id_instr[31], if_id_instr[7], if_id_instr[30:25], if_id_instr[11:8], 1'b0};
    assign id_imm_u = {if_id_instr[31:12], 12'd0};
    assign id_imm_j = {{11{if_id_instr[31]}}, if_id_instr[31], if_id_instr[19:12], if_id_instr[20], if_id_instr[30:21], 1'b0};

    logic        id_uses_rs1, id_uses_rs2;
    logic        id_reg_we;
    logic        id_alu_src_b_imm;
    logic        id_alu_src_a_pc;
    logic [3:0]  id_alu_op;
    logic        id_is_load, id_is_store, id_is_branch, id_is_jal, id_is_jalr;
    logic        id_is_csr, id_is_mret, id_is_wfi, id_is_md;
    logic        id_is_exc;             // ECALL, EBREAK or an unknown instruction
    logic [3:0]  id_exc_code;
    logic        id_is_cim_act, id_is_cim_rd, id_is_cim_cfg, id_is_cim_array_op;
    logic [2:0]  id_cim_op;
    logic        id_known;              // funct3, funct7 and the fixed fields belong to an instruction that exists

    always @* begin
        case (id_opcode)
            OP_ALU:    id_known = (id_funct7 == 7'b0000000) || (id_funct7 == 7'b0000001) ||
                                  ((id_funct7 == 7'b0100000) && ((id_funct3 == 3'b000) || (id_funct3 == 3'b101)));
            OP_ALUI:   id_known = (id_funct3[1:0] != 2'b01) || (id_funct7 == 7'b0000000) ||
                                  ((id_funct7 == 7'b0100000) && id_funct3[2]);
            OP_LOAD:   id_known = (id_funct3[1:0] != 2'b11) && (id_funct3 != 3'b110);
            OP_STORE:  id_known = !id_funct3[2] && (id_funct3[1:0] != 2'b11);
            OP_BRANCH: id_known = (id_funct3[2:1] != 2'b01);
            OP_JALR:   id_known = (id_funct3 == 3'b000);
            OP_SYS:    id_known = (id_funct3[1:0] != 2'b00) || ((id_funct3 == 3'b000) && (id_rs1 == 5'd0) && (id_rd == 5'd0));
            default:   id_known = 1'b1;
        endcase
    end

    always @* begin
        id_uses_rs1        = 1'b0;
        id_uses_rs2        = 1'b0;
        id_reg_we          = 1'b0;
        id_alu_src_b_imm   = 1'b0;
        id_alu_src_a_pc    = 1'b0;
        id_alu_op          = ALU_ADD;
        id_imm             = id_imm_i;
        id_is_load         = 1'b0;
        id_is_store        = 1'b0;
        id_is_branch       = 1'b0;
        id_is_jal          = 1'b0;
        id_is_jalr         = 1'b0;
        id_is_csr          = 1'b0;
        id_is_mret         = 1'b0;
        id_is_wfi          = 1'b0;
        id_is_md           = 1'b0;
        id_is_exc          = 1'b0;
        id_exc_code        = 4'd2;
        id_is_cim_act      = 1'b0;
        id_is_cim_rd       = 1'b0;
        id_is_cim_cfg      = 1'b0;
        id_is_cim_array_op = 1'b0;
        id_cim_op          = 3'd0;

        case (id_opcode)
            OP_ALU: begin
                id_uses_rs1 = 1'b1;
                id_uses_rs2 = 1'b1;
                id_reg_we   = 1'b1;
                id_is_md    = (id_funct7 == 7'b0000001);
                case (id_funct3)
                    3'b000: id_alu_op = id_funct7[5] ? ALU_SUB : ALU_ADD;
                    3'b001: id_alu_op = ALU_SLL;
                    3'b010: id_alu_op = ALU_SLT;
                    3'b011: id_alu_op = ALU_SLTU;
                    3'b100: id_alu_op = ALU_XOR;
                    3'b101: id_alu_op = id_funct7[5] ? ALU_SRA : ALU_SRL;
                    3'b110: id_alu_op = ALU_OR;
                    3'b111: id_alu_op = ALU_AND;
                    default: id_alu_op = ALU_ADD;
                endcase
            end

            OP_ALUI: begin
                id_uses_rs1      = 1'b1;
                id_reg_we        = 1'b1;
                id_alu_src_b_imm = 1'b1;
                id_imm           = id_imm_i;
                case (id_funct3)
                    3'b000: id_alu_op = ALU_ADD;
                    3'b001: id_alu_op = ALU_SLL;
                    3'b010: id_alu_op = ALU_SLT;
                    3'b011: id_alu_op = ALU_SLTU;
                    3'b100: id_alu_op = ALU_XOR;
                    3'b101: id_alu_op = id_funct7[5] ? ALU_SRA : ALU_SRL;
                    3'b110: id_alu_op = ALU_OR;
                    3'b111: id_alu_op = ALU_AND;
                    default: id_alu_op = ALU_ADD;
                endcase
            end

            OP_LUI: begin
                id_reg_we        = 1'b1;
                id_alu_src_b_imm = 1'b1;
                id_alu_op        = ALU_PASS_B;
                id_imm           = id_imm_u;
            end

            OP_AUIPC: begin
                id_reg_we        = 1'b1;
                id_alu_src_a_pc  = 1'b1;
                id_alu_src_b_imm = 1'b1;
                id_alu_op        = ALU_ADD;
                id_imm           = id_imm_u;
            end

            OP_LOAD: begin
                id_uses_rs1      = 1'b1;
                id_reg_we        = 1'b1;
                id_alu_src_b_imm = 1'b1;
                id_alu_op        = ALU_ADD;
                id_imm           = id_imm_i;
                id_is_load       = 1'b1;
            end

            OP_STORE: begin
                id_uses_rs1      = 1'b1;
                id_uses_rs2      = 1'b1;
                id_alu_src_b_imm = 1'b1;
                id_alu_op        = ALU_ADD;
                id_imm           = id_imm_s;
                id_is_store      = 1'b1;
            end

            OP_BRANCH: begin
                id_uses_rs1  = 1'b1;
                id_uses_rs2  = 1'b1;
                id_imm       = id_imm_b;
                id_is_branch = 1'b1;
            end

            OP_JAL: begin
                id_reg_we = 1'b1;
                id_imm    = id_imm_j;
                id_is_jal = 1'b1;
            end

            OP_JALR: begin
                id_uses_rs1 = 1'b1;
                id_reg_we   = 1'b1;
                id_imm      = id_imm_i;
                id_is_jalr  = 1'b1;
            end

            OP_SYS: begin
                if (id_funct3[1:0] != 2'b00) begin
                    id_is_csr   = 1'b1;
                    id_reg_we   = 1'b1;
                    id_uses_rs1 = !id_funct3[2];
                end else begin
                    case (if_id_instr[31:20])
                        12'h302: id_is_mret = 1'b1;
                        12'h105: id_is_wfi  = 1'b1;
                        default: begin
                            id_is_exc   = 1'b1;
                            id_exc_code = (if_id_instr[31:20] == 12'h000) ? 4'd11 :   // ECALL
                                          (if_id_instr[31:20] == 12'h001) ? 4'd3  :   // EBREAK
                                                                            4'd2;
                        end
                    endcase
                end
            end

            OP_FENCE: ;

            OP_CIM: begin
                id_cim_op = id_funct3;
                case (id_funct3)
                    CIM_CFG: begin
                        id_uses_rs1        = 1'b1;
                        id_reg_we          = 1'b1;
                        id_is_cim_cfg      = 1'b1;
                        id_is_cim_array_op = 1'b1;
                        id_imm             = {20'd0, if_id_instr[31:20]};
                    end
                    CIM_LDW, CIM_LDA: begin
                        id_uses_rs1        = 1'b1;
                        id_uses_rs2        = 1'b1;
                        id_is_cim_array_op = 1'b1;
                        id_imm             = id_imm_s;
                    end
                    CIM_MAC: begin
                        id_is_cim_array_op = 1'b1;
                        id_imm             = {20'd0, if_id_instr[31:20]};
                    end
                    CIM_RD: begin
                        id_uses_rs1        = 1'b1;
                        id_reg_we          = 1'b1;
                        id_is_cim_rd       = 1'b1;
                        id_is_cim_array_op = 1'b1;
                        id_imm             = {20'd0, if_id_instr[31:20]};
                    end
                    CIM_ACT: begin
                        id_uses_rs1   = 1'b1;
                        id_uses_rs2   = (id_funct7[2:0] == ACT_RELU_CLAMP) ||
                                        (id_funct7[2:0] == ACT_REQUANT_I8) ||
                                        (id_funct7[2:0] == ACT_PACK4);
                        id_reg_we     = 1'b1;
                        id_is_cim_act = 1'b1;
                    end
                    CIM_SYNC: begin
                        id_is_cim_array_op = 1'b1;
                    end
                    default: id_is_exc = 1'b1;
                endcase
            end

            default: id_is_exc = 1'b1;
        endcase

        // A code that does not exist only traps. Without a trap handler it halts the CPU, and then it must not do anything else either
        if (!id_known) begin
            id_reg_we    = 1'b0;
            id_is_load   = 1'b0;
            id_is_store  = 1'b0;
            id_is_branch = 1'b0;
            id_is_jalr   = 1'b0;
            id_is_mret   = 1'b0;
            id_is_wfi    = 1'b0;
            id_is_exc    = 1'b1;
            id_exc_code  = 4'd2;
        end
    end

    // Writeback wires needed by regfile & hazard_unit
    logic        mem_wb_valid;
    logic        mem_wb_reg_we;
    logic [4:0]  mem_wb_rd;
    logic [31:0] wb_wdata;
    logic [31:0] id_rs1_data, id_rs2_data;

    regfile u_regfile (
        .clk      (clk),
        .rst_n    (rst_n),
        .rs1_addr (id_rs1),
        .rs2_addr (id_rs2),
        .rs1_data (id_rs1_data),
        .rs2_data (id_rs2_data),
        .wr_en    (mem_wb_valid && mem_wb_reg_we),
        .wr_addr  (mem_wb_rd),
        .wr_data  (wb_wdata)
    );

    // =========================================================================
    // ID/EX Pipeline Registers
    // =========================================================================
    logic        id_ex_valid;
    logic [31:0] id_ex_pc;
    logic [31:0] id_ex_rs1_data, id_ex_rs2_data;
    logic [31:0] id_ex_imm;
    logic [4:0]  id_ex_rs1, id_ex_rs2, id_ex_rd;
    logic [2:0]  id_ex_funct3;
    logic [2:0]  id_ex_act_funct;
    logic [11:0] id_ex_csr_addr;
    logic        id_ex_reg_we;
    logic        id_ex_alu_src_b_imm, id_ex_alu_src_a_pc;
    logic [3:0]  id_ex_alu_op;
    logic        id_ex_is_load, id_ex_is_store, id_ex_is_branch, id_ex_is_jal, id_ex_is_jalr;
    logic        id_ex_is_csr, id_ex_is_mret, id_ex_is_wfi, id_ex_is_md, id_ex_is_exc;
    logic [3:0]  id_ex_exc_code;
    logic        id_ex_is_cim_act, id_ex_is_cim_rd, id_ex_is_cim_cfg, id_ex_is_cim_array_op;
    logic [2:0]  id_ex_cim_op;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            id_ex_valid           <= 1'b0;
            id_ex_pc              <= 32'd0;
            id_ex_rs1_data        <= 32'd0;
            id_ex_rs2_data        <= 32'd0;
            id_ex_imm             <= 32'd0;
            id_ex_rs1             <= 5'd0;
            id_ex_rs2             <= 5'd0;
            id_ex_rd              <= 5'd0;
            id_ex_funct3          <= 3'd0;
            id_ex_act_funct       <= 3'd0;
            id_ex_csr_addr        <= 12'd0;
            id_ex_exc_code        <= 4'd0;
            id_ex_reg_we          <= 1'b0;
            id_ex_alu_src_b_imm   <= 1'b0;
            id_ex_alu_src_a_pc    <= 1'b0;
            id_ex_alu_op          <= ALU_ADD;
            id_ex_is_load         <= 1'b0;
            id_ex_is_store        <= 1'b0;
            id_ex_is_branch       <= 1'b0;
            id_ex_is_jal          <= 1'b0;
            id_ex_is_jalr         <= 1'b0;
            id_ex_is_csr          <= 1'b0;
            id_ex_is_mret         <= 1'b0;
            id_ex_is_wfi          <= 1'b0;
            id_ex_is_md           <= 1'b0;
            id_ex_is_exc          <= 1'b0;
            id_ex_is_cim_act      <= 1'b0;
            id_ex_is_cim_rd       <= 1'b0;
            id_ex_is_cim_cfg      <= 1'b0;
            id_ex_is_cim_array_op <= 1'b0;
            id_ex_cim_op          <= 3'd0;
        end else if (flush_ex) begin
            id_ex_valid           <= 1'b0;
            id_ex_reg_we          <= 1'b0;
            id_ex_is_load         <= 1'b0;
            id_ex_is_store        <= 1'b0;
            id_ex_is_branch       <= 1'b0;
            id_ex_is_jal          <= 1'b0;
            id_ex_is_jalr         <= 1'b0;
            id_ex_is_csr          <= 1'b0;
            id_ex_is_mret         <= 1'b0;
            id_ex_is_wfi          <= 1'b0;
            id_ex_is_md           <= 1'b0;
            id_ex_is_exc          <= 1'b0;
            id_ex_is_cim_act      <= 1'b0;
            id_ex_is_cim_rd       <= 1'b0;
            id_ex_is_cim_cfg      <= 1'b0;
            id_ex_is_cim_array_op <= 1'b0;
        end else if (!stall_ex) begin
            id_ex_valid           <= if_id_valid;
            id_ex_pc              <= if_id_pc;
            id_ex_rs1_data        <= id_rs1_data;
            id_ex_rs2_data        <= id_rs2_data;
            id_ex_imm             <= id_imm;
            id_ex_rs1             <= id_rs1;
            id_ex_rs2             <= id_rs2;
            id_ex_rd              <= id_rd;
            id_ex_funct3          <= id_funct3;
            id_ex_act_funct       <= id_funct7[2:0];
            id_ex_csr_addr        <= if_id_instr[31:20];
            id_ex_reg_we          <= id_reg_we;
            id_ex_alu_src_b_imm   <= id_alu_src_b_imm;
            id_ex_alu_src_a_pc    <= id_alu_src_a_pc;
            id_ex_alu_op          <= id_alu_op;
            id_ex_is_load         <= id_is_load;
            id_ex_is_store        <= id_is_store;
            id_ex_is_branch       <= id_is_branch;
            id_ex_is_jal          <= id_is_jal;
            id_ex_is_jalr         <= id_is_jalr;
            id_ex_is_csr          <= id_is_csr;
            id_ex_is_mret         <= id_is_mret;
            id_ex_is_wfi          <= id_is_wfi;
            id_ex_is_md           <= id_is_md;
            id_ex_is_exc          <= id_is_exc;
            id_ex_exc_code        <= id_exc_code;
            id_ex_is_cim_act      <= id_is_cim_act;
            id_ex_is_cim_rd       <= id_is_cim_rd;
            id_ex_is_cim_cfg      <= id_is_cim_cfg;
            id_ex_is_cim_array_op <= id_is_cim_array_op;
            id_ex_cim_op          <= id_cim_op;
        end else begin
            // Capture active MEM/WB forwards before MEM/WB moves on or is cleared
            if (fwd_a == 2'b10) id_ex_rs1_data <= wb_wdata;
            if (fwd_b == 2'b10) id_ex_rs2_data <= wb_wdata;
        end
    end

    // =========================================================================
    // EX Stage (Forwarding, ALU, Branches, CIM Addr Calculation)
    // =========================================================================
    logic        ex_mem_valid;
    logic        ex_mem_reg_we;
    logic [4:0]  ex_mem_rd;
    logic [31:0] ex_mem_alu_out;

    logic [31:0] ex_fwd_rs1, ex_fwd_rs2;
    logic [31:0] ex_alu_a, ex_alu_b, ex_alu_res;
    logic        ex_br_taken;
    logic [31:0] ex_result;
    logic [31:0] ex_csr_val;
    logic [31:0] cim_cfg_now;           // With a CIM.CFG that is still in MEM
    logic        cim_mac_in_mem;        // A CIM.MAC starts at the end of this cycle: the status already shows its product

    // Traps and interrupts
    logic        ex_wait, ex_irq, ex_trap, ex_halt, ex_commit;
    logic [3:0]  irq_on;
    logic        md_done;
    logic        md_run;                // Started, not done
    logic [31:0] md_result;
    logic [31:0] csr_src, csr_wdata;
    logic        csr_we;

    assign irq_on    = mie & mip;
    assign ex_wait   = id_ex_valid && ((id_ex_is_md && !md_done) || (id_ex_is_wfi && (irq_on == 4'd0)));
    // An interrupt waits until WFI, a multiplication or a division has finished, and is taken on the next instruction.
    // So the program goes on behind WFI after the handler, and no division starts again
    assign ex_irq    = id_ex_valid && mstatus_mie && (irq_on != 4'd0) && !id_ex_is_md && !id_ex_is_wfi && (csr_mtvec != 30'd0);
    assign ex_trap   = ex_irq || (id_ex_valid && id_ex_is_exc && (csr_mtvec != 30'd0));
    assign ex_halt   = id_ex_is_exc && (csr_mtvec == 30'd0);
    assign ex_commit = id_ex_valid && !stall_ex && !kill_ex_stage;

    muldiv u_muldiv (
        .clk    (clk),
        .rst_n  (rst_n),
        .start  (id_ex_valid && id_ex_is_md && !md_done && !md_run && !stall_mem && !kill_ex_stage),
        .funct3 (id_ex_funct3),
        .op_a   (ex_fwd_rs1),
        .op_b   (ex_fwd_rs2),
        .ack    (ex_commit),
        .done   (md_done),
        .result (md_result)
    );
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) md_run <= 1'b0;
        else        md_run <= id_ex_valid && id_ex_is_md && !md_done && !stall_mem && !kill_ex_stage;
    end

    always @* begin
        case (fwd_a)
            2'b01:   ex_fwd_rs1 = ex_mem_alu_out;
            2'b10:   ex_fwd_rs1 = wb_wdata;
            default: ex_fwd_rs1 = id_ex_rs1_data;
        endcase
        case (fwd_b)
            2'b01:   ex_fwd_rs2 = ex_mem_alu_out;
            2'b10:   ex_fwd_rs2 = wb_wdata;
            default: ex_fwd_rs2 = id_ex_rs2_data;
        endcase

        ex_alu_a = id_ex_alu_src_a_pc  ? id_ex_pc  : ex_fwd_rs1;
        ex_alu_b = id_ex_alu_src_b_imm ? id_ex_imm : ex_fwd_rs2;

        case (id_ex_csr_addr)
            CSR_CYCLE:      ex_csr_val = csr_cycle;
            CSR_INSTRET:    ex_csr_val = csr_instret;
            CSR_CIM_STATUS: ex_csr_val = cim_mac_in_mem ? 32'd1 : {30'd0, cim_done_sticky, cim_busy};
            CSR_CIM_CFG:    ex_csr_val = cim_cfg_now;
            CSR_MCYCLE:     ex_csr_val = csr_cycle;
            CSR_MINSTRET:   ex_csr_val = csr_instret;
            CSR_CYCLEH,   CSR_MCYCLEH:   ex_csr_val = csr_cycleh;
            CSR_INSTRETH, CSR_MINSTRETH: ex_csr_val = csr_instreth;
            CSR_MSTATUS:    ex_csr_val = {24'h000018, mstatus_mpie, 3'd0, mstatus_mie, 3'd0};
            CSR_MISA:       ex_csr_val = 32'h40801100;      // RV32, I, M, own instructions
            CSR_MIE:        ex_csr_val = {13'd0, mie[3:1], 8'd0, mie[0], 7'd0};
            CSR_MIP:        ex_csr_val = {13'd0, mip[3:1], 8'd0, mip[0], 7'd0};
            CSR_MTVEC:      ex_csr_val = {csr_mtvec, 2'b00};
            CSR_MEPC:       ex_csr_val = {csr_mepc, 2'b00};
            CSR_MCAUSE:     ex_csr_val = {mcause_irq, 26'd0, mcause_code};
            CSR_MSCRATCH:   ex_csr_val = csr_mscratch;
            default:        ex_csr_val = 32'd0;
        endcase
    end

    alu u_alu (
        .alu_op     (id_ex_alu_op),
        .op_a       (ex_alu_a),
        .op_b       (ex_alu_b),
        .br_funct3  (id_ex_funct3),
        .is_cim_act (id_ex_is_cim_act),
        .act_funct  (id_ex_act_funct),
        .result     (ex_alu_res),
        .br_taken   (ex_br_taken)
    );

    always @* begin
        if (id_ex_is_jal || id_ex_is_jalr) begin
            ex_result = id_ex_pc + 32'd4;
        end else if (id_ex_is_csr) begin
            ex_result = ex_csr_val;
        end else if (id_ex_is_md) begin
            ex_result = md_result;
        end else if (id_ex_is_cim_cfg) begin
            ex_result = cim_cfg_now;
        end else if (id_ex_is_cim_rd || (id_ex_is_cim_array_op && (id_ex_cim_op == CIM_LDA))) begin
            ex_result = ex_fwd_rs1 + id_ex_imm;
        end else if (id_ex_is_cim_array_op && (id_ex_cim_op == CIM_LDW)) begin
            ex_result = ex_fwd_rs1;
        end else begin
            ex_result = ex_alu_res;
        end

        ex_redirect = ex_trap || (id_ex_valid &&
                      ((id_ex_is_branch && ex_br_taken) || id_ex_is_jal || id_ex_is_jalr || id_ex_is_mret));

        if (ex_trap) begin
            ex_redirect_pc = {csr_mtvec, 2'b00};
        end else if (id_ex_is_mret) begin
            ex_redirect_pc = {csr_mepc, 2'b00};
        end else if (id_ex_is_jalr) begin
            ex_redirect_pc = (ex_fwd_rs1 + id_ex_imm) & 32'hFFFFFFFE;
        end else begin
            ex_redirect_pc = id_ex_pc + id_ex_imm;
        end
    end

    // Writes to the machine-mode registers. They take effect in EX, so the next instruction already sees them
    assign csr_src   = id_ex_funct3[2] ? {27'd0, id_ex_rs1} : ex_fwd_rs1;
    assign csr_wdata = (id_ex_funct3[1:0] == 2'b01) ? csr_src :
                       (id_ex_funct3[1:0] == 2'b10) ? (ex_csr_val | csr_src) : (ex_csr_val & ~csr_src);
    assign csr_we    = ex_commit && !ex_trap && id_ex_is_csr && ((id_ex_funct3[1:0] == 2'b01) || (id_ex_rs1 != 5'd0));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mstatus_mie  <= 1'b0;
            mstatus_mpie <= 1'b0;
            mie          <= 4'd0;
            mip          <= 4'd0;
            csr_mtvec    <= 30'd0;
            csr_mepc     <= 30'd0;
            csr_mscratch <= 32'd0;
            mcause_irq   <= 1'b0;
            mcause_code  <= 5'd0;
            dma_busy_d1  <= 1'b0;
            sfu_busy_d1  <= 1'b0;
        end else begin
            if (csr_we) begin
                case (id_ex_csr_addr)
                    CSR_MSTATUS:  begin mstatus_mie <= csr_wdata[3]; mstatus_mpie <= csr_wdata[7]; end
                    CSR_MIE:      mie          <= {csr_wdata[18:16], csr_wdata[7]};
                    CSR_MIP:      mip[3:1]     <= mip[3:1] & csr_wdata[18:16];      // Software can only clear them
                    CSR_MTVEC:    csr_mtvec    <= csr_wdata[31:2];
                    CSR_MEPC:     csr_mepc     <= csr_wdata[31:2];
                    CSR_MSCRATCH: csr_mscratch <= csr_wdata;
                    CSR_MCAUSE:   begin mcause_irq <= csr_wdata[31]; mcause_code <= csr_wdata[4:0]; end
                    default: ;
                endcase
            end

            if (ex_commit && ex_trap) begin
                mstatus_mie  <= 1'b0;
                mstatus_mpie <= mstatus_mie;
                csr_mepc     <= id_ex_pc[31:2];
                mcause_irq   <= ex_irq;
                mcause_code  <= !ex_irq   ? {1'b0, id_ex_exc_code} :
                                irq_on[1] ? 5'd16 : irq_on[2] ? 5'd17 : irq_on[3] ? 5'd18 : 5'd7;
            end else if (ex_commit && id_ex_is_mret) begin
                mstatus_mie  <= mstatus_mpie;
                mstatus_mpie <= 1'b1;
            end

            // A new event wins over a write that clears the bit in the same cycle
            dma_busy_d1 <= dma_busy;
            sfu_busy_d1 <= sfu_busy;
            mip[0]      <= timer_irq;
            if (cim_done)                 mip[1] <= 1'b1;
            if (dma_busy_d1 && !dma_busy) mip[2] <= 1'b1;
            if (sfu_busy_d1 && !sfu_busy) mip[3] <= 1'b1;
        end
    end

    // =========================================================================
    // EX/MEM Pipeline Registers
    // =========================================================================
    logic [31:0] ex_mem_rs1_val;
    logic [31:0] ex_mem_rs2_val;
    logic [31:0] ex_mem_imm;
    logic        ex_mem_is_load, ex_mem_is_store;
    logic        ex_mem_is_halt;
    logic        ex_mem_is_cim_rd, ex_mem_is_cim_cfg, ex_mem_is_cim_array_op;
    logic [2:0]  ex_mem_cim_op;
    logic [2:0]  ex_mem_funct3;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_mem_valid           <= 1'b0;
            ex_mem_alu_out         <= 32'd0;
            ex_mem_rs1_val         <= 32'd0;
            ex_mem_rs2_val         <= 32'd0;
            ex_mem_imm             <= 32'd0;
            ex_mem_rd              <= 5'd0;
            ex_mem_reg_we          <= 1'b0;
            ex_mem_is_load         <= 1'b0;
            ex_mem_is_store        <= 1'b0;
            ex_mem_is_halt         <= 1'b0;
            ex_mem_is_cim_rd       <= 1'b0;
            ex_mem_is_cim_cfg      <= 1'b0;
            ex_mem_is_cim_array_op <= 1'b0;
            ex_mem_cim_op          <= 3'd0;
            ex_mem_funct3          <= 3'd0;
        end else if (kill_ex_stage || (!stall_mem && (stall_ex || ex_trap))) begin
            // Nothing enters EX/MEM: after a HALT, on a trap, and while EX needs more cycles
            ex_mem_valid           <= 1'b0;
            ex_mem_reg_we          <= 1'b0;
            ex_mem_is_load         <= 1'b0;
            ex_mem_is_store        <= 1'b0;
            ex_mem_is_halt         <= 1'b0;
            ex_mem_is_cim_rd       <= 1'b0;
            ex_mem_is_cim_cfg      <= 1'b0;
            ex_mem_is_cim_array_op <= 1'b0;
        end else if (!stall_mem) begin
            ex_mem_valid           <= id_ex_valid;
            ex_mem_alu_out         <= ex_result;
            ex_mem_rs1_val         <= ex_fwd_rs1;
            ex_mem_rs2_val         <= ex_fwd_rs2;
            ex_mem_imm             <= id_ex_imm;
            ex_mem_rd              <= id_ex_rd;
            ex_mem_reg_we          <= id_ex_reg_we;
            ex_mem_is_load         <= id_ex_is_load;
            ex_mem_is_store        <= id_ex_is_store;
            ex_mem_is_halt         <= ex_halt;
            ex_mem_is_cim_rd       <= id_ex_is_cim_rd;
            ex_mem_is_cim_cfg      <= id_ex_is_cim_cfg;
            ex_mem_is_cim_array_op <= id_ex_is_cim_array_op;
            ex_mem_cim_op          <= id_ex_cim_op;
            ex_mem_funct3          <= id_ex_funct3;
        end
    end

    // =========================================================================
    // MEM Stage (DMEM Access, read data after two cycles + CIM Array Dispatch)
    // =========================================================================
    // A load stays in MEM for three cycles: request, the SRAM reads, its output register holds the word
    logic dmem_rd_wait, dmem_rd_last;

    assign cim_cfg_now = (ex_mem_valid && ex_mem_is_cim_cfg) ? (ex_mem_rs1_val | ex_mem_imm) : csr_cim_cfg;

    assign cim_mac_in_mem = ex_mem_valid && ex_mem_is_cim_array_op && (ex_mem_cim_op == CIM_MAC);

    assign dmem_re    = ex_mem_valid && ex_mem_is_load && !dmem_rd_wait && !dmem_rd_last;
    assign dmem_we    = ex_mem_valid && ex_mem_is_store;
    assign dmem_addr  = ex_mem_alu_out;
    wire [1:0] bo = ex_mem_alu_out[1:0];
    assign dmem_wdata = (ex_mem_funct3[1:0]==2'b00) ? {4{ex_mem_rs2_val[7:0]}} : (ex_mem_funct3[1:0]==2'b01) ? {2{ex_mem_rs2_val[15:0]}} : ex_mem_rs2_val;
    assign dmem_wmask = (ex_mem_funct3[1:0]==2'b00) ? (4'b0001 << bo) : (ex_mem_funct3[1:0]==2'b01) ? (bo[1] ? 4'b1100 : 4'b0011) : 4'b1111;

    // Byte and halfword loads. The read data crosses the chip and arrives late in the cycle, so the whole
    // word goes straight into the MEM/WB register. Here we only decode which bytes of it
    // are wanted; they are picked and sign-extended in WB.
    wire       ld_b    = ex_mem_is_load && (ex_mem_funct3[1:0] == 2'b00);
    wire       ld_h    = ex_mem_is_load && (ex_mem_funct3[1:0] == 2'b01);
    wire       ld_sext = !ex_mem_funct3[2];
    wire [3:0] ld_at   = 4'b0001 << bo;             // the byte the address points at
    wire [3:0] ld_next = {ld_at[2:0], 1'b0};        // the byte above it

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dmem_rd_wait <= 1'b0;
            dmem_rd_last <= 1'b0;
        end else begin
            dmem_rd_wait <= dmem_re;
            dmem_rd_last <= dmem_rd_wait;
        end
    end

    always @* begin
        cim_cmd_valid    = ex_mem_valid && ex_mem_is_cim_array_op && !cim_busy;
        cim_cmd_op       = ex_mem_cim_op;
        cim_cmd_bank     = (ex_mem_cim_op == CIM_MAC) ? ex_mem_imm[3:1] : ex_mem_imm[4:2];
        cim_cmd_row      = ex_mem_rs1_val[3:0];
        cim_cmd_grp      = (ex_mem_cim_op == CIM_LDA) ? ex_mem_alu_out[1:0] : ex_mem_imm[1:0];
        cim_cmd_col      = ex_mem_alu_out[3:0];
        cim_cmd_accum    = ex_mem_imm[0];
        cim_cmd_rd_quant = ex_mem_imm[5];
        cim_cmd_wdata    = ex_mem_rs2_val;
    end

    // =========================================================================
    // MEM/WB Pipeline Registers & CSR Updates
    // (WB writeback mux placed before MEM/WB register to shorten EX forwarding path.
    //  Only the byte pick of loads sits behind it, because SRAM data arrives late.)
    // =========================================================================
    logic [31:0] mem_stage_wb_data;
    logic [31:0] mem_wb_raw;        // whole memory word, CIM result or ALU result
    logic        mem_wb_word;       // result[31:16] is raw[31:16]
    logic [3:0]  mem_wb_lo;         // one-hot: the byte that becomes result[7:0]
    logic [3:1]  mem_wb_hi;         // one-hot: the byte that becomes result[15:8]
    logic [3:0]  mem_wb_sign_h;     // one-hot: the byte whose sign fills result[31:16]
    logic [3:0]  mem_wb_sign_b;     // one-hot: the byte whose sign fills result[15:8]

    always @* begin
        if (ex_mem_is_load) begin
            mem_stage_wb_data = dmem_rdata;
        end else if (ex_mem_is_cim_rd) begin
            mem_stage_wb_data = cim_rd_data;
        end else begin
            mem_stage_wb_data = ex_mem_alu_out;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_wb_valid     <= 1'b0;
            mem_wb_reg_we    <= 1'b0;
            mem_wb_rd        <= 5'd0;
            mem_wb_raw       <= 32'd0;
            mem_wb_word      <= 1'b0;
            mem_wb_lo        <= 4'd0;
            mem_wb_hi        <= 3'd0;
            mem_wb_sign_h    <= 4'd0;
            mem_wb_sign_b    <= 4'd0;
            csr_cycle        <= 32'd0;
            csr_instret      <= 32'd0;
            csr_cycleh       <= 32'd0;
            csr_instreth     <= 32'd0;
            csr_cim_cfg      <= 32'd0;
            cim_done_sticky  <= 1'b0;
            halted           <= 1'b0;
        end else begin
            if (!halted) begin
                csr_cycle <= csr_cycle + 32'd1;
                if (csr_cycle == 32'hFFFFFFFF) csr_cycleh <= csr_cycleh + 32'd1;
            end
            if (cim_done) begin
                cim_done_sticky <= 1'b1;
            end

            if (flush_mem) begin
                mem_wb_valid     <= 1'b0;
                mem_wb_reg_we    <= 1'b0;
            end else begin
                mem_wb_valid     <= ex_mem_valid;
                mem_wb_reg_we    <= ex_mem_reg_we;
                mem_wb_rd        <= ex_mem_rd;
                mem_wb_raw       <= mem_stage_wb_data;
                mem_wb_word      <= !(ld_b || ld_h);
                mem_wb_lo        <= (ld_b || ld_h) ? ld_at : 4'b0001;
                mem_wb_hi        <= ld_b ? 3'b000 : ld_h ? ld_next[3:1] : 3'b001;
                mem_wb_sign_h    <= !ld_sext ? 4'd0 : ld_b ? ld_at : ld_h ? ld_next : 4'd0;
                mem_wb_sign_b    <= (ld_sext && ld_b) ? ld_at : 4'd0;

                if (ex_mem_valid) begin
                    csr_instret <= csr_instret + 32'd1;
                    if (csr_instret == 32'hFFFFFFFF) csr_instreth <= csr_instreth + 32'd1;
                    if (ex_mem_is_cim_cfg) begin
                        csr_cim_cfg <= ex_mem_rs1_val | ex_mem_imm;
                    end
                    if (ex_mem_is_cim_array_op && (ex_mem_cim_op == CIM_MAC)) begin
                        cim_done_sticky <= 1'b0;
                    end
                    if (ex_mem_is_halt) begin
                        halted <= 1'b1;
                    end
                end
            end
        end
    end

    wire [3:0] wb_msb = {mem_wb_raw[31], mem_wb_raw[23], mem_wb_raw[15], mem_wb_raw[7]};

    assign wb_wdata[31:16] = ({16{mem_wb_word}} & mem_wb_raw[31:16]) | {16{|(wb_msb & mem_wb_sign_h)}};
    assign wb_wdata[15:8]  = ({8{mem_wb_hi[1]}} & mem_wb_raw[15:8])
                           | ({8{mem_wb_hi[2]}} & mem_wb_raw[23:16])
                           | ({8{mem_wb_hi[3]}} & mem_wb_raw[31:24])
                           | {8{|(wb_msb & mem_wb_sign_b)}};
    assign wb_wdata[7:0]   = ({8{mem_wb_lo[0]}} & mem_wb_raw[7:0])
                           | ({8{mem_wb_lo[1]}} & mem_wb_raw[15:8])
                           | ({8{mem_wb_lo[2]}} & mem_wb_raw[23:16])
                           | ({8{mem_wb_lo[3]}} & mem_wb_raw[31:24]);

    // =========================================================================
    // Hazard & Forwarding Control
    // =========================================================================
    hazard_unit u_hazard (
        .id_ex_rs1              (id_ex_rs1),
        .id_ex_rs2              (id_ex_rs2),
        .id_ex_valid            (id_ex_valid),
        .ex_mem_valid           (ex_mem_valid),
        .ex_mem_reg_we          (ex_mem_reg_we),
        .ex_mem_rd              (ex_mem_rd),
        .ex_mem_is_load         (ex_mem_is_load),
        .ex_mem_is_cim_rd       (ex_mem_is_cim_rd),
        .mem_wb_valid           (mem_wb_valid),
        .mem_wb_reg_we          (mem_wb_reg_we),
        .mem_wb_rd              (mem_wb_rd),
        .id_rs1                 (id_rs1),
        .id_rs2                 (id_rs2),
        .id_uses_rs1            (id_uses_rs1),
        .id_uses_rs2            (id_uses_rs2),
        .id_ex_rd               (id_ex_rd),
        .id_ex_is_load          (id_ex_is_load),
        .id_ex_is_cim_rd        (id_ex_is_cim_rd),
        .ex_redirect            (ex_redirect),
        .ex_wait                (ex_wait),
        .ex_mem_is_cim_array_op (ex_mem_is_cim_array_op),
        .ex_mem_is_halt         (ex_mem_is_halt),
        .cim_busy               (cim_busy),
        .dmem_stall             (dmem_re || dmem_rd_wait),
        .halted                 (halted),
        .fwd_a                  (fwd_a),
        .fwd_b                  (fwd_b),
        .stall_if               (stall_if),
        .stall_id               (stall_id),
        .stall_ex               (stall_ex),
        .stall_mem              (stall_mem),
        .flush_id               (flush_id),
        .flush_ex               (flush_ex),
        .flush_mem              (flush_mem),
        .kill_ex_stage          (kill_ex_stage)
    );

endmodule : cim_risc_core

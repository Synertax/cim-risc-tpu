`timescale 1ns/1ps
// =============================================================================
// Module: hazard_unit
// Description: Full EX/MEM & MEM/WB data forwarding, 1-cycle load-use interlock
//              (for LW and CIM.RD), branch flush, and decoupled CIM busy stall.
//              An instruction that needs several cycles in EX (multiply, divide,
//              WFI) holds itself and everything behind it, while MEM goes on empty.
// =============================================================================
module hazard_unit (
    // EX stage operand forwarding sources
    input  logic [4:0] id_ex_rs1,
    input  logic [4:0] id_ex_rs2,
    input  logic       id_ex_valid,

    // EX/MEM and MEM/WB writeback state
    input  logic       ex_mem_valid,
    input  logic       ex_mem_reg_we,
    input  logic [4:0] ex_mem_rd,
    input  logic       ex_mem_is_load,
    input  logic       ex_mem_is_cim_rd,

    input  logic       mem_wb_valid,
    input  logic       mem_wb_reg_we,
    input  logic [4:0] mem_wb_rd,

    // ID stage load-use / CIM.RD-use detection
    input  logic [4:0] id_rs1,
    input  logic [4:0] id_rs2,
    input  logic       id_uses_rs1,
    input  logic       id_uses_rs2,
    input  logic [4:0] id_ex_rd,
    input  logic       id_ex_is_load,
    input  logic       id_ex_is_cim_rd,

    // Control & CIM array / synchronous DMEM status
    input  logic       ex_redirect,
    input  logic       ex_wait,             // The instruction in EX is not finished
    input  logic       ex_mem_is_cim_array_op,
    input  logic       ex_mem_is_halt,
    input  logic       cim_busy,
    input  logic       dmem_stall,
    input  logic       halted,

    // Forwarding selects: 2'b00 = ID/EX, 2'b01 = EX/MEM, 2'b10 = MEM/WB
    output logic [1:0] fwd_a,
    output logic [1:0] fwd_b,

    // Pipeline control signals
    output logic       stall_if,
    output logic       stall_id,
    output logic       stall_ex,
    output logic       stall_mem,
    output logic       flush_id,
    output logic       flush_ex,
    output logic       flush_mem,
    output logic       kill_ex_stage
);

    logic load_use_hazard;
    logic cim_stall;
    logic mem_stall;
    logic halt_freeze;
    logic ex_hold;

    always @* begin
        // Forwarding to EX stage
        fwd_a = 2'b00;
        if (ex_mem_valid && ex_mem_reg_we && (ex_mem_rd != 5'd0) &&
            !ex_mem_is_load && !ex_mem_is_cim_rd && (ex_mem_rd == id_ex_rs1)) begin
            fwd_a = 2'b01;
        end else if (mem_wb_valid && mem_wb_reg_we && (mem_wb_rd != 5'd0) &&
                     (mem_wb_rd == id_ex_rs1)) begin
            fwd_a = 2'b10;
        end

        fwd_b = 2'b00;
        if (ex_mem_valid && ex_mem_reg_we && (ex_mem_rd != 5'd0) &&
            !ex_mem_is_load && !ex_mem_is_cim_rd && (ex_mem_rd == id_ex_rs2)) begin
            fwd_b = 2'b01;
        end else if (mem_wb_valid && mem_wb_reg_we && (mem_wb_rd != 5'd0) &&
                     (mem_wb_rd == id_ex_rs2)) begin
            fwd_b = 2'b10;
        end

        // 1-cycle interlock when consumer in ID depends on LW or CIM.RD in EX
        load_use_hazard = id_ex_valid && (id_ex_is_load || id_ex_is_cim_rd) && (id_ex_rd != 5'd0) &&
                          ((id_uses_rs1 && (id_ex_rd == id_rs1)) ||
                           (id_uses_rs2 && (id_ex_rd == id_rs2)));

        // Stall MEM & upstream when an array-touching op/HALT hits MEM while CIM is busy,
        // or while waiting 1 cycle for synchronous OpenRAM DMEM load data
        cim_stall   = ex_mem_valid && (ex_mem_is_cim_array_op || ex_mem_is_halt) && cim_busy;
        mem_stall   = cim_stall || dmem_stall;
        halt_freeze = halted || (ex_mem_valid && ex_mem_is_halt && !cim_busy);

        ex_hold     = ex_wait && !halt_freeze;

        stall_mem     = mem_stall;
        stall_ex      = mem_stall || ex_hold;
        stall_id      = mem_stall || ex_hold || load_use_hazard;
        stall_if      = mem_stall || ex_hold || load_use_hazard || halt_freeze;

        flush_id      = !mem_stall && (ex_redirect || halt_freeze);
        flush_ex      = !mem_stall && (ex_redirect || load_use_hazard || halt_freeze);
        flush_mem     = mem_stall;
        // Squash the instruction sitting in ID/EX when HALT commits (eliminates 1-insn shadow slot)
        kill_ex_stage = !mem_stall && halt_freeze;
    end

endmodule : hazard_unit

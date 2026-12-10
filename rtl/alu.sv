`timescale 1ns/1ps
// =============================================================================
// Module: alu
// Description: 32-bit scalar ALU, branch condition comparator, and 1-cycle
//              post-CIM activation / requantization unit (CIM.ACT).
// =============================================================================
module alu (
    input  logic [3:0]  alu_op,
    input  logic [31:0] op_a,
    input  logic [31:0] op_b,
    input  logic [2:0]  br_funct3,
    input  logic        is_cim_act,
    input  logic [2:0]  act_funct,
    output logic [31:0] result,
    output logic        br_taken
);
    import cim_isa_pkg::*;

    logic signed [31:0] s_a;
    logic signed [31:0] s_b;
    logic signed [31:0] shifted;
    logic signed [31:0] clamped;

    assign s_a = $signed(op_a);
    assign s_b = $signed(op_b);

    always @* begin
        shifted = s_a >>> op_b[4:0];
        clamped = s_a;

        if (is_cim_act) begin
            case (act_funct)
                ACT_RELU: begin
                    result = (s_a < 32'sd0) ? 32'd0 : op_a;
                end
                ACT_RELU_CLAMP: begin
                    if (s_a < 32'sd0)
                        result = 32'd0;
                    else if (s_a > s_b)
                        result = op_b;
                    else
                        result = op_a;
                end
                ACT_CLAMP_I8: begin
                    if (s_a > 32'sd127)
                        result = 32'd127;
                    else if (s_a < -32'sd128)
                        result = -32'sd128;
                    else
                        result = op_a;
                end
                ACT_REQUANT_I8: begin
                    clamped = shifted;
                    if (clamped > 32'sd127)
                        result = 32'd127;
                    else if (clamped < -32'sd128)
                        result = -32'sd128;
                    else
                        result = clamped;
                end
                ACT_PACK4: begin
                    result = {op_a[23:0], op_b[7:0]};
                end
                default: result = op_a;
            endcase
        end else begin
            case (alu_op)
                ALU_ADD:    result = op_a + op_b;
                ALU_SUB:    result = op_a - op_b;
                ALU_AND:    result = op_a & op_b;
                ALU_OR:     result = op_a | op_b;
                ALU_XOR:    result = op_a ^ op_b;
                ALU_SLT:    result = {31'd0, (s_a < s_b)};
                ALU_SLTU:   result = {31'd0, (op_a < op_b)};
                ALU_SLL:    result = op_a << op_b[4:0];
                ALU_SRL:    result = op_a >> op_b[4:0];
                ALU_SRA:    result = $unsigned(s_a >>> op_b[4:0]);
                ALU_PASS_B: result = op_b;
                default:    result = 32'd0;
            endcase
        end

        case (br_funct3)
            BR_EQ:   br_taken = (op_a == op_b);
            BR_NE:   br_taken = (op_a != op_b);
            BR_LT:   br_taken = (s_a < s_b);
            BR_GE:   br_taken = (s_a >= s_b);
            BR_LTU:  br_taken = (op_a < op_b);
            BR_GEU:  br_taken = (op_a >= op_b);
            default: br_taken = 1'b0;
        endcase
    end

endmodule : alu

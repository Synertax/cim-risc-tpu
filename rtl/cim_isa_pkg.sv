`timescale 1ns/1ps
// =============================================================================
// Package: cim_isa_pkg
// Description: ISA opcodes, funct3/funct7 encodings, ALU operations, CIM array
//              parameters, CSR addresses, and TPU SoC memory map constants.
// =============================================================================
package cim_isa_pkg;

    // -------------------------------------------------------------------------
    // 16x16 Charge-Domain CIM SRAM Array & Memory Sizes
    // -------------------------------------------------------------------------
    localparam int CIM_ROWS     = 16;
    localparam int CIM_COLS     = 16;
    localparam int CIM_SUBBANKS = 8;
    localparam int ACT_BITS     = 8;
    localparam int WGT_BITS     = 8;
    localparam int IMEM_WORDS = 1024;
    localparam int DMEM_WORDS = 1024;
    localparam int EXT_WORDS  = 4096;
    localparam int SPAD_WORDS = 256;

    // -------------------------------------------------------------------------
    // SoC Memory Map Prefixes
    // -------------------------------------------------------------------------
    localparam logic [31:0] BASE_DMEM     = 32'h0000_0000;
    localparam logic [31:0] BASE_EXT_MEM  = 32'h1000_0000;
    localparam logic [31:0] BASE_SPAD0    = 32'h2000_0000;
    localparam logic [31:0] BASE_SPAD1    = 32'h2000_1000;
    localparam logic [31:0] BASE_SPAD_I8  = 32'h2100_0000; // packed view of the scratchpads, write only (SFU, DMA)
    localparam logic [31:0] BASE_CIM_WGT  = 32'h3000_0000;
    localparam logic [31:0] BASE_CIM_ACT  = 32'h3000_1000;
    localparam logic [31:0] BASE_CIM_RES  = 32'h3000_2000; // results of the last product, read only (SFU port A, DMA)
    localparam logic [31:0] BASE_MMIO_DMA = 32'h4000_0000;
    localparam logic [31:0] BASE_MMIO_SFU = 32'h4000_0100;
    localparam logic [31:0] BASE_MMIO_SAR = 32'h4000_0200;

    // -------------------------------------------------------------------------
    // Major Opcodes (instr[6:0])
    // -------------------------------------------------------------------------
    localparam logic [6:0] OP_ALU    = 7'b0110011;
    localparam logic [6:0] OP_ALUI   = 7'b0010011;
    localparam logic [6:0] OP_LUI    = 7'b0110111;
    localparam logic [6:0] OP_AUIPC  = 7'b0010111;
    localparam logic [6:0] OP_LOAD   = 7'b0000011;
    localparam logic [6:0] OP_STORE  = 7'b0100011;
    localparam logic [6:0] OP_BRANCH = 7'b1100011;
    localparam logic [6:0] OP_JAL    = 7'b1101111;
    localparam logic [6:0] OP_JALR   = 7'b1100111;
    localparam logic [6:0] OP_SYS    = 7'b1110011;
    localparam logic [6:0] OP_FENCE  = 7'b0001111; // Memory order is always kept, so nothing to do
    localparam logic [6:0] OP_CIM    = 7'b0001011; // Custom-0 opcode space

    // -------------------------------------------------------------------------
    // Custom CIM Instruction Sub-opcodes (OP_CIM, instr[14:12])
    // -------------------------------------------------------------------------
    localparam logic [2:0] CIM_CFG   = 3'b000; // Configure ADC/shift/sign mode
    localparam logic [2:0] CIM_LDW   = 3'b001; // Load 4x int8 weights to row/grp
    localparam logic [2:0] CIM_LDA   = 3'b010; // Load 4x int8 activations to buf
    localparam logic [2:0] CIM_MAC   = 3'b011; // Trigger 16x16 charge-domain MAC
    localparam logic [2:0] CIM_RD    = 3'b100; // Read column accumulator
    localparam logic [2:0] CIM_ACT   = 3'b101; // 1-cycle EX vector/scalar act
    localparam logic [2:0] CIM_SYNC  = 3'b110; // Barrier until cim_busy == 0

    // -------------------------------------------------------------------------
    // CIM.ACT Function Encodings (instr[27:25])
    // -------------------------------------------------------------------------
    localparam logic [2:0] ACT_RELU       = 3'd0;
    localparam logic [2:0] ACT_RELU_CLAMP = 3'd1;
    localparam logic [2:0] ACT_CLAMP_I8   = 3'd2;
    localparam logic [2:0] ACT_REQUANT_I8 = 3'd3;
    localparam logic [2:0] ACT_PACK4      = 3'd4;

    // -------------------------------------------------------------------------
    // ALU Operations
    // -------------------------------------------------------------------------
    localparam logic [3:0] ALU_ADD    = 4'd0;
    localparam logic [3:0] ALU_SUB    = 4'd1;
    localparam logic [3:0] ALU_AND    = 4'd2;
    localparam logic [3:0] ALU_OR     = 4'd3;
    localparam logic [3:0] ALU_XOR    = 4'd4;
    localparam logic [3:0] ALU_SLT    = 4'd5;
    localparam logic [3:0] ALU_SLTU   = 4'd6;
    localparam logic [3:0] ALU_SLL    = 4'd7;
    localparam logic [3:0] ALU_SRL    = 4'd8;
    localparam logic [3:0] ALU_SRA    = 4'd9;
    localparam logic [3:0] ALU_PASS_B = 4'd10;

    // -------------------------------------------------------------------------
    // Branch Function Codes (instr[14:12])
    // -------------------------------------------------------------------------
    localparam logic [2:0] BR_EQ  = 3'b000;
    localparam logic [2:0] BR_NE  = 3'b001;
    localparam logic [2:0] BR_LT  = 3'b100;
    localparam logic [2:0] BR_GE  = 3'b101;
    localparam logic [2:0] BR_LTU = 3'b110;
    localparam logic [2:0] BR_GEU = 3'b111;

    // -------------------------------------------------------------------------
    // CSR Addresses (OP_SYS, funct3 != 0)
    // -------------------------------------------------------------------------
    localparam logic [11:0] CSR_CYCLE      = 12'hC00;
    localparam logic [11:0] CSR_INSTRET    = 12'hC02;
    localparam logic [11:0] CSR_CIM_STATUS = 12'hCC0;
    localparam logic [11:0] CSR_CIM_CFG    = 12'hCC1;
    localparam logic [11:0] CSR_CYCLEH     = 12'hC80;
    localparam logic [11:0] CSR_INSTRETH   = 12'hC82;
    // Machine mode: traps and interrupts
    localparam logic [11:0] CSR_MSTATUS    = 12'h300; // [3] MIE, [7] MPIE
    localparam logic [11:0] CSR_MISA       = 12'h301;
    localparam logic [11:0] CSR_MIE        = 12'h304; // Bits as in mip
    localparam logic [11:0] CSR_MTVEC      = 12'h305; // 0: a trap halts the CPU
    localparam logic [11:0] CSR_MSCRATCH   = 12'h340;
    localparam logic [11:0] CSR_MEPC       = 12'h341;
    localparam logic [11:0] CSR_MCAUSE     = 12'h342;
    localparam logic [11:0] CSR_MIP        = 12'h344; // [7] timer, [16] CIM, [17] DMA, [18] SFU finished
    localparam logic [11:0] CSR_MCYCLE     = 12'hB00;
    localparam logic [11:0] CSR_MCYCLEH    = 12'hB80;
    localparam logic [11:0] CSR_MINSTRET   = 12'hB02;
    localparam logic [11:0] CSR_MINSTRETH  = 12'hB82;

    // -------------------------------------------------------------------------
    // ADC Quantization Modes in cim_cfg[7:6]
    // -------------------------------------------------------------------------
    localparam logic [1:0] ADC_EXACT  = 2'b00;
    localparam logic [1:0] ADC_SAR10  = 2'b01;
    localparam logic [1:0] ADC_SAR8   = 2'b10;

endpackage : cim_isa_pkg

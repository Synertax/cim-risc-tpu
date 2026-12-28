`timescale 1ns/1ps
// =============================================================================
// Hardware result path: moves the results of a product without the CPU.
//
//   cim.mac                       the product starts
//   SFU RES_ADD                   A = result window, B = bias; waits for the product by itself
//   SFU GELU, or a DMA transfer   destination = packed view of a scratchpad: int8, ready to be activations
//
// Two address ranges, no registers:
//   0x3000_2000 + 4*c                            result window, read only
//   0x3100_2000 + 4*c                            the same for the in-memory block (cim_bit_ctrl)
//   0x2100_0000 + (shift << 16) + b*0x1000 + 4*i packed view of scratchpad b, write only
// =============================================================================

// =============================================================================
// Module: cim_result_window
// Description: The SFU (port A) and the DMA read the 16 column results like a
//              small memory: acc[c] >>> shift, 32 bits, not saturated. The
//              shift is cim_cfg[4:0] at the start of the product.
//              A read waits while a product is running, and for CIM.RD.
//              The SFU goes before the DMA. res_imc tells which of the two
//              arrays is read; the parent sends the request there.
// =============================================================================
module cim_result_window (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        sfu_re,
    input  logic [31:0] sfu_addr,
    output logic        sfu_hit,    // The SFU is reading the window
    output logic        sfu_gnt,
    input  logic        dma_re,
    input  logic [31:0] dma_addr,
    output logic        dma_hit,
    output logic        dma_gnt,

    // cim_sram_array
    output logic        res_req,
    output logic        res_imc,
    output logic [3:0]  res_col,
    input  logic        res_gnt,
    input  logic [31:0] res_data,

    // A reader takes a word only if all its reads of the cycle are granted. Otherwise it repeats them
    input  logic        sfu_all_gnt,
    input  logic        dma_all_gnt,
    output logic        res_taken,

    output logic [31:0] rd_data     // Valid in the cycle after the grant, like the data of an SRAM
);
    assign sfu_hit = sfu_re && ((sfu_addr[31:6] == 26'h0C0_0080) || (sfu_addr[31:6] == 26'h0C4_0080));
    assign dma_hit = dma_re && ((dma_addr[31:6] == 26'h0C0_0080) || (dma_addr[31:6] == 26'h0C4_0080));

    assign res_req = sfu_hit || dma_hit;
    assign res_imc = sfu_hit ? sfu_addr[24] : dma_addr[24];
    assign res_col = sfu_hit ? sfu_addr[5:2] : dma_addr[5:2];

    assign sfu_gnt = !sfu_hit || res_gnt;
    assign dma_gnt = !dma_hit || (res_gnt && !sfu_hit);

    assign res_taken = sfu_hit ? sfu_all_gnt : dma_all_gnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)       rd_data <= 32'd0;
        else if (res_gnt) rd_data <= res_data;
    end
endmodule : cim_result_window

// =============================================================================
// Module: spad_write_port
// Description: Scratchpad writes of one bus master (DMA or SFU): plain words, or
//              through the packed view. There, writing word i stores the byte
//              clamp(word >>> shift, -128, 127) in byte i of the scratchpad, the
//              same rule as CIM.ACT.REQUANT_I8. The shift is part of the address.
// =============================================================================
module spad_write_port (
    input  logic        we,
    input  logic [31:0] addr,
    input  logic [31:0] wdata,
    output logic        sp0_req,
    output logic        sp1_req,
    output logic [7:0]  sp_addr,
    output logic [31:0] sp_wdata,
    output logic [3:0]  sp_wmask
);
    logic               packed_view;
    logic signed [31:0] shifted;
    logic [7:0]         i8;

    // 0010_0001_000s_ssss_000b_iiii_iiii_ii00
    assign packed_view = (addr[31:21] == 11'h108) && (addr[15:13] == 3'd0);
    assign shifted     = $signed(wdata) >>> addr[20:16];
    always @* begin
        if (shifted > 32'sd127)       i8 = 8'h7F;
        else if (shifted < -32'sd128) i8 = 8'h80;
        else                          i8 = shifted[7:0];
    end

    assign sp0_req  = we && ((addr[31:12] == 20'h20000) || (packed_view && !addr[12]));
    assign sp1_req  = we && ((addr[31:12] == 20'h20001) || (packed_view &&  addr[12]));
    assign sp_addr  = packed_view ? addr[11:4] : addr[9:2];
    assign sp_wdata = packed_view ? {4{i8}}    : wdata;
    assign sp_wmask = packed_view ? (4'b0001 << addr[3:2]) : 4'b1111;
endmodule : spad_write_port

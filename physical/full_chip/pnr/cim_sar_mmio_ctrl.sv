`timescale 1ns/1ps
// =============================================================================
// Module: cim_sar_mmio_ctrl
// Description: Synthesizable MMIO control & status register block (0x4000_0200)
//              for physical-CIM tapeout builds (USE_PHYS_CIM_BANK=1), replacing
//              the behavioral SAR_ADC10 simulation abstract with real standard
//              cells so 100% of macros on cim_soc_top are hardened GDS blocks.
// =============================================================================
module cim_sar_mmio_ctrl (
    input  logic         clk,
    input  logic         rst_n,

    input  logic         phys_cim_busy,
    output logic         sar_enable,
    output logic         bitsliced_1b,
    output logic         wfs_enable,
    output logic         fast_eval_1cyc,
    output logic         quiet_eval_en,
    output logic         sar_all_eoc,
    output logic [511:0] sar_cal_flat,

    // MMIO interface (base 0x4000_0200, offset addr[7:0])
    input  logic         mmio_we,
    input  logic [7:0]   mmio_addr,
    input  logic [31:0]  mmio_wdata,
    output logic [31:0]  mmio_rdata
);
    logic       cal_enable;
    logic       inject_mismatch;
    logic [3:0] conv_cycles_cfg;
    logic [3:0] adc_bits_cfg;

    assign sar_all_eoc  = ~phys_cim_busy;
    assign sar_cal_flat = 512'd0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sar_enable      <= 1'b0;
            cal_enable      <= 1'b0;
            inject_mismatch <= 1'b0;
            bitsliced_1b    <= 1'b0;
            wfs_enable      <= 1'b0;
            fast_eval_1cyc  <= 1'b0;
            quiet_eval_en   <= 1'b0;
            conv_cycles_cfg <= 4'd4;
            adc_bits_cfg    <= 4'd10;
        end else if (mmio_we && (mmio_addr == 8'h00)) begin
            sar_enable      <= mmio_wdata[0];
            cal_enable      <= mmio_wdata[1];
            inject_mismatch <= mmio_wdata[2];
            bitsliced_1b    <= mmio_wdata[3];
            conv_cycles_cfg <= (mmio_wdata[7:4] == 4'd0) ? 4'd4 : mmio_wdata[7:4];
            adc_bits_cfg    <= (mmio_wdata[11:8] == 4'd0) ? 4'd10 : mmio_wdata[11:8];
            wfs_enable      <= mmio_wdata[12];
            fast_eval_1cyc  <= mmio_wdata[13];
            quiet_eval_en   <= mmio_wdata[14];
        end
    end

    always @* begin
        if (mmio_addr == 8'h00) begin
            mmio_rdata = {17'd0, quiet_eval_en, fast_eval_1cyc, wfs_enable, adc_bits_cfg, conv_cycles_cfg,
                          bitsliced_1b, inject_mismatch, cal_enable, sar_enable};
        end else if (mmio_addr == 8'h04) begin
            mmio_rdata = {15'd0, ~phys_cim_busy, {16{~phys_cim_busy}}};
        end else begin
            mmio_rdata = 32'd0;
        end
    end

endmodule : cim_sar_mmio_ctrl

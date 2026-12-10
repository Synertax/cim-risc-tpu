`timescale 1ns/1ps
// =============================================================================
// Module: sar_adc10_col_bank
// Description: Behavioral 16-column mixed-signal wrapper modeling the
//              asynchronous SAR ADC (6-bit, 8-bit, or 10-bit SAR_ADC10) per CIM
//              bitline, supporting both lumped 8-bit bitlines and uniform 1-bit
//              bit-sliced SRAM+1C bitlines with per-column offset/gain trims.
// =============================================================================
module sar_adc10_col_bank (
    input  logic                 clk,
    input  logic                 rst_n,

    // Handshake with CIM SRAM array
    input  logic                 sar_start,
    input  logic [16*32-1:0]     bl_charge_flat,
    output logic                 sar_enable,
    output logic                 bitsliced_1b,
    output logic                 wfs_enable,
    output logic                 fast_eval_1cyc,
    output logic                 quiet_eval_en,
    output logic [15:0]          sar_eoc,
    output logic                 sar_all_eoc,
    output logic [16*32-1:0]     sar_cal_flat,

    // MMIO interface (base 0x4000_0200, offset addr[7:0])
    input  logic                 mmio_we,
    input  logic [7:0]           mmio_addr,
    input  logic [31:0]          mmio_wdata,
    output logic [31:0]          mmio_rdata
);
    import cim_isa_pkg::*;

    // Control registers
    logic        cal_enable;
    logic        inject_mismatch;
    logic [3:0]  conv_cycles_cfg;
    logic [3:0]  adc_bits_cfg;

    // Effective ADC mid-scale & max-code based on adc_bits_cfg (0 -> 10b default;
    // 5b in bit-sliced mode uses unipolar [0..31] pMOS-only coding so both WFS [0..8] and full [0..16] never clip)
    logic signed [31:0] mid_code;
    logic signed [31:0] max_code;
    assign mid_code = (adc_bits_cfg == 4'd5) ? (bitsliced_1b ? 32'sd0 : 32'sd16) :
                      ((adc_bits_cfg == 4'd6) ? 32'sd32  :
                       ((adc_bits_cfg == 4'd8) ? 32'sd128 : 32'sd512));
    assign max_code = (adc_bits_cfg == 4'd5) ? 32'sd31  :
                      ((adc_bits_cfg == 4'd6) ? 32'sd63  :
                       ((adc_bits_cfg == 4'd8) ? 32'sd255 : 32'sd1023));

    // Per-column calibration trims and raw ADC outputs
    logic signed [15:0] cal_off    [0:CIM_COLS-1];
    logic        [15:0] cal_gain   [0:CIM_COLS-1];
    logic        [9:0]  raw_code   [0:CIM_COLS-1];
    logic        [4:0]  timer      [0:CIM_COLS-1];
    logic        [15:0] active_vec;
    logic signed [31:0] latched_bl [0:CIM_COLS-1];

    integer c;

    assign sar_all_eoc = (sar_eoc == 16'hFFFF);

    function automatic logic signed [31:0] col_offset_err(
        input int   col_id,
        input logic is_bitsliced
    );
        begin
            if (is_bitsliced) begin
                col_offset_err = (col_id[0] == 1'b1) ? -32'sd2 : 32'sd2;
            end else begin
                col_offset_err = (col_id[0] == 1'b1) ? -32'sd6 : 32'sd6;
            end
        end
    endfunction

    function automatic logic signed [31:0] col_gain_q8(input int col_id);
        begin
            case (col_id[1:0])
                2'd0:    col_gain_q8 = 32'sd268; // +4.7%
                2'd1:    col_gain_q8 = 32'sd244; // -4.7%
                2'd2:    col_gain_q8 = 32'sd264; // +3.1%
                2'd3:    col_gain_q8 = 32'sd248; // -3.1%
                default: col_gain_q8 = 32'sd256;
            endcase
        end
    endfunction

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
            sar_eoc         <= 16'h0000;
            for (c = 0; c < CIM_COLS; c = c + 1) begin
                cal_off[c]    <= 16'sd0;
                cal_gain[c]   <= 16'd256;
                raw_code[c]   <= 10'd512;
                timer[c]      <= 5'd0;
                active_vec[c] <= 1'b0;
                latched_bl[c] <= 32'sd0;
            end
        end else begin
            if (mmio_we) begin
                if (mmio_addr == 8'h00) begin
                    // Ignore CTRL reconfig while a SAR conversion is actively running
                    if (active_vec == 16'h0000) begin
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
                end else if (mmio_addr[7:6] == 2'b01) begin
                    cal_off[mmio_addr[5:2]] <= $signed(mmio_wdata[15:0]);
                end else if (mmio_addr[7:6] == 2'b10) begin
                    cal_gain[mmio_addr[5:2]] <= mmio_wdata[15:0];
                end
            end

            if (sar_start) begin
                sar_eoc <= 16'h0000;
                for (c = 0; c < CIM_COLS; c = c + 1) begin
                    active_vec[c] <= 1'b1;
                    latched_bl[c] <= $signed(bl_charge_flat[c*32 +: 32]);
                    timer[c]      <= {1'b0, conv_cycles_cfg} + (inject_mismatch ? {3'd0, c[1:0]} : 5'd0);
                end
            end else begin
                for (c = 0; c < CIM_COLS; c = c + 1) begin
                    if (active_vec[c]) begin
                        if (timer[c] > 5'd1) begin
                            timer[c] <= timer[c] - 5'd1;
                        end else begin
                            logic signed [31:0] ideal_q;
                            logic signed [31:0] analog_q;
                            logic signed [31:0] adc_c;
                            if (bitsliced_1b) begin
                                ideal_q = latched_bl[c];
                            end else if (adc_bits_cfg == 4'd5) begin
                                ideal_q = latched_bl[c] >>> 7;
                            end else if (adc_bits_cfg == 4'd6) begin
                                ideal_q = latched_bl[c] >>> 6;
                            end else if (adc_bits_cfg == 4'd8) begin
                                ideal_q = latched_bl[c] >>> 4;
                            end else begin
                                ideal_q = latched_bl[c] >>> 2;
                            end

                            if (inject_mismatch) begin
                                analog_q = ((ideal_q * col_gain_q8(c)) >>> 8) + col_offset_err(c, bitsliced_1b);
                            end else begin
                                analog_q = ideal_q;
                            end
                            adc_c = mid_code + analog_q;
                            if (adc_c > max_code)       raw_code[c] <= max_code[9:0];
                            else if (adc_c < 32'sd0)    raw_code[c] <= 10'd0;
                            else                        raw_code[c] <= adc_c[9:0];
                            active_vec[c] <= 1'b0;
                            sar_eoc[c]    <= 1'b1;
                        end
                    end
                end
            end
        end
    end

    // Per-column digital calibration & packed output generation
    genvar gc;
    generate
        for (gc = 0; gc < CIM_COLS; gc = gc + 1) begin : gen_cal
            logic signed [31:0] code_centered;
            logic signed [31:0] cal_scaled;
            logic signed [31:0] cal_rounded;
            logic signed [31:0] unscaled_val;
            assign code_centered = $signed({22'd0, raw_code[gc]}) - mid_code;
            assign cal_scaled    = cal_enable
                                   ? (((code_centered - $signed({{16{cal_off[gc][15]}}, cal_off[gc]})) *
                                       $signed({16'd0, cal_gain[gc]})) >>> 8)
                                   : code_centered;
            assign cal_rounded   = cal_enable
                                   ? (((code_centered - $signed({{16{cal_off[gc][15]}}, cal_off[gc]})) *
                                       $signed({16'd0, cal_gain[gc]}) + 32'sd128) >>> 8)
                                   : code_centered;
            assign unscaled_val  = (adc_bits_cfg == 4'd5) ? (cal_scaled <<< 7) :
                                   ((adc_bits_cfg == 4'd6) ? (cal_scaled <<< 6) :
                                    ((adc_bits_cfg == 4'd8) ? (cal_scaled <<< 4) : (cal_scaled <<< 2)));
            assign sar_cal_flat[gc*32 +: 32] = bitsliced_1b ? $unsigned(cal_rounded) : $unsigned(unscaled_val);
        end
    endgenerate

    // MMIO read mux (continuous reads for array elements)
    logic [3:0]        mmio_col;
    logic signed [15:0] rd_off_val;
    logic        [15:0] rd_gain_val;
    logic        [9:0]  rd_code_val;

    assign mmio_col    = mmio_addr[5:2];
    assign rd_off_val  = cal_off[mmio_col];
    assign rd_gain_val = cal_gain[mmio_col];
    assign rd_code_val = raw_code[mmio_col];

    always @* begin
        if (mmio_addr == 8'h00) begin
            mmio_rdata = {17'd0, quiet_eval_en, fast_eval_1cyc, wfs_enable, adc_bits_cfg, conv_cycles_cfg, bitsliced_1b, inject_mismatch, cal_enable, sar_enable};
        end else if (mmio_addr == 8'h04) begin
            mmio_rdata = {15'd0, sar_all_eoc, sar_eoc};
        end else if (mmio_addr[7:6] == 2'b01) begin
            mmio_rdata = {{16{rd_off_val[15]}}, rd_off_val};
        end else if (mmio_addr[7:6] == 2'b10) begin
            mmio_rdata = {16'd0, rd_gain_val};
        end else if (mmio_addr[7:6] == 2'b11) begin
            mmio_rdata = {22'd0, rd_code_val};
        end else begin
            mmio_rdata = 32'd0;
        end
    end

endmodule : sar_adc10_col_bank

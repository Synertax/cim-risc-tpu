`timescale 1ns/1ps
// =============================================================================
// Module: cim_soc_top_pnr
// Description: Tapeout-ready Full-Chip Structural Top for OpenROAD PnR
//              (2600 x 2400 um Sky130A die, 28.0 ns SoC clock).
//              ZERO blackbox abstracts — all 13 macros are real hardened GDS:
//                - 3 hardened digital macros (cim_risc_core, tpu_dma_2d, tpu_sfu)
//                - 6 real sky130A OpenRAM 1RW1R SRAM macros (IMEM0/1, DMEM0/1, SPAD0/1)
//                - 4 real committee-verified cim_bank_16x4 physical analog macros
//                  inside real synthesized cim_sram_array #(.USE_PHYS_CIM_BANK(1'b1))
//                - Real synthesized cim_sar_mmio_ctrl (0x4000_0200) & 5x 1RW1R arbiters
// =============================================================================
module cim_soc_top_pnr (
    input  logic        clk,
    input  logic        rst_n,

    // Off-chip / backing EXT_MEM synchronous 1RW1R interface
    output logic        ext_csb0,
    output logic        ext_web0,
    output logic [3:0]  ext_wmask0,
    output logic [11:0] ext_addr0,
    output logic [31:0] ext_din0,
    input  logic [31:0] ext_raw0,
    output logic        ext_csb1,
    output logic [11:0] ext_addr1,
    input  logic [31:0] ext_raw1,

    output logic        halted,
    output logic        cim_busy,
    output logic        cim_done,
    output logic        dma_busy,
    output logic        sfu_busy,
    output logic        active_bank
);
    localparam logic [2:0] SEL_NONE  = 3'd0;
    localparam logic [2:0] SEL_DMEM0 = 3'd1;
    localparam logic [2:0] SEL_DMEM1 = 3'd2;
    localparam logic [2:0] SEL_EXT   = 3'd3;
    localparam logic [2:0] SEL_SP0   = 3'd4;
    localparam logic [2:0] SEL_SP1   = 3'd5;
    localparam logic [2:0] SEL_MMIO  = 3'd6;
    localparam logic [2:0] SEL_CIM   = 3'd7;

    // Subsystem interconnect wires
    logic [31:0] imem_addr, imem_rdata;
    logic        cpu_re, cpu_we;
    logic [31:0] cpu_addr, cpu_wdata, cpu_rdata; logic [3:0] cpu_wmask;

    logic        cim_cmd_valid;
    logic [2:0]  cim_cmd_op, cim_cmd_bank;
    logic [3:0]  cim_cmd_row, cim_cmd_col;
    logic [1:0]  cim_cmd_grp;
    logic        cim_cmd_accum, cim_cmd_rd_quant;
    logic [31:0] cim_cmd_wdata, cim_cfg_out, cim_rd_data;

    logic        dma_mmio_we, dma_done, dma_rd_re, dma_wr_we;
    (* keep *) logic dma_rd_gnt;
    (* keep *) logic dma_wr_gnt;
    logic [31:0] dma_mmio_rdata, dma_rd_addr, dma_rd_data, dma_wr_addr, dma_wr_data;
    logic        cim_dma_valid;
    (* keep *) logic cim_dma_gnt;
    logic [2:0]  cim_dma_op;
    logic [3:0]  cim_dma_row;
    logic [1:0]  cim_dma_grp;
    logic [31:0] cim_dma_wdata;

    logic        sfu_mmio_we, sfu_done, sfu_rd_a_re, sfu_rd_b_re, sfu_wr_we;
    (* keep *) logic sfu_rd_gnt;
    (* keep *) logic sfu_wr_gnt;
    logic [31:0] sfu_mmio_rdata, sfu_rd_a_addr, sfu_rd_a_data, sfu_rd_b_addr, sfu_rd_b_data;
    logic [31:0] sfu_wr_addr, sfu_wr_data;

    logic        sar_mmio_we, sar_enable, sar_bitsliced_1b, sar_wfs_enable, sar_all_eoc, sar_start;
    logic        sar_quiet_eval_en, phys_eval_quiet;
    logic [2:0]  cim_active_bank;
    logic        cim_dma_stall;
    logic [31:0] sar_mmio_rdata;
    logic [511:0] bl_charge_flat, sar_cal_flat;

    // 2-FF asynchronous-assert, synchronous-deassert reset synchronizer + quiet-eval ICG
    (* keep *) logic rst_sync_meta;
    (* keep *) logic rst_sync_n;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rst_sync_meta <= 1'b0;
            rst_sync_n    <= 1'b0;
        end else begin
            rst_sync_meta <= 1'b1;
            rst_sync_n    <= rst_sync_meta;
        end
    end

    logic dig_clk_en, dig_clk;
    assign dig_clk_en    = !(sar_quiet_eval_en && phys_eval_quiet);
    assign cim_dma_stall = cim_busy && (dma_wr_addr[12] || (dma_wr_addr[10:8] == cim_active_bank));

    cim_icg_cell u_quiet_icg (
        .clk  (clk),
        .en   (dig_clk_en),
        .gclk (dig_clk)
    );

    // =========================================================================
    // OpenRAM IMEM (2 x 2KB sky130_sram_2kbyte_1rw1r_32x512_8)
    // =========================================================================
    // Boot loader: IMEM port 0 is unused today; stream the image in from EXT_MEM words 3072..4095
    logic        boot_busy, boot_v; logic [10:0] boot_ra; logic [9:0] boot_wa;
    logic        arb_ext_csb1; logic [11:0] arb_ext_addr1;
    always_ff @(posedge dig_clk or negedge rst_sync_n)
        if (!rst_sync_n) begin boot_busy <= 1'b1; boot_v <= 1'b0; boot_ra <= 11'd0; boot_wa <= 10'd0; end
        else if (boot_busy) begin
            boot_v  <= !boot_ra[10]; boot_wa <= boot_ra[9:0];
            if (!boot_ra[10]) boot_ra <= boot_ra + 11'd1; else if (!boot_v) boot_busy <= 1'b0;
        end
    logic core_rst_n;   // registered: async assert, sync release after the image is loaded
    always_ff @(posedge dig_clk or negedge rst_sync_n)
        if (!rst_sync_n) core_rst_n <= 1'b0; else core_rst_n <= !boot_busy;
    assign ext_csb1  = boot_busy ? boot_ra[10] : arb_ext_csb1;
    assign ext_addr1 = boot_busy ? {2'b11, boot_ra[9:0]} : arb_ext_addr1;
    logic [31:0] imem_b0_dout1, imem_b1_dout1;
    logic [31:0] imem_b0_dout0_nc, imem_b1_dout0_nc;
    logic        imem_bank_d1;

    sky130_sram_2kbyte_1rw1r_32x512_8 u_imem_b0 (
        .clk0(dig_clk), .csb0(!(boot_v && !boot_wa[9])), .web0(1'b0), .wmask0(4'hF), .addr0(boot_wa[8:0]), .din0(ext_raw1), .dout0(imem_b0_dout0_nc),
        .clk1(dig_clk), .csb1(boot_busy || imem_addr[11]), .addr1(imem_addr[10:2]), .dout1(imem_b0_dout1)
    );

    sky130_sram_2kbyte_1rw1r_32x512_8 u_imem_b1 (
        .clk0(dig_clk), .csb0(!(boot_v && boot_wa[9])), .web0(1'b0), .wmask0(4'hF), .addr0(boot_wa[8:0]), .din0(ext_raw1), .dout0(imem_b1_dout0_nc),
        .clk1(dig_clk), .csb1(boot_busy || !imem_addr[11]), .addr1(imem_addr[10:2]), .dout1(imem_b1_dout1)
    );

    always_ff @(posedge dig_clk or negedge rst_sync_n) begin
        if (!rst_sync_n) imem_bank_d1 <= 1'b0;
        else             imem_bank_d1 <= imem_addr[11];
    end

    assign imem_rdata = imem_bank_d1 ? imem_b1_dout1 : imem_b0_dout1;

    // =========================================================================
    // Per-Bank Decode (DMEM_B0, DMEM_B1, EXT_MEM, SPAD0, SPAD1)
    // =========================================================================
    logic cpu_wr_d0, cpu_wr_d1, cpu_wr_ext, cpu_wr_sp0, cpu_wr_sp1;
    logic dma_wr_d0, dma_wr_d1, dma_wr_ext, dma_wr_sp0, dma_wr_sp1;
    logic sfu_wr_d0, sfu_wr_d1, sfu_wr_ext, sfu_wr_sp0, sfu_wr_sp1;

    logic cpu_rd_d0,  cpu_rd_d1,  cpu_rd_ext,  cpu_rd_sp0,  cpu_rd_sp1,  cpu_rd_mmio;
    logic dma_rd_d0,  dma_rd_d1,  dma_rd_ext,  dma_rd_sp0,  dma_rd_sp1;
    logic sfua_rd_d0, sfua_rd_d1, sfua_rd_ext, sfua_rd_sp0, sfua_rd_sp1;
    logic sfub_rd_d0, sfub_rd_d1, sfub_rd_ext, sfub_rd_sp0, sfub_rd_sp1;

    assign cpu_wr_d0   = cpu_we && (cpu_addr[31:11] == 21'h000000);
    assign cpu_wr_d1   = cpu_we && (cpu_addr[31:11] == 21'h000001);
    assign cpu_wr_ext  = cpu_we && (cpu_addr[31:14] == 18'h04000);
    assign cpu_wr_sp0  = cpu_we && (cpu_addr[31:12] == 20'h20000);
    assign cpu_wr_sp1  = cpu_we && (cpu_addr[31:12] == 20'h20001);

    assign dma_wr_d0   = dma_wr_we && (dma_wr_addr[31:11] == 21'h000000);
    assign dma_wr_d1   = dma_wr_we && (dma_wr_addr[31:11] == 21'h000001);
    assign dma_wr_ext  = dma_wr_we && (dma_wr_addr[31:14] == 18'h04000);

    assign sfu_wr_d0   = sfu_wr_we && (sfu_wr_addr[31:11] == 21'h000000);
    assign sfu_wr_d1   = sfu_wr_we && (sfu_wr_addr[31:11] == 21'h000001);
    assign sfu_wr_ext  = sfu_wr_we && (sfu_wr_addr[31:14] == 18'h04000);

    // Hardware result path (hw_result_path.sv): packed writes to the scratchpads, and the results of the CIM array as a
    // read source for the SFU (port A) and the DMA
    logic [7:0]  dma_sp_addr, sfu_sp_addr;
    logic [31:0] dma_sp_wdata, sfu_sp_wdata;
    logic [3:0]  dma_sp_wmask, sfu_sp_wmask;
    spad_write_port u_dma_sp_wr (
        .we(dma_wr_we), .addr(dma_wr_addr), .wdata(dma_wr_data),
        .sp0_req(dma_wr_sp0), .sp1_req(dma_wr_sp1), .sp_addr(dma_sp_addr), .sp_wdata(dma_sp_wdata), .sp_wmask(dma_sp_wmask)
    );
    spad_write_port u_sfu_sp_wr (
        .we(sfu_wr_we), .addr(sfu_wr_addr), .wdata(sfu_wr_data),
        .sp0_req(sfu_wr_sp0), .sp1_req(sfu_wr_sp1), .sp_addr(sfu_sp_addr), .sp_wdata(sfu_sp_wdata), .sp_wmask(sfu_sp_wmask)
    );

    logic        sfua_rd_cim, dma_rd_cim, cim_sfu_rg, cim_dma_rg;
    logic        cim_res_req, cim_res_gnt;
    logic [3:0]  cim_res_col;
    logic [31:0] cim_res_data, cim_win_data;
    logic        win_req, win_imc, imc_res_req, imc_res_gnt;
    logic [31:0] imc_res_data;
    assign cim_res_req = win_req && !win_imc;
    assign imc_res_req = win_req &&  win_imc;
    cim_result_window u_cim_window (
        .clk(dig_clk), .rst_n(rst_sync_n),
        .sfu_re(sfu_rd_a_re), .sfu_addr(sfu_rd_a_addr), .sfu_hit(sfua_rd_cim), .sfu_gnt(cim_sfu_rg),
        .dma_re(dma_rd_re), .dma_addr(dma_rd_addr), .dma_hit(dma_rd_cim), .dma_gnt(cim_dma_rg),
        .res_req(win_req), .res_imc(win_imc), .res_col(cim_res_col), .res_gnt(win_imc ? imc_res_gnt : cim_res_gnt), .res_data(win_imc ? imc_res_data : cim_res_data),
        .rd_data(cim_win_data)
    );

    assign cpu_rd_d0   = cpu_re && (cpu_addr[31:11] == 21'h000000);
    assign cpu_rd_d1   = cpu_re && (cpu_addr[31:11] == 21'h000001);
    assign cpu_rd_ext  = cpu_re && (cpu_addr[31:14] == 18'h04000);
    assign cpu_rd_sp0  = cpu_re && (cpu_addr[31:12] == 20'h20000);
    assign cpu_rd_sp1  = cpu_re && (cpu_addr[31:12] == 20'h20001);
    assign cpu_rd_mmio = cpu_re && (cpu_addr[31:12] == 20'h40000);

    assign dma_rd_d0   = dma_rd_re && (dma_rd_addr[31:11] == 21'h000000);
    assign dma_rd_d1   = dma_rd_re && (dma_rd_addr[31:11] == 21'h000001);
    assign dma_rd_ext  = dma_rd_re && (dma_rd_addr[31:14] == 18'h04000);
    assign dma_rd_sp0  = dma_rd_re && (dma_rd_addr[31:12] == 20'h20000);
    assign dma_rd_sp1  = dma_rd_re && (dma_rd_addr[31:12] == 20'h20001);

    assign sfua_rd_d0  = sfu_rd_a_re && (sfu_rd_a_addr[31:11] == 21'h000000);
    assign sfua_rd_d1  = sfu_rd_a_re && (sfu_rd_a_addr[31:11] == 21'h000001);
    assign sfua_rd_ext = sfu_rd_a_re && (sfu_rd_a_addr[31:14] == 18'h04000);
    assign sfua_rd_sp0 = sfu_rd_a_re && (sfu_rd_a_addr[31:12] == 20'h20000);
    assign sfua_rd_sp1 = sfu_rd_a_re && (sfu_rd_a_addr[31:12] == 20'h20001);

    assign sfub_rd_d0  = sfu_rd_b_re && (sfu_rd_b_addr[31:11] == 21'h000000);
    assign sfub_rd_d1  = sfu_rd_b_re && (sfu_rd_b_addr[31:11] == 21'h000001);
    assign sfub_rd_ext = sfu_rd_b_re && (sfu_rd_b_addr[31:14] == 18'h04000);
    assign sfub_rd_sp0 = sfu_rd_b_re && (sfu_rd_b_addr[31:12] == 20'h20000);
    assign sfub_rd_sp1 = sfu_rd_b_re && (sfu_rd_b_addr[31:12] == 20'h20001);

    // =========================================================================
    // OpenRAM DMEM_B0, DMEM_B1, SPAD0, SPAD1 + EXT_MEM 1RW1R Arbiters
    // =========================================================================
    logic        d0_csb0, d0_web0, d0_csb1;
    logic [3:0]  d0_wmask0;
    logic [8:0]  d0_addr0, d0_addr1;
    logic [31:0] d0_din0, d0_raw0, d0_raw1, d0_dout0, d0_dout1;
    logic        d0_dma_wg, d0_sfu_wg, d0_dma_rg, d0_dma_p0, d0_sfua_rg, d0_sfua_p0, d0_sfub_rg, d0_sfub_p0;

    sram_bank_arb_1rw1r #(.AW(9)) u_arb_dmem_b0 (
        .clk(dig_clk), .rst_n(rst_sync_n),
        .cpu_wr_req(cpu_wr_d0), .cpu_wr_addr(cpu_addr[10:2]), .cpu_wr_data(cpu_wdata), .cpu_wr_mask(cpu_wmask),
        .dma_wr_req(dma_wr_d0), .dma_wr_addr(dma_wr_addr[10:2]), .dma_wr_data(dma_wr_data), .dma_wr_gnt(d0_dma_wg),
        .sfu_wr_req(sfu_wr_d0), .sfu_wr_addr(sfu_wr_addr[10:2]), .sfu_wr_data(sfu_wr_data), .sfu_wr_gnt(d0_sfu_wg),
        .cpu_rd_req(cpu_rd_d0), .cpu_rd_addr(cpu_addr[10:2]),
        .dma_rd_req(dma_rd_d0), .dma_rd_addr(dma_rd_addr[10:2]), .dma_rd_gnt(d0_dma_rg), .dma_rd_p0(d0_dma_p0),
        .sfu_rda_req(sfua_rd_d0), .sfu_rda_addr(sfu_rd_a_addr[10:2]), .sfu_rda_gnt(d0_sfua_rg), .sfu_rda_p0(d0_sfua_p0),
        .sfu_rdb_req(sfub_rd_d0), .sfu_rdb_addr(sfu_rd_b_addr[10:2]), .sfu_rdb_gnt(d0_sfub_rg), .sfu_rdb_p0(d0_sfub_p0),
        .csb0(d0_csb0), .web0(d0_web0), .wmask0(d0_wmask0), .addr0(d0_addr0), .din0(d0_din0), .raw_dout0(d0_raw0),
        .csb1(d0_csb1), .addr1(d0_addr1), .raw_dout1(d0_raw1),
        .dout0(d0_dout0), .dout1(d0_dout1)
    );
    sky130_sram_2kbyte_1rw1r_32x512_8 u_dmem_b0 (
        .clk0(dig_clk), .csb0(d0_csb0), .web0(d0_web0), .wmask0(d0_wmask0), .addr0(d0_addr0), .din0(d0_din0), .dout0(d0_raw0),
        .clk1(dig_clk), .csb1(d0_csb1), .addr1(d0_addr1), .dout1(d0_raw1)
    );

    logic        d1_csb0, d1_web0, d1_csb1;
    logic [3:0]  d1_wmask0;
    logic [8:0]  d1_addr0, d1_addr1;
    logic [31:0] d1_din0, d1_raw0, d1_raw1, d1_dout0, d1_dout1;
    logic        d1_dma_wg, d1_sfu_wg, d1_dma_rg, d1_dma_p0, d1_sfua_rg, d1_sfua_p0, d1_sfub_rg, d1_sfub_p0;

    sram_bank_arb_1rw1r #(.AW(9)) u_arb_dmem_b1 (
        .clk(dig_clk), .rst_n(rst_sync_n),
        .cpu_wr_req(cpu_wr_d1), .cpu_wr_addr(cpu_addr[10:2]), .cpu_wr_data(cpu_wdata), .cpu_wr_mask(cpu_wmask),
        .dma_wr_req(dma_wr_d1), .dma_wr_addr(dma_wr_addr[10:2]), .dma_wr_data(dma_wr_data), .dma_wr_gnt(d1_dma_wg),
        .sfu_wr_req(sfu_wr_d1), .sfu_wr_addr(sfu_wr_addr[10:2]), .sfu_wr_data(sfu_wr_data), .sfu_wr_gnt(d1_sfu_wg),
        .cpu_rd_req(cpu_rd_d1), .cpu_rd_addr(cpu_addr[10:2]),
        .dma_rd_req(dma_rd_d1), .dma_rd_addr(dma_rd_addr[10:2]), .dma_rd_gnt(d1_dma_rg), .dma_rd_p0(d1_dma_p0),
        .sfu_rda_req(sfua_rd_d1), .sfu_rda_addr(sfu_rd_a_addr[10:2]), .sfu_rda_gnt(d1_sfua_rg), .sfu_rda_p0(d1_sfua_p0),
        .sfu_rdb_req(sfub_rd_d1), .sfu_rdb_addr(sfu_rd_b_addr[10:2]), .sfu_rdb_gnt(d1_sfub_rg), .sfu_rdb_p0(d1_sfub_p0),
        .csb0(d1_csb0), .web0(d1_web0), .wmask0(d1_wmask0), .addr0(d1_addr0), .din0(d1_din0), .raw_dout0(d1_raw0),
        .csb1(d1_csb1), .addr1(d1_addr1), .raw_dout1(d1_raw1),
        .dout0(d1_dout0), .dout1(d1_dout1)
    );
    sky130_sram_2kbyte_1rw1r_32x512_8 u_dmem_b1 (
        .clk0(dig_clk), .csb0(d1_csb0), .web0(d1_web0), .wmask0(d1_wmask0), .addr0(d1_addr0), .din0(d1_din0), .dout0(d1_raw0),
        .clk1(dig_clk), .csb1(d1_csb1), .addr1(d1_addr1), .dout1(d1_raw1)
    );

    logic        sp0_csb0, sp0_web0, sp0_csb1;
    logic [3:0]  sp0_wmask0;
    logic [7:0]  sp0_addr0, sp0_addr1;
    logic [31:0] sp0_din0, sp0_raw0, sp0_raw1, sp0_dout0, sp0_dout1;
    logic        sp0_dma_wg, sp0_sfu_wg, sp0_dma_rg, sp0_dma_p0, sp0_sfua_rg, sp0_sfua_p0, sp0_sfub_rg, sp0_sfub_p0;

    sram_bank_arb_1rw1r #(.AW(8), .BYTE_WR(1'b1)) u_arb_spad0 (
        .clk(dig_clk), .rst_n(rst_sync_n),
        .cpu_wr_req(cpu_wr_sp0), .cpu_wr_addr(cpu_addr[9:2]), .cpu_wr_data(cpu_wdata), .cpu_wr_mask(cpu_wmask),
        .dma_wr_req(dma_wr_sp0), .dma_wr_addr(dma_sp_addr), .dma_wr_data(dma_sp_wdata), .dma_wr_mask(dma_sp_wmask), .dma_wr_gnt(sp0_dma_wg),
        .sfu_wr_req(sfu_wr_sp0), .sfu_wr_addr(sfu_sp_addr), .sfu_wr_data(sfu_sp_wdata), .sfu_wr_mask(sfu_sp_wmask), .sfu_wr_gnt(sp0_sfu_wg),
        .cpu_rd_req(cpu_rd_sp0), .cpu_rd_addr(cpu_addr[9:2]),
        .dma_rd_req(dma_rd_sp0), .dma_rd_addr(dma_rd_addr[9:2]), .dma_rd_gnt(sp0_dma_rg), .dma_rd_p0(sp0_dma_p0),
        .sfu_rda_req(sfua_rd_sp0), .sfu_rda_addr(sfu_rd_a_addr[9:2]), .sfu_rda_gnt(sp0_sfua_rg), .sfu_rda_p0(sp0_sfua_p0),
        .sfu_rdb_req(sfub_rd_sp0), .sfu_rdb_addr(sfu_rd_b_addr[9:2]), .sfu_rdb_gnt(sp0_sfub_rg), .sfu_rdb_p0(sp0_sfub_p0),
        .csb0(sp0_csb0), .web0(sp0_web0), .wmask0(sp0_wmask0), .addr0(sp0_addr0), .din0(sp0_din0), .raw_dout0(sp0_raw0),
        .csb1(sp0_csb1), .addr1(sp0_addr1), .raw_dout1(sp0_raw1),
        .dout0(sp0_dout0), .dout1(sp0_dout1)
    );
    sky130_sram_1kbyte_1rw1r_32x256_8 u_spad0 (
        .clk0(dig_clk), .csb0(sp0_csb0), .web0(sp0_web0), .wmask0(sp0_wmask0), .addr0(sp0_addr0), .din0(sp0_din0), .dout0(sp0_raw0),
        .clk1(dig_clk), .csb1(sp0_csb1), .addr1(sp0_addr1), .dout1(sp0_raw1)
    );

    logic        sp1_csb0, sp1_web0, sp1_csb1;
    logic [3:0]  sp1_wmask0;
    logic [7:0]  sp1_addr0, sp1_addr1;
    logic [31:0] sp1_din0, sp1_raw0, sp1_raw1, sp1_dout0, sp1_dout1;
    logic        sp1_dma_wg, sp1_sfu_wg, sp1_dma_rg, sp1_dma_p0, sp1_sfua_rg, sp1_sfua_p0, sp1_sfub_rg, sp1_sfub_p0;

    sram_bank_arb_1rw1r #(.AW(8), .BYTE_WR(1'b1)) u_arb_spad1 (
        .clk(dig_clk), .rst_n(rst_sync_n),
        .cpu_wr_req(cpu_wr_sp1), .cpu_wr_addr(cpu_addr[9:2]), .cpu_wr_data(cpu_wdata), .cpu_wr_mask(cpu_wmask),
        .dma_wr_req(dma_wr_sp1), .dma_wr_addr(dma_sp_addr), .dma_wr_data(dma_sp_wdata), .dma_wr_mask(dma_sp_wmask), .dma_wr_gnt(sp1_dma_wg),
        .sfu_wr_req(sfu_wr_sp1), .sfu_wr_addr(sfu_sp_addr), .sfu_wr_data(sfu_sp_wdata), .sfu_wr_mask(sfu_sp_wmask), .sfu_wr_gnt(sp1_sfu_wg),
        .cpu_rd_req(cpu_rd_sp1), .cpu_rd_addr(cpu_addr[9:2]),
        .dma_rd_req(dma_rd_sp1), .dma_rd_addr(dma_rd_addr[9:2]), .dma_rd_gnt(sp1_dma_rg), .dma_rd_p0(sp1_dma_p0),
        .sfu_rda_req(sfua_rd_sp1), .sfu_rda_addr(sfu_rd_a_addr[9:2]), .sfu_rda_gnt(sp1_sfua_rg), .sfu_rda_p0(sp1_sfua_p0),
        .sfu_rdb_req(sfub_rd_sp1), .sfu_rdb_addr(sfu_rd_b_addr[9:2]), .sfu_rdb_gnt(sp1_sfub_rg), .sfu_rdb_p0(sp1_sfub_p0),
        .csb0(sp1_csb0), .web0(sp1_web0), .wmask0(sp1_wmask0), .addr0(sp1_addr0), .din0(sp1_din0), .raw_dout0(sp1_raw0),
        .csb1(sp1_csb1), .addr1(sp1_addr1), .raw_dout1(sp1_raw1),
        .dout0(sp1_dout0), .dout1(sp1_dout1)
    );
    sky130_sram_1kbyte_1rw1r_32x256_8 u_spad1 (
        .clk0(dig_clk), .csb0(sp1_csb0), .web0(sp1_web0), .wmask0(sp1_wmask0), .addr0(sp1_addr0), .din0(sp1_din0), .dout0(sp1_raw0),
        .clk1(dig_clk), .csb1(sp1_csb1), .addr1(sp1_addr1), .dout1(sp1_raw1)
    );

    logic [31:0] ext_dout0, ext_dout1;
    logic        ext_dma_wg, ext_sfu_wg, ext_dma_rg, ext_dma_p0, ext_sfua_rg, ext_sfua_p0, ext_sfub_rg, ext_sfub_p0;

    sram_bank_arb_1rw1r #(.AW(12)) u_arb_ext (
        .clk(dig_clk), .rst_n(rst_sync_n),
        .cpu_wr_req(cpu_wr_ext), .cpu_wr_addr(cpu_addr[13:2]), .cpu_wr_data(cpu_wdata), .cpu_wr_mask(cpu_wmask),
        .dma_wr_req(dma_wr_ext), .dma_wr_addr(dma_wr_addr[13:2]), .dma_wr_data(dma_wr_data), .dma_wr_gnt(ext_dma_wg),
        .sfu_wr_req(sfu_wr_ext), .sfu_wr_addr(sfu_wr_addr[13:2]), .sfu_wr_data(sfu_wr_data), .sfu_wr_gnt(ext_sfu_wg),
        .cpu_rd_req(cpu_rd_ext), .cpu_rd_addr(cpu_addr[13:2]),
        .dma_rd_req(dma_rd_ext), .dma_rd_addr(dma_rd_addr[13:2]), .dma_rd_gnt(ext_dma_rg), .dma_rd_p0(ext_dma_p0),
        .sfu_rda_req(sfua_rd_ext), .sfu_rda_addr(sfu_rd_a_addr[13:2]), .sfu_rda_gnt(ext_sfua_rg), .sfu_rda_p0(ext_sfua_p0),
        .sfu_rdb_req(sfub_rd_ext), .sfu_rdb_addr(sfu_rd_b_addr[13:2]), .sfu_rdb_gnt(ext_sfub_rg), .sfu_rdb_p0(ext_sfub_p0),
        .csb0(ext_csb0), .web0(ext_web0), .wmask0(ext_wmask0), .addr0(ext_addr0), .din0(ext_din0), .raw_dout0(ext_raw0),
        .csb1(arb_ext_csb1), .addr1(arb_ext_addr1), .raw_dout1(ext_raw1),
        .dout0(ext_dout0), .dout1(ext_dout1)
    );

    // =========================================================================
    // Combined Grants & Registered Read-Return Muxes
    // =========================================================================
    // In-memory block (cim_bit_ctrl): the DMA writes its weights and activations at 0x3100_0000
    logic        dma_wr_imc, imc_wr_gnt, imc_mmio_we, imc_done;
    logic [31:0] imc_mmio_rdata;
    assign dma_wr_imc = dma_wr_we && (dma_wr_addr[31:13] == 19'h18800);

    assign dma_wr_gnt = d0_dma_wg && d1_dma_wg && ext_dma_wg && sp0_dma_wg && sp1_dma_wg && (!dma_wr_imc || imc_wr_gnt);
    assign sfu_wr_gnt = d0_sfu_wg && d1_sfu_wg && ext_sfu_wg && sp0_sfu_wg && sp1_sfu_wg;
    assign dma_rd_gnt = d0_dma_rg && d1_dma_rg && ext_dma_rg && sp0_dma_rg && sp1_dma_rg && cim_dma_rg;
    assign sfu_rd_gnt = (d0_sfua_rg && d1_sfua_rg && ext_sfua_rg && sp0_sfua_rg && sp1_sfua_rg && cim_sfu_rg) &&
                        (d0_sfub_rg && d1_sfub_rg && ext_sfub_rg && sp0_sfub_rg && sp1_sfub_rg);

    // Physical 4x cim_bank_16x4 MMIO status (base 0x4000_0300)
    logic        phys_mmio_we;
    logic        tim_mmio_we, timer_irq;
    logic [31:0] tim_mmio_rdata;
    logic [15:0] phys_timeout_sticky;
    logic        phys_cim_busy;
    logic        adc_mode_err;

    logic [31:0] cpu_mmio_rdata_comb, cpu_mmio_rdata_d1;
    always @* begin
        if (cpu_addr[11:8] == 4'h0)      cpu_mmio_rdata_comb = dma_mmio_rdata;
        else if (cpu_addr[11:8] == 4'h1) cpu_mmio_rdata_comb = sfu_mmio_rdata;
        else if (cpu_addr[11:8] == 4'h2) cpu_mmio_rdata_comb = sar_mmio_rdata;
        else if (cpu_addr[11:8] == 4'h3) cpu_mmio_rdata_comb = {13'd0, adc_mode_err, 1'b1, phys_cim_busy, phys_timeout_sticky};
        else if (cpu_addr[11:8] == 4'h4) cpu_mmio_rdata_comb = tim_mmio_rdata;
        else if (cpu_addr[11:8] == 4'h5) cpu_mmio_rdata_comb = imc_mmio_rdata;
        else                             cpu_mmio_rdata_comb = 32'd0;
    end

    logic [2:0] cpu_rd_sel_d1, dma_rd_sel_d1, sfua_rd_sel_d1, sfub_rd_sel_d1;
    logic       dma_rd_p0_d1, sfua_rd_p0_d1, sfub_rd_p0_d1;

    always_ff @(posedge dig_clk or negedge rst_sync_n) begin
        if (!rst_sync_n) begin
            cpu_rd_sel_d1     <= SEL_NONE;
            cpu_mmio_rdata_d1 <= 32'd0;
            dma_rd_sel_d1     <= SEL_NONE;
            dma_rd_p0_d1      <= 1'b0;
            sfua_rd_sel_d1    <= SEL_NONE;
            sfua_rd_p0_d1     <= 1'b0;
            sfub_rd_sel_d1    <= SEL_NONE;
            sfub_rd_p0_d1     <= 1'b0;
        end else begin
            if (cpu_rd_d0)        cpu_rd_sel_d1 <= SEL_DMEM0;
            else if (cpu_rd_d1)   cpu_rd_sel_d1 <= SEL_DMEM1;
            else if (cpu_rd_ext)  cpu_rd_sel_d1 <= SEL_EXT;
            else if (cpu_rd_sp0)  cpu_rd_sel_d1 <= SEL_SP0;
            else if (cpu_rd_sp1)  cpu_rd_sel_d1 <= SEL_SP1;
            else if (cpu_rd_mmio) cpu_rd_sel_d1 <= SEL_MMIO;
            else                  cpu_rd_sel_d1 <= SEL_NONE;

            if (cpu_rd_mmio) cpu_mmio_rdata_d1 <= cpu_mmio_rdata_comb;

            if (dma_rd_re && dma_rd_gnt) begin
                if (dma_rd_d0)       begin dma_rd_sel_d1 <= SEL_DMEM0; dma_rd_p0_d1 <= d0_dma_p0;  end
                else if (dma_rd_d1)  begin dma_rd_sel_d1 <= SEL_DMEM1; dma_rd_p0_d1 <= d1_dma_p0;  end
                else if (dma_rd_ext) begin dma_rd_sel_d1 <= SEL_EXT;   dma_rd_p0_d1 <= ext_dma_p0; end
                else if (dma_rd_sp0) begin dma_rd_sel_d1 <= SEL_SP0;   dma_rd_p0_d1 <= sp0_dma_p0; end
                else if (dma_rd_sp1) begin dma_rd_sel_d1 <= SEL_SP1;   dma_rd_p0_d1 <= sp1_dma_p0; end
                else if (dma_rd_cim) begin dma_rd_sel_d1 <= SEL_CIM;   dma_rd_p0_d1 <= 1'b0;       end
                else                 begin dma_rd_sel_d1 <= SEL_NONE;  dma_rd_p0_d1 <= 1'b0;       end
            end else begin
                dma_rd_sel_d1 <= SEL_NONE;
            end

            if (sfu_rd_a_re && sfu_rd_gnt) begin
                if (sfua_rd_d0)       begin sfua_rd_sel_d1 <= SEL_DMEM0; sfua_rd_p0_d1 <= d0_sfua_p0;  end
                else if (sfua_rd_d1)  begin sfua_rd_sel_d1 <= SEL_DMEM1; sfua_rd_p0_d1 <= d1_sfua_p0;  end
                else if (sfua_rd_ext) begin sfua_rd_sel_d1 <= SEL_EXT;   sfua_rd_p0_d1 <= ext_sfua_p0; end
                else if (sfua_rd_sp0) begin sfua_rd_sel_d1 <= SEL_SP0;   sfua_rd_p0_d1 <= sp0_sfua_p0; end
                else if (sfua_rd_sp1) begin sfua_rd_sel_d1 <= SEL_SP1;   sfua_rd_p0_d1 <= sp1_sfua_p0; end
                else if (sfua_rd_cim) begin sfua_rd_sel_d1 <= SEL_CIM;   sfua_rd_p0_d1 <= 1'b0;        end
                else                  begin sfua_rd_sel_d1 <= SEL_NONE;  sfua_rd_p0_d1 <= 1'b0;        end
            end else begin
                sfua_rd_sel_d1 <= SEL_NONE;
            end

            if (sfu_rd_b_re && sfu_rd_gnt) begin
                if (sfub_rd_d0)       begin sfub_rd_sel_d1 <= SEL_DMEM0; sfub_rd_p0_d1 <= d0_sfub_p0;  end
                else if (sfub_rd_d1)  begin sfub_rd_sel_d1 <= SEL_DMEM1; sfub_rd_p0_d1 <= d1_sfub_p0;  end
                else if (sfub_rd_ext) begin sfub_rd_sel_d1 <= SEL_EXT;   sfub_rd_p0_d1 <= ext_sfub_p0; end
                else if (sfub_rd_sp0) begin sfub_rd_sel_d1 <= SEL_SP0;   sfub_rd_p0_d1 <= sp0_sfub_p0; end
                else if (sfub_rd_sp1) begin sfub_rd_sel_d1 <= SEL_SP1;   sfub_rd_p0_d1 <= sp1_sfub_p0; end
                else                  begin sfub_rd_sel_d1 <= SEL_NONE;  sfub_rd_p0_d1 <= 1'b0;        end
            end else begin
                sfub_rd_sel_d1 <= SEL_NONE;
            end
        end
    end

    always @* begin
        case (cpu_rd_sel_d1)
            SEL_DMEM0: cpu_rdata = d0_dout1;
            SEL_DMEM1: cpu_rdata = d1_dout1;
            SEL_EXT:   cpu_rdata = ext_dout1;
            SEL_SP0:   cpu_rdata = sp0_dout1;
            SEL_SP1:   cpu_rdata = sp1_dout1;
            SEL_MMIO:  cpu_rdata = cpu_mmio_rdata_d1;
            default:   cpu_rdata = 32'd0;
        endcase

        case (dma_rd_sel_d1)
            SEL_DMEM0: dma_rd_data = dma_rd_p0_d1 ? d0_dout0  : d0_dout1;
            SEL_DMEM1: dma_rd_data = dma_rd_p0_d1 ? d1_dout0  : d1_dout1;
            SEL_EXT:   dma_rd_data = dma_rd_p0_d1 ? ext_dout0 : ext_dout1;
            SEL_SP0:   dma_rd_data = dma_rd_p0_d1 ? sp0_dout0 : sp0_dout1;
            SEL_SP1:   dma_rd_data = dma_rd_p0_d1 ? sp1_dout0 : sp1_dout1;
            SEL_CIM:   dma_rd_data = cim_win_data;
            default:   dma_rd_data = 32'd0;
        endcase

        case (sfua_rd_sel_d1)
            SEL_DMEM0: sfu_rd_a_data = sfua_rd_p0_d1 ? d0_dout0  : d0_dout1;
            SEL_DMEM1: sfu_rd_a_data = sfua_rd_p0_d1 ? d1_dout0  : d1_dout1;
            SEL_EXT:   sfu_rd_a_data = sfua_rd_p0_d1 ? ext_dout0 : ext_dout1;
            SEL_SP0:   sfu_rd_a_data = sfua_rd_p0_d1 ? sp0_dout0 : sp0_dout1;
            SEL_SP1:   sfu_rd_a_data = sfua_rd_p0_d1 ? sp1_dout0 : sp1_dout1;
            SEL_CIM:   sfu_rd_a_data = cim_win_data;
            default:   sfu_rd_a_data = 32'd0;
        endcase

        case (sfub_rd_sel_d1)
            SEL_DMEM0: sfu_rd_b_data = sfub_rd_p0_d1 ? d0_dout0  : d0_dout1;
            SEL_DMEM1: sfu_rd_b_data = sfub_rd_p0_d1 ? d1_dout0  : d1_dout1;
            SEL_EXT:   sfu_rd_b_data = sfub_rd_p0_d1 ? ext_dout0 : ext_dout1;
            SEL_SP0:   sfu_rd_b_data = sfub_rd_p0_d1 ? sp0_dout0 : sp0_dout1;
            SEL_SP1:   sfu_rd_b_data = sfub_rd_p0_d1 ? sp1_dout0 : sp1_dout1;
            default:   sfu_rd_b_data = 32'd0;
        endcase
    end

    assign dma_mmio_we  = cpu_we && (cpu_wmask == 4'hF) && (cpu_addr[31:8] == 24'h400000);
    assign sfu_mmio_we  = cpu_we && (cpu_wmask == 4'hF) && (cpu_addr[31:8] == 24'h400001);
    assign sar_mmio_we  = cpu_we && (cpu_wmask == 4'hF) && (cpu_addr[31:8] == 24'h400002) && dig_clk_en;
    assign phys_mmio_we = cpu_we && (cpu_wmask == 4'hF) && (cpu_addr[31:8] == 24'h400003) && dig_clk_en;
    assign tim_mmio_we  = cpu_we && (cpu_wmask == 4'hF) && (cpu_addr[31:8] == 24'h400004);
    assign imc_mmio_we  = cpu_we && (cpu_wmask == 4'hF) && (cpu_addr[31:8] == 24'h400005);

    cpu_timer u_timer (
        .clk(dig_clk), .rst_n(rst_sync_n),
        .mmio_we(tim_mmio_we), .mmio_addr(cpu_addr[3:0]), .mmio_wdata(cpu_wdata), .mmio_rdata(tim_mmio_rdata),
        .irq(timer_irq)
    );

    // =========================================================================
    // Hardened Digital Macros & Real Synthesized CIM/MMIO Subsystems
    // =========================================================================
    cim_risc_core u_core (
        .clk              (dig_clk),
        .rst_n            (core_rst_n),
        .dmem_wmask       (cpu_wmask),
        .imem_addr        (imem_addr),
        .imem_rdata       (imem_rdata),
        .dmem_re          (cpu_re),
        .dmem_we          (cpu_we),
        .dmem_addr        (cpu_addr),
        .dmem_wdata       (cpu_wdata),
        .dmem_rdata       (cpu_rdata),
        .cim_cmd_valid    (cim_cmd_valid),
        .cim_cmd_op       (cim_cmd_op),
        .cim_cmd_bank     (cim_cmd_bank),
        .cim_cmd_row      (cim_cmd_row),
        .cim_cmd_grp      (cim_cmd_grp),
        .cim_cmd_col      (cim_cmd_col),
        .cim_cmd_accum    (cim_cmd_accum),
        .cim_cmd_rd_quant (cim_cmd_rd_quant),
        .cim_cmd_wdata    (cim_cmd_wdata),
        .cim_cfg_out      (cim_cfg_out),
        .cim_busy         (cim_busy),
        .cim_done         (cim_done || imc_done),
        .cim_rd_data      (cim_rd_data),
        .timer_irq        (timer_irq),
        .dma_busy         (dma_busy),
        .sfu_busy         (sfu_busy),
        .halted           (halted)
    );

    cim_sram_array #(.USE_PHYS_CIM_BANK(1'b1)) u_cim_array (
        .clk                  (clk),
        .rst_n                (rst_sync_n),
        .cmd_valid            (cim_cmd_valid),
        .cmd_op               (cim_cmd_op),
        .cmd_bank             (cim_cmd_bank),
        .cmd_row              (cim_cmd_row),
        .cmd_grp              (cim_cmd_grp),
        .cmd_col              (cim_cmd_col),
        .cmd_accum            (cim_cmd_accum),
        .cmd_rd_quant         (cim_cmd_rd_quant),
        .cmd_wdata            (cim_cmd_wdata),
        .cfg_reg              (cim_cfg_out),
        .dma_cmd_valid        (cim_dma_valid),
        .dma_cmd_op           (cim_dma_op),
        .dma_cmd_bank         (dma_wr_addr[10:8]),
        .dma_cmd_row          (cim_dma_row),
        .dma_cmd_grp          (cim_dma_grp),
        .dma_cmd_wdata        (cim_dma_wdata),
        .dma_cmd_gnt          (cim_dma_gnt),
        .sar_enable           (sar_enable),
        .bitsliced_1b         (sar_bitsliced_1b),
        .wfs_enable           (sar_wfs_enable),
        .sar_all_eoc          (sar_all_eoc),
        .sar_cal_flat         (sar_cal_flat),
        .sar_start            (sar_start),
        .bl_charge_flat       (bl_charge_flat),
        .phys_timeout_clr     (phys_mmio_we),
        .phys_timeout_clr_mask(cpu_wdata[15:0]),
        .quiet_eval_en        (sar_quiet_eval_en),
        .phys_timeout_sticky  (phys_timeout_sticky),
        .phys_cim_busy        (phys_cim_busy),
        .cim_active_bank      (cim_active_bank),
        .phys_eval_quiet      (phys_eval_quiet),
        .cim_busy             (cim_busy),
        .cim_done             (cim_done),
        .rd_data              (cim_rd_data),
        .res_req              (cim_res_req),
        .res_col              (cim_res_col),
        .res_gnt              (cim_res_gnt),
        .res_data             (cim_res_data)
    );

    // In-memory block: 128 x 128 cells with their own ADCs, and its controller
    logic         imc_pre, imc_ph, imc_upd, imc_wle, imc_we, imc_wst;
    logic [15:0]  imc_tg0, imc_tg1;
    logic [127:0] imc_td, imc_eoc;
    logic [1023:0] imc_q;
    logic [31:0]  imc_din;
    logic [3:0]   imc_le;
    logic [6:0]   imc_wa;
    logic [1:0]   imc_wsel;
    cim_bit_ctrl u_imc_ctrl (
        .clk        (dig_clk),
        .rst_n      (rst_sync_n),
        .mmio_we    (imc_mmio_we),
        .mmio_addr  (cpu_addr[7:0]),
        .mmio_wdata (cpu_wdata),
        .mmio_rdata (imc_mmio_rdata),
        .done       (imc_done),
        .wr_req     (dma_wr_imc),
        .wr_addr    (dma_wr_addr[12:0]),
        .wr_data    (dma_wr_data),
        .wr_gnt     (imc_wr_gnt),
        .res_req    (imc_res_req),
        .res_col    (cim_res_col),
        .res_gnt    (imc_res_gnt),
        .res_data   (imc_res_data),
        .m_pre(imc_pre), .m_ph(imc_ph), .m_tg0(imc_tg0), .m_tg1(imc_tg1), .m_td(imc_td), .m_q(imc_q), .m_eoc(imc_eoc),
        .m_din(imc_din), .m_le(imc_le), .m_upd(imc_upd), .m_wa(imc_wa), .m_wle(imc_wle), .m_we(imc_we), .m_wst(imc_wst), .m_wsel(imc_wsel)
    );
    cim_bit_macro u_imc (
        .PRE({16{imc_pre}}), .PH({16{imc_ph}}), .TG0(imc_tg0), .TG1(imc_tg1), .TD(imc_td), .Q(imc_q), .EOC(imc_eoc),
        .DIN(imc_din), .LE(imc_le), .UPD(imc_upd), .WA(imc_wa), .WLE(imc_wle), .WE(imc_we), .WST(imc_wst), .WSEL(imc_wsel)
    );

    tpu_dma_2d u_dma (
        .clk              (dig_clk),
        .rst_n            (rst_sync_n),
        .mmio_we          (dma_mmio_we),
        .mmio_addr        (cpu_addr[5:0]),
        .mmio_wdata       (cpu_wdata),
        .mmio_rdata       (dma_mmio_rdata),
        .dma_busy         (dma_busy),
        .dma_done         (dma_done),
        .active_bank      (active_bank),
        .mem_rd_re        (dma_rd_re),
        .mem_rd_addr      (dma_rd_addr),
        .mem_rd_data      (dma_rd_data),
        .mem_rd_gnt       (dma_rd_gnt),
        .mem_wr_we        (dma_wr_we),
        .mem_wr_addr      (dma_wr_addr),
        .mem_wr_data      (dma_wr_data),
        .mem_wr_gnt       (dma_wr_gnt),
        .cim_dma_valid    (cim_dma_valid),
        .cim_dma_op       (cim_dma_op),
        .cim_dma_row      (cim_dma_row),
        .cim_dma_grp      (cim_dma_grp),
        .cim_dma_wdata    (cim_dma_wdata),
        .cim_dma_gnt      (cim_dma_gnt),
        .cim_busy         (cim_dma_stall)
    );

    tpu_sfu u_sfu (
        .clk              (dig_clk),
        .rst_n            (rst_sync_n),
        .mmio_we          (sfu_mmio_we),
        .mmio_addr        (cpu_addr[5:0]),
        .mmio_wdata       (cpu_wdata),
        .mmio_rdata       (sfu_mmio_rdata),
        .sfu_busy         (sfu_busy),
        .sfu_done         (sfu_done),
        .rd_a_re          (sfu_rd_a_re),
        .rd_a_addr        (sfu_rd_a_addr),
        .rd_a_data        (sfu_rd_a_data),
        .rd_b_re          (sfu_rd_b_re),
        .rd_b_addr        (sfu_rd_b_addr),
        .rd_b_data        (sfu_rd_b_data),
        .rd_gnt           (sfu_rd_gnt),
        .wr_we            (sfu_wr_we),
        .wr_addr          (sfu_wr_addr),
        .wr_data          (sfu_wr_data),
        .wr_gnt           (sfu_wr_gnt)
    );

    // Real synthesized MMIO control register block (0x4000_0200, zero blackbox abstracts!)
    cim_sar_mmio_ctrl u_sar_ctrl (
        .clk            (clk),
        .rst_n          (rst_sync_n),
        .phys_cim_busy  (phys_cim_busy),
        .sar_enable     (sar_enable),
        .bitsliced_1b   (sar_bitsliced_1b),
        .wfs_enable     (sar_wfs_enable),
        .quiet_eval_en  (sar_quiet_eval_en),
        .adc_mode_err   (adc_mode_err),
        .adc_mode_err_clr(phys_mmio_we && cpu_wdata[18]),
        .sar_all_eoc    (sar_all_eoc),
        .sar_cal_flat   (sar_cal_flat),
        .mmio_we        (sar_mmio_we),
        .mmio_addr      (cpu_addr[7:0]),
        .mmio_wdata     (cpu_wdata),
        .mmio_rdata     (sar_mmio_rdata)
    );
endmodule

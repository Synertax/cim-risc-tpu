`timescale 1ns/1ps
// =============================================================================
// Testbench: tb_power_gls_v2
// Description: The heaviest load the chip can keep up, run on the routed netlist.
//              Records every net of the chip top in a VCD file, and 04c_ir_em.tcl
//              takes the supply current from it.
//
// Load: Exact digital products of dense random INT8 data, one after the other,
//       over four weight banks, each added to the one before. Meanwhile the DMA
//       copies external memory to scratchpad 1, and the vector unit runs GELU
//       from scratchpad 0 to data memory.
//       The file covers 16 products. The test fails if one of the three units
//       pauses in that time, or if a pin of the chip is unknown.
// =============================================================================
module tb_power_gls_v2;
    localparam logic [31:0] BASE_EXT_MEM  = 32'h1000_0000;
    localparam logic [31:0] BASE_SPAD0    = 32'h2000_0000;
    localparam logic [31:0] BASE_SPAD1    = 32'h2000_1000;
    localparam logic [31:0] BASE_CIM_WGT  = 32'h3000_0000;
    localparam logic [31:0] BASE_MMIO_DMA = 32'h4000_0000;
    localparam logic [31:0] BASE_MMIO_SFU = 32'h4000_0100;
    localparam logic [31:0] BASE_MMIO_SAR = 32'h4000_0200;

    localparam int BOOT_BASE = 3072; // the chip copies its program from here after reset (word address)
    localparam int BANKS     = 4;    // weight banks used
    localparam int LEAD      = 8;    // products before the window
    localparam int WINDOW    = 16;   // products in the window

    logic        clk, rst_n;
    logic        ext_csb0, ext_web0, ext_csb1;
    logic [3:0]  ext_wmask0;
    logic [11:0] ext_addr0, ext_addr1;
    logic [31:0] ext_din0, ext_raw0, ext_raw1;
    logic        halted, cim_busy, cim_done, dma_busy, sfu_busy, active_bank;

    cim_soc_top_pnr u_dut (
        .clk(clk), .rst_n(rst_n),
        .ext_csb0(ext_csb0), .ext_web0(ext_web0), .ext_wmask0(ext_wmask0), .ext_addr0(ext_addr0), .ext_din0(ext_din0), .ext_raw0(ext_raw0),
        .ext_csb1(ext_csb1), .ext_addr1(ext_addr1), .ext_raw1(ext_raw1),
        .halted(halted), .cim_busy(cim_busy), .cim_done(cim_done), .dma_busy(dma_busy), .sfu_busy(sfu_busy), .active_bank(active_bank)
    );
    defparam u_dut.u_imem_b0.VERBOSE = 0;
    defparam u_dut.u_imem_b1.VERBOSE = 0;
    defparam u_dut.u_dmem_b0.VERBOSE = 0;
    defparam u_dut.u_dmem_b1.VERBOSE = 0;
    defparam u_dut.u_spad0.VERBOSE   = 0;
    defparam u_dut.u_spad1.VERBOSE   = 0;

`ifdef SDF_FILE
    initial begin
        $sdf_annotate(`SDF_FILE, u_dut);
        $sdf_annotate(`SDF_CORE, u_dut.u_core);
        $sdf_annotate(`SDF_DMA, u_dut.u_dma);
        $sdf_annotate(`SDF_SFU, u_dut.u_sfu);
    end
`endif

    initial clk = 1'b0;
    always #14 clk = ~clk; // 28.0 ns

    // External synchronous memory
    logic [31:0] ext_mem [0:4095];
    always @(posedge clk) begin
        if (!ext_csb0) ext_raw0 <= #3.0 ext_mem[ext_addr0];
        if (!ext_csb1) ext_raw1 <= #3.0 ext_mem[ext_addr1];
    end

    // --- Program ---
    integer pc_w;
    task automatic emit(input logic [31:0] insn);
        ext_mem[BOOT_BASE + pc_w] = insn;
        pc_w = pc_w + 1;
    endtask
    task automatic li(input logic [4:0] rd, input logic [31:0] val);
        logic [31:0] hi;
        hi = val[11] ? (val + 32'h0000_1000) : val;
        emit({hi[31:12], rd, 7'b0110111});
        emit({val[11:0], rd, 3'b000, rd, 7'b0010011});
    endtask
    task automatic store(input logic [4:0] rs2, input logic [4:0] rs1, input logic [11:0] imm);
        emit({imm[11:5], rs2, rs1, 3'b010, imm[4:0], 7'b0100011});
    endtask
    task automatic li_store(input logic [31:0] val, input logic [4:0] rs1, input logic [11:0] imm);
        li(5'd5, val);
        store(5'd5, rs1, imm);
    endtask

    task automatic build_program();
        integer i;
        pc_w = 0;
        li(5'd1, BASE_MMIO_DMA);
        li(5'd2, BASE_MMIO_SFU);
        li(5'd3, BASE_MMIO_SAR);
        li(5'd6, 32'd1);
        store(5'd0, 5'd3, 12'h000);                                 // exact digital products
        li_store(BASE_EXT_MEM, 5'd1, 12'h000);                      // DMA: weights
        li_store(BASE_CIM_WGT, 5'd1, 12'h004);
        li_store((16 * BANKS) << 16 | 4, 5'd1, 12'h008);            // rows x words
        li_store(32'd16, 5'd1, 12'h00C);
        li_store(32'd16, 5'd1, 12'h010);
        store(5'd6, 5'd1, 12'h014);
        emit({12'h014, 5'd1, 3'b010, 5'd7, 7'b0000011});            // wait: lw x7, 0x14(x1)
        emit({12'h001, 5'd7, 3'b111, 5'd7, 7'b0010011});            //       andi x7, x7, 1
        emit(32'hFE03_9CE3);                                        //       bne x7, x0, -8
        for (i = 0; i < 4; i = i + 1) begin                         // activations
            li(5'd5, $random);
            emit({7'd0, 5'd5, 5'd0, 3'b010, i[4:0], 7'b0001011});
        end
        emit(32'h0000_000B);                                        // cim.cfg: INT8 x INT8
        li_store(BASE_EXT_MEM + 32'h1000, 5'd1, 12'h000);           // DMA: 250 words, 3 cycles each
        li_store(BASE_SPAD1, 5'd1, 12'h004);
        li_store(32'h0001_00FA, 5'd1, 12'h008);
        store(5'd6, 5'd1, 12'h014);
        li_store(BASE_SPAD0, 5'd2, 12'h000);                        // vector unit: 250 values, 9 cycles each
        li_store(32'd0, 5'd2, 12'h008);
        li_store(32'd250, 5'd2, 12'h00C);
        li_store(32'h0001_0000, 5'd2, 12'h010);
        store(5'd6, 5'd2, 12'h014);
        for (i = 0; i < LEAD + WINDOW + 2; i = i + 1)               // cim.mac: bank, add to the last result
            emit({8'd0, 1'b0, i[1:0], (i != 0), 5'd0, 3'b011, 5'd0, 7'b0001011});
        emit(32'h0000_0073);                                        // halt
    endtask

    integer i, n_done, n_cyc, n_cim, n_dma, n_sfu, n_x, wait_cyc;

    initial begin
        rst_n    = 1'b0;
        ext_raw0 = 32'd0;
        ext_raw1 = 32'd0;
        for (i = 0; i < 4096; i = i + 1) ext_mem[i] = (i < BOOT_BASE) ? $random : 32'h0000_0013;
        for (i = 0; i < 512; i = i + 1) begin
            u_dut.u_dmem_b0.mem[i] = $random;
            u_dut.u_dmem_b1.mem[i] = $random;
        end
        for (i = 0; i < 256; i = i + 1) begin
            u_dut.u_spad0.mem[i] = $signed($random) >>> 12;         // GELU inputs of a few units (Q16)
            u_dut.u_spad1.mem[i] = $random;
        end
        build_program();
        repeat (5) @(posedge clk);
        #3 rst_n = 1'b1;

        n_done = 0; n_cyc = 0; n_cim = 0; n_dma = 0; n_sfu = 0; n_x = 0; wait_cyc = 0;
        while (n_done < LEAD && wait_cyc < 5000) begin
            @(posedge clk);
            wait_cyc = wait_cyc + 1;
            if (cim_done === 1'b1) n_done = n_done + 1;
        end
        if (n_done < LEAD) begin
            $display("POWER_LOAD FAILED: no products after %0d cycles", wait_cyc);
            $finish(1);
        end

        $dumpfile(`VCD_FILE);
        $dumpvars(1, u_dut);
        while (n_done < LEAD + WINDOW && n_cyc < 1000) begin
            @(posedge clk);
            n_cyc = n_cyc + 1;
            if (cim_done === 1'b1) n_done = n_done + 1;
            if (cim_busy === 1'b1) n_cim  = n_cim + 1;
            if (dma_busy === 1'b1) n_dma  = n_dma + 1;
            if (sfu_busy === 1'b1) n_sfu  = n_sfu + 1;
            if (^{halted, cim_busy, cim_done, dma_busy, sfu_busy, active_bank, ext_csb0, ext_web0, ext_csb1} === 1'bx) n_x = n_x + 1;
        end
        $dumpflush;
        $display("POWER_LOAD window: %0d products in %0d cycles, array busy %0d, DMA busy %0d, vector unit busy %0d, unknown pins %0d",
                 n_done - LEAD, n_cyc, n_cim, n_dma, n_sfu, n_x);
        if (n_done == LEAD + WINDOW && n_cim * 10 >= n_cyc * 9 && n_dma == n_cyc && n_sfu == n_cyc && n_x == 0)
            $display("POWER_LOAD PASSED");
        else begin
            $display("POWER_LOAD FAILED");
            $finish(1);
        end
        $finish;
    end
endmodule

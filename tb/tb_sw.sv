`timescale 1ns/1ps
// =============================================================================
// Runs a compiled C program (sw/build.sh) until it halts, and checks what main()
// returned: 0 means passed. With -DCHIP_TOP the program runs on the chip top,
// which copies it from the external memory first.
// +IMEM=<file> +EXT=<file> choose the program, so one compiled testbench runs all.
// +FAULT=late, offset or stuck breaks the in-memory block. Then main() has to
// return 0 all the same, and report the fault as its last number (test_wide.c).
// =============================================================================
module tb_sw;
    parameter IMEM = "sim/sw/test_arith_imem.hex", EXT = "sim/sw/test_arith_ext.hex";
    parameter int LIMIT = 250000;
    string imem_file = IMEM, ext_file = EXT, fault = "", reported = "";
    logic clk = 0, rst_n = 0, halted;
    always #14 clk = ~clk;
`ifdef CHIP_TOP
    logic        csb0, web0, csb1;
    logic [3:0]  wmask0;
    logic [11:0] addr0, addr1;
    logic [31:0] din0, raw0, raw1;
    logic [31:0] ext [0:4095];
    cim_soc_top_pnr u_dut (.clk(clk), .rst_n(rst_n), .ext_csb0(csb0), .ext_web0(web0), .ext_wmask0(wmask0), .ext_addr0(addr0), .ext_din0(din0),
        .ext_raw0(raw0), .ext_csb1(csb1), .ext_addr1(addr1), .ext_raw1(raw1), .halted(halted),
        .cim_busy(), .cim_done(), .dma_busy(), .sfu_busy(), .active_bank());
    initial begin void'($value$plusargs("EXT=%s", ext_file)); $readmemh(ext_file, ext); end
    defparam u_dut.u_imem_b0.VERBOSE = 0, u_dut.u_imem_b1.VERBOSE = 0, u_dut.u_dmem_b0.VERBOSE = 0, u_dut.u_dmem_b1.VERBOSE = 0,
             u_dut.u_spad0.VERBOSE = 0, u_dut.u_spad1.VERBOSE = 0;
    integer b;
    always @(posedge clk) begin
        if (!csb0 && !web0) for (b = 0; b < 4; b = b + 1) if (wmask0[b]) ext[addr0][8*b +: 8] <= din0[8*b +: 8];
        if (!csb0 && web0) raw0 <= #1 ext[addr0];
        if (!csb1) raw1 <= #1 ext[addr1];
    end
`else
    cim_soc_top u_dut (.clk(clk), .rst_n(rst_n), .halted(halted), .cim_busy(), .cim_done(), .dma_busy(), .sfu_busy(), .active_bank());
    logic [31:0] imem [0:1023];
    integer b;
    initial begin
        void'($value$plusargs("IMEM=%s", imem_file));
        void'($value$plusargs("EXT=%s", ext_file));
        $readmemh(imem_file, imem);
        #1 $readmemh(ext_file, u_dut.ext_mem);           // after the memories were cleared
        for (b = 0; b < 512; b = b + 1) begin u_dut.u_imem_b0.mem[b] = imem[b]; u_dut.u_imem_b1.mem[b] = imem[512 + b]; end
    end
`endif
    // The comparators of the in-memory block have random offsets and a little noise: programs have to calibrate it
    defparam u_dut.u_imc.OFF_SIG = 0.86, u_dut.u_imc.NOISE = 0.05;
    // Faults: one ADC that never says it is ready, a comparator with an offset of 12 counts, an ADC that always gives 32
    int want = 0;
    initial begin
        void'($value$plusargs("FAULT=%s", fault));
        #2;
        if (fault == "late")   begin want = (16 << 16) | 16'hFFFF; force u_dut.u_imc_ctrl.m_eoc = ~(128'd1 << 50); end
        if (fault == "offset") begin want = 1 << 4; u_dut.u_imc.off[37] = 12.0; end
        if (fault == "stuck")  begin want = 1 << 11; forever begin @(posedge u_dut.u_imc.EOC[0]); #0.1 u_dut.u_imc.Q[8 * 90 +: 8] = 8'h80; end end
    end
    always @(u_dut.u_dmem_b0.mem[2]) if (rst_n && (^u_dut.u_dmem_b0.mem[2]) !== 1'bx && u_dut.u_dmem_b0.mem[2] != 0) reported = {reported, $sformatf(" %0d", u_dut.u_dmem_b0.mem[2])};
    integer n = 0;
    bit ok;
    initial begin
        repeat (4) @(negedge clk); rst_n = 1;
        while (halted !== 1'b1 && n < LIMIT) begin @(negedge clk); n = n + 1; end
        repeat (5) @(negedge clk);
        ok = 0;
        if (u_dut.u_imc.errors != 0) $display("TB_SW FAILED %s: %0d wrong pulses at the in-memory block", ext_file, u_dut.u_imc.errors);
        else if (halted !== 1'b1) $display("TB_SW FAILED %s: still running after %0d cycles, pc 0x%08x", ext_file, n, u_dut.u_core.id_ex_pc);
        else if (u_dut.u_dmem_b0.mem[1] !== 32'h600D0001) $display("TB_SW FAILED %s: halted by a trap at 0x%08x", ext_file, u_dut.u_core.id_ex_pc);
        else if (u_dut.u_dmem_b0.mem[0] !== 32'd0) $display("TB_SW FAILED %s: main returned %0d", ext_file, u_dut.u_dmem_b0.mem[0]);
        else if (fault != "" && u_dut.u_dmem_b0.mem[2] !== want) $display("TB_SW FAILED %s: fault %s not found, reported%s", ext_file, fault, reported);
        else if (reported == "") begin ok = 1; $display("TB_SW PASSED %s: %0d cycles", ext_file, n); end
        else begin ok = 1; $display("TB_SW PASSED %s: %0d cycles, the program reported%s", ext_file, n, reported); end
        if (!ok) $fatal(1);
        $finish;
    end
endmodule

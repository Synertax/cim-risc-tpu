`timescale 1ns/1ps
// Runs programs/test_result_rules.s (sim/prog_rules.hex) and checks what it left in DMEM
module tb_result_rules;
    logic clk = 0, rst_n = 0, halted;
    always #14 clk = ~clk;
    cim_soc_top #(.INIT_HEX("sim/prog_rules.hex")) u_dut (.clk(clk), .rst_n(rst_n), .halted(halted),
        .cim_busy(), .cim_done(), .dma_busy(), .sfu_busy(), .active_bank());
    integer i, errors = 0;
    logic [31:0] want [0:9];
    initial begin
        want[0] = 125; want[1] = 250; want[2] = 375; want[3] = 500; want[8] = 16; want[9] = 5;
        repeat (4) @(negedge clk); rst_n = 1;
        i = 0; while (!halted && i < 5000) begin @(negedge clk); i = i + 1; end
        if (!halted) begin errors = 1; $display("ERROR: program did not finish"); end
        repeat (5) @(negedge clk);
        for (i = 0; i < 10; i = i + 1) if ((i < 4 || i > 7) && u_dut.u_dmem_b0.mem[64+i] !== want[i]) begin
            errors = errors + 1; $display("ERROR: DMEM 0x%03x is %0d, expected %0d", 256 + 4*i, u_dut.u_dmem_b0.mem[64+i], want[i]);
        end
        if (errors == 0) $display("RESULT_RULES PASSED"); else begin $display("RESULT_RULES FAILED: %0d errors", errors); $fatal(1); end
        $finish;
    end
endmodule

`timescale 1ns/1ps
// =============================================================================
// Formal Verification Wrapper: hazard_unit_formal
// Proves combinational invariants on hazard_unit AND sequential core invariants
// (IF/ID hold on stall, halted stickiness) using SymbiYosys (sby).
// =============================================================================
module hazard_unit_formal (
    input  logic       clk,
    input  logic       rst_n,

    // Inputs to hazard_unit
    input  logic [4:0] id_ex_rs1,
    input  logic [4:0] id_ex_rs2,
    input  logic       id_ex_valid,
    input  logic       ex_mem_valid,
    input  logic       ex_mem_reg_we,
    input  logic [4:0] ex_mem_rd,
    input  logic       ex_mem_is_load,
    input  logic       ex_mem_is_cim_rd,
    input  logic       mem_wb_valid,
    input  logic       mem_wb_reg_we,
    input  logic [4:0] mem_wb_rd,
    input  logic [4:0] id_rs1,
    input  logic [4:0] id_rs2,
    input  logic       id_uses_rs1,
    input  logic       id_uses_rs2,
    input  logic [4:0] id_ex_rd,
    input  logic       id_ex_is_load,
    input  logic       id_ex_is_cim_rd,
    input  logic       ex_redirect,
    input  logic       ex_wait,
    input  logic       ex_mem_is_cim_array_op,
    input  logic       ex_mem_is_halt,
    input  logic       cim_busy,
    input  logic       dmem_stall,
    input  logic       halted,

    // Inputs to core sequential check
    input  logic [31:0] imem_rdata,
    input  logic [31:0] dmem_rdata,
    input  logic        core_cim_busy,
    input  logic        core_cim_done,
    input  logic [31:0] core_cim_rd_data,
    input  logic        timer_irq,
    input  logic        dma_busy,
    input  logic        sfu_busy
);
    logic [1:0] fwd_a, fwd_b;
    logic       stall_if, stall_id, stall_ex, stall_mem;
    logic       flush_id, flush_ex, flush_mem;
    logic       kill_ex_stage;

    hazard_unit u_dut (
        .id_ex_rs1              (id_ex_rs1),
        .id_ex_rs2              (id_ex_rs2),
        .id_ex_valid            (id_ex_valid),
        .ex_mem_valid           (ex_mem_valid),
        .ex_mem_reg_we          (ex_mem_reg_we),
        .ex_mem_rd              (ex_mem_rd),
        .ex_mem_is_load         (ex_mem_is_load),
        .ex_mem_is_cim_rd       (ex_mem_is_cim_rd),
        .mem_wb_valid           (mem_wb_valid),
        .mem_wb_reg_we          (mem_wb_reg_we),
        .mem_wb_rd              (mem_wb_rd),
        .id_rs1                 (id_rs1),
        .id_rs2                 (id_rs2),
        .id_uses_rs1            (id_uses_rs1),
        .id_uses_rs2            (id_uses_rs2),
        .id_ex_rd               (id_ex_rd),
        .id_ex_is_load          (id_ex_is_load),
        .id_ex_is_cim_rd        (id_ex_is_cim_rd),
        .ex_redirect            (ex_redirect),
        .ex_wait                (ex_wait),
        .ex_mem_is_cim_array_op (ex_mem_is_cim_array_op),
        .ex_mem_is_halt         (ex_mem_is_halt),
        .cim_busy               (cim_busy),
        .dmem_stall             (dmem_stall),
        .halted                 (halted),
        .fwd_a                  (fwd_a),
        .fwd_b                  (fwd_b),
        .stall_if               (stall_if),
        .stall_id               (stall_id),
        .stall_ex               (stall_ex),
        .stall_mem              (stall_mem),
        .flush_id               (flush_id),
        .flush_ex               (flush_ex),
        .flush_mem              (flush_mem),
        .kill_ex_stage          (kill_ex_stage)
    );

    // Core instance to prove sequential pipeline properties (IF/ID hold, sticky halted, sync DMEM)
    logic [31:0] imem_addr, dmem_addr, dmem_wdata;
    logic        dmem_re, dmem_we, cim_cmd_valid, cim_cmd_accum, cim_cmd_rd_quant, core_halted;
    logic [2:0]  cim_cmd_op;
    logic [2:0]  cim_cmd_bank;
    logic [3:0]  cim_cmd_row, cim_cmd_col;
    logic [1:0]  cim_cmd_grp;
    logic [31:0] cim_cmd_wdata, cim_cfg_out;

    cim_risc_core u_core (
        .clk              (clk),
        .rst_n            (rst_n),
        .imem_addr        (imem_addr),
        .imem_rdata       (imem_rdata),
        .dmem_re          (dmem_re),
        .dmem_we          (dmem_we),
        .dmem_addr        (dmem_addr),
        .dmem_wdata       (dmem_wdata),
        .dmem_rdata       (dmem_rdata),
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
        .cim_busy         (core_cim_busy),
        .cim_done         (core_cim_done),
        .cim_rd_data      (core_cim_rd_data),
        .timer_irq        (timer_irq),
        .dma_busy         (dma_busy),
        .sfu_busy         (sfu_busy),
        .halted           (core_halted)
    );

    // -------------------------------------------------------------------------
    // Combinational hazard_unit assertions
    // -------------------------------------------------------------------------
    always @* begin
        // 1. Never forward from a load or CIM.RD in EX/MEM
        if (ex_mem_is_load || ex_mem_is_cim_rd) begin
            assert(fwd_a != 2'b01);
            assert(fwd_b != 2'b01);
        end

        // 2. Never forward from x0
        if (id_ex_rs1 == 5'd0) assert(fwd_a == 2'b00);
        if (id_ex_rs2 == 5'd0) assert(fwd_b == 2'b00);

        // 3. Valid forwarding encodings only
        assert(fwd_a != 2'b11);
        assert(fwd_b != 2'b11);

        // 4. EX/MEM takes priority over MEM/WB when eligible
        if (ex_mem_valid && ex_mem_reg_we && (ex_mem_rd != 5'd0) &&
            !ex_mem_is_load && !ex_mem_is_cim_rd && (ex_mem_rd == id_ex_rs1)) begin
            assert(fwd_a == 2'b01);
        end
        if (ex_mem_valid && ex_mem_reg_we && (ex_mem_rd != 5'd0) &&
            !ex_mem_is_load && !ex_mem_is_cim_rd && (ex_mem_rd == id_ex_rs2)) begin
            assert(fwd_b == 2'b01);
        end

        // 5. Load-use / CIM.RD-use interlock stalls IF & ID and flushes EX (unless cim_stall)
        if (id_ex_valid && (id_ex_is_load || id_ex_is_cim_rd) && (id_ex_rd != 5'd0) &&
            ((id_uses_rs1 && (id_ex_rd == id_rs1)) || (id_uses_rs2 && (id_ex_rd == id_rs2)))) begin
            assert(stall_if);
            assert(stall_id);
            if (!stall_mem) assert(flush_ex);
        end

        // 6. CIM or sync-DMEM stall freezes all stages, bubbles WB (flush_mem), and suppresses upstream flushes
        if ((ex_mem_valid && (ex_mem_is_cim_array_op || ex_mem_is_halt) && cim_busy) || dmem_stall) begin
            assert(stall_if && stall_id && stall_ex && stall_mem);
            assert(flush_mem);
            assert(!flush_id && !flush_ex && !kill_ex_stage);
        end else begin
            assert(!stall_mem && !flush_mem);
            // Only an unfinished instruction holds EX by itself, and a HALT in front of it wins
            assert(stall_ex == (ex_wait && !halted && !(ex_mem_valid && ex_mem_is_halt)));
            if (stall_ex) assert(stall_if && stall_id);
        end

        // 7. Halted or committing HALT freezes IF, flushes ID/EX, and kills EX->EX/MEM shadow slot
        assert(kill_ex_stage == (!stall_mem && (halted || (ex_mem_valid && ex_mem_is_halt && !cim_busy))));
        if (halted) begin
            assert(stall_if);
            if (!stall_mem) assert(flush_id && flush_ex && kill_ex_stage);
        end
    end

    // -------------------------------------------------------------------------
    // Sequential core assertions (IF/ID hold on stall, halted sticky + quiescence,
    // sync-DMEM 1-cycle read handshake, and MEM/WB -> EX forward preservation)
    // -------------------------------------------------------------------------
    logic        f_past_valid;
    logic        prev_rst_n;
    logic        prev_halted;
    logic        prev_dmem_re, prev2_dmem_re;
    logic        prev_stall_id;
    logic        prev_flush_id;
    logic        prev_stall_ex;
    logic        prev_stall_mem;
    logic        prev_flush_ex;
    logic [1:0]  prev_fwd_a;
    logic [1:0]  prev_fwd_b;
    logic [31:0] prev_wb_wdata;
    logic [31:0] prev_id_ex_rs1_data;
    logic [31:0] prev_id_ex_rs2_data;
    logic [31:0] prev_if_id_pc;
    logic [31:0] prev_if_id_instr;
    logic        prev_if_id_valid;
    logic [31:0] prev_instret;
    logic [31:0] prev_pc;
    logic        prev_trap;
    logic        prev_redirect;
    logic [31:0] prev_id_ex_pc;
    logic [31:2] prev_mtvec;

    // Program memory: the word at any one address f_addr is f_word. It arrives two cycles after
    // the address, as from the SRAM with its output register. All other words are free.
    // (Registers without a start value that keep it: the slang frontend ignores anyconst.)
    logic [31:0] f_addr, f_word;
    always @(posedge clk) begin
        f_addr <= f_addr;
        f_word <= f_word;
    end
    logic [31:0] f_imem_a1, f_imem_a2;
    logic [1:0]  f_past2_valid;
    initial f_past2_valid = 2'b00;
    always @(posedge clk) begin
        f_past2_valid <= {f_past2_valid[0], 1'b1};
        f_imem_a1     <= imem_addr;
        f_imem_a2     <= f_imem_a1;
        if (f_past2_valid[1] && (f_imem_a2 == f_addr)) assume(imem_rdata == f_word);
    end

    logic [1:0] f_since_jump;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)                    f_since_jump <= 2'd0;
        else if (u_core.if_redirect)   f_since_jump <= 2'd1;
        else if (f_since_jump != 2'd2) f_since_jump <= f_since_jump + 2'd1;
    end
    logic [2:0] f_buffered, f_words;
    assign f_buffered = 3'(u_core.if_buf_valid[0]) + 3'(u_core.if_buf_valid[1]);
    assign f_words    = f_buffered + 3'(u_core.if_out_valid) + 3'(u_core.if_req_valid);

    initial f_past_valid = 1'b0;

    always @(posedge clk) begin
        if (!f_past_valid) begin
            assume(!rst_n);
        end
        f_past_valid        <= 1'b1;
        prev_rst_n          <= rst_n;
        prev_halted         <= core_halted;
        prev_dmem_re        <= rst_n && dmem_re;
        prev2_dmem_re       <= rst_n && prev_dmem_re;
        prev_stall_id       <= u_core.stall_id;
        prev_flush_id       <= u_core.flush_id;
        prev_stall_ex       <= u_core.stall_ex;
        prev_stall_mem      <= u_core.stall_mem;
        prev_flush_ex       <= u_core.flush_ex;
        prev_fwd_a          <= u_core.fwd_a;
        prev_fwd_b          <= u_core.fwd_b;
        prev_wb_wdata       <= u_core.wb_wdata;
        prev_id_ex_rs1_data <= u_core.id_ex_rs1_data;
        prev_id_ex_rs2_data <= u_core.id_ex_rs2_data;
        prev_if_id_pc       <= u_core.if_id_pc;
        prev_if_id_instr    <= u_core.if_id_instr;
        prev_if_id_valid    <= u_core.if_id_valid;
        prev_instret        <= u_core.csr_instret;
        prev_pc             <= u_core.pc;
        prev_trap           <= u_core.ex_commit && u_core.ex_trap;
        prev_redirect       <= u_core.ex_redirect && !u_core.stall_ex && !u_core.kill_ex_stage;
        prev_id_ex_pc       <= u_core.id_ex_pc;
        prev_mtvec          <= u_core.csr_mtvec;

        if (f_past_valid && rst_n && prev_rst_n) begin
            // Inductive invariants: decode guarantees load, store, and halt are mutually exclusive
            assert(!(u_core.id_ex_is_load && u_core.id_ex_is_store));
            assert(!(u_core.ex_mem_is_load && u_core.ex_mem_is_store));
            assert(!(u_core.id_ex_is_exc && u_core.id_ex_is_load));
            assert(!(u_core.ex_mem_is_halt && u_core.ex_mem_is_load));
            // Sync DMEM read and write are mutually exclusive; after a read come two cycles without one
            assert(!(dmem_re && dmem_we));
            if (prev_dmem_re || prev2_dmem_re) begin
                assert(!dmem_re);
            end
            // The read tracker follows the request: the load leaves MEM with the data, in the second cycle after it
            assert(u_core.dmem_rd_wait == prev_dmem_re);
            assert(u_core.dmem_rd_last == prev2_dmem_re);
            if (u_core.dmem_rd_wait || u_core.dmem_rd_last) begin
                assert(u_core.ex_mem_valid && u_core.ex_mem_is_load);
            end
            // Post-HALT quiescence (proves zero delay-slot / shadow execution!)
            if (core_halted) begin
                assert(!u_core.ex_mem_valid);
                assert(!u_core.dmem_rd_wait && !u_core.dmem_rd_last);
                assert(!dmem_we);
                assert(!dmem_re);
                assert(!cim_cmd_valid);
            end
            // Halted is sticky until reset and freezes architectural PC & instret
            if (prev_halted) begin
                assert(core_halted);
                assert(u_core.csr_instret == prev_instret);
                assert(u_core.pc == prev_pc);
            end
            // Fetch, inductive invariants: never more than two words under way or waiting, in order and
            // without gaps from pc on, and the buffer holds what the memory gave
            assert(f_words <= 3'd2);
            assert(!(u_core.if_buf_valid[1] && !u_core.if_buf_valid[0]));
            assert(u_core.if_req_pc == f_imem_a1);
            assert(u_core.if_req_pc == u_core.pc + 32'(4 * (f_words - 3'(u_core.if_req_valid))));
            if (u_core.if_out_valid) assert(f_imem_a2 == u_core.pc + 32'(4 * f_buffered));
            if (u_core.if_buf_valid[0] && (u_core.pc == f_addr))         assert(u_core.if_buf0 == f_word);
            if (u_core.if_buf_valid[1] && (u_core.pc + 32'd4 == f_addr)) assert(u_core.if_buf1 == f_word);
            // No gaps: from two cycles after a jump on, two words are under way and ID always finds one
            if (f_since_jump == 2'd2) assert((f_words == 3'd2) && u_core.if_fetch_valid);
            // What runs is the word stored at its PC, and no word is lost or comes twice
            if (u_core.if_id_valid && (u_core.if_id_pc == f_addr)) begin
                assert(u_core.if_id_instr == f_word);
            end
            if (u_core.if_id_valid && !prev_stall_id) begin
                assert(u_core.if_id_pc == prev_pc);
                assert(u_core.pc == prev_pc + 32'd4);
            end
            if (!prev_redirect && (u_core.pc != prev_pc)) begin
                assert(u_core.if_id_valid && (u_core.if_id_pc == prev_pc));
            end
            // A stall without flush holds IF/ID unchanged
            if (prev_stall_id && !prev_flush_id) begin
                assert(u_core.if_id_valid == prev_if_id_valid);
                assert(u_core.if_id_pc    == prev_if_id_pc);
                assert(u_core.if_id_instr == prev_if_id_instr);
            end
            // During cim_stall (stall_ex && !flush_ex), active MEM/WB forwards are
            // latched into ID/EX before flush_mem clears MEM/WB so EX never sees stale data.
            // WFI also holds EX, but uses no operands, and MEM goes on meanwhile.
            if (prev_stall_ex && !prev_flush_ex) begin
                if (prev_fwd_a == 2'b10) begin
                    assert(u_core.id_ex_rs1_data == prev_wb_wdata);
                    if (prev_stall_mem || u_core.id_ex_is_md) assert(u_core.ex_fwd_rs1 == prev_wb_wdata);
                end else begin
                    assert(u_core.id_ex_rs1_data == prev_id_ex_rs1_data);
                end
                if (prev_fwd_b == 2'b10) begin
                    assert(u_core.id_ex_rs2_data == prev_wb_wdata);
                    if (prev_stall_mem || u_core.id_ex_is_md) assert(u_core.ex_fwd_rs2 == prev_wb_wdata);
                end else begin
                    assert(u_core.id_ex_rs2_data == prev_id_ex_rs2_data);
                end
            end
            // A trap drops the instruction in EX, turns interrupts off, and the handler is what runs next
            if (prev_trap) begin
                assert(!u_core.ex_mem_valid);
                assert(!u_core.id_ex_valid);
                assert(!u_core.if_id_valid);
                assert(!u_core.mstatus_mie);
                assert(u_core.csr_mepc == prev_id_ex_pc[31:2]);
                assert(u_core.pc == {prev_mtvec, 2'b00});
            end
            // No interrupt without permission, and never without a handler
            if (u_core.ex_irq) begin
                assert(u_core.mstatus_mie && ((u_core.mie & u_core.mip) != 4'd0));
                assert(u_core.csr_mtvec != 30'd0);
            end
            // An instruction that is not finished never moves on
            if (u_core.ex_wait) assert(!u_core.ex_commit);
            // No CIM command dispatched while cim_busy is asserted
            if (core_cim_busy) begin
                assert(!cim_cmd_valid);
            end
        end
    end

endmodule

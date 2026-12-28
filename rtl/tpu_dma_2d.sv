`timescale 1ns/1ps
// =============================================================================
// Module: tpu_dma_2d
// Description: Autonomous 2D strided DMA engine + ping-pong scratchpad bank
//              controller. Streams tiles between EXT_MEM, SPAD0/SPAD1, DMEM,
//              and directly into the 16x16 CIM SRAM weight/activation ports.
// =============================================================================
module tpu_dma_2d (
    input  logic        clk,
    input  logic        rst_n,

    // MMIO register interface (base 0x4000_0000, offset addr[5:0])
    input  logic        mmio_we,
    input  logic [5:0]  mmio_addr,
    input  logic [31:0] mmio_wdata,
    output logic [31:0] mmio_rdata,

    // Status
    output logic        dma_busy,
    output logic        dma_done,
    output logic        active_bank,

    // Memory read port (data two cycles after the granted request)
    output logic        mem_rd_re,
    output logic [31:0] mem_rd_addr,
    input  logic [31:0] mem_rd_data,
    input  logic        mem_rd_gnt,

    // Memory write port (DMEM / EXT_MEM / SPAD0 / SPAD1) with arbitration grant
    output logic        mem_wr_we,
    output logic [31:0] mem_wr_addr,
    output logic [31:0] mem_wr_data,
    input  logic        mem_wr_gnt,

    // Direct streaming write port to CIM SRAM array (0x3000_xxxx) with grant
    output logic        cim_dma_valid,
    output logic [2:0]  cim_dma_op,
    output logic [3:0]  cim_dma_row,
    output logic [1:0]  cim_dma_grp,
    output logic [31:0] cim_dma_wdata,
    input  logic        cim_dma_gnt,
    input  logic        cim_busy
);
    import cim_isa_pkg::*;

    localparam int DEPTH = 5;      // 4 words are on their way at full speed, one is a reserve

    logic [31:0] reg_src;
    logic [31:0] reg_dst;
    logic [15:0] reg_rows;
    logic [15:0] reg_row_words;
    logic [31:0] reg_src_stride;
    logic [31:0] reg_dst_stride;

    // The read side and the write side run at the same time, one word per cycle each. Every side walks through the
    // rows with its own address and counters. If a memory is busy, only that side waits.
    logic        rd_active, wr_active;
    logic [31:0] src_row_base, dst_row_base;
    logic [31:0] src_cur,      dst_cur;
    logic [15:0] rd_row, wr_row;
    logic [15:0] rd_word, wr_word;
    logic [2:0]  held;          // Words read and not written yet, with the two that are on their way from the memory
    logic        rd_fire, rd_fire_d1, rd_fire_d2, wr_fire;
    logic        rd_row_end, rd_last, wr_row_end, wr_last;
    logic        buf_valid;
    logic [31:0] buf_data;

    // 0x3000_0xxx weights, 0x3000_1xxx activations. Writes to the result window above them are dropped.
    logic        dst_is_cim, dst_in_cim;

    assign dma_busy    = wr_active;

    assign mem_rd_re   = rd_active && (held != DEPTH[2:0]);
    assign mem_rd_addr = src_cur;
    assign rd_fire     = mem_rd_re && mem_rd_gnt;
    assign rd_row_end  = (rd_word + 16'd1 >= reg_row_words);
    assign rd_last     = rd_row_end && (rd_row + 16'd1 >= reg_rows);

    word_fifo #(.DEPTH(DEPTH)) u_buf (
        .clk(clk), .rst_n(rst_n),
        .push(rd_fire_d2), .din(mem_rd_data),
        .pop(wr_fire), .valid(buf_valid), .dout(buf_data)
    );

    assign dst_in_cim  = (dst_cur[31:16] == 16'h3000);
    assign dst_is_cim  = dst_in_cim && (dst_cur[15:13] == 3'd0);
    assign wr_fire     = buf_valid && (dst_is_cim ? (!cim_busy && cim_dma_gnt) : mem_wr_gnt);
    assign wr_row_end  = (wr_word + 16'd1 >= reg_row_words);
    assign wr_last     = wr_row_end && (wr_row + 16'd1 >= reg_rows);

    assign mem_wr_we   = buf_valid && !dst_in_cim;
    assign mem_wr_addr = dst_cur;
    assign mem_wr_data = buf_data;

    assign cim_dma_valid = buf_valid && dst_is_cim && !cim_busy;
    assign cim_dma_op    = dst_cur[12] ? CIM_LDA : CIM_LDW;
    assign cim_dma_row   = dst_cur[7:4];
    assign cim_dma_grp   = dst_cur[3:2];
    assign cim_dma_wdata = buf_data;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dma_done       <= 1'b0;
            active_bank    <= 1'b0;
            reg_src        <= 32'd0;
            reg_dst        <= 32'd0;
            reg_rows       <= 16'd0;
            reg_row_words  <= 16'd0;
            reg_src_stride <= 32'd0;
            reg_dst_stride <= 32'd0;
            rd_active      <= 1'b0;
            wr_active      <= 1'b0;
            src_row_base   <= 32'd0;
            dst_row_base   <= 32'd0;
            src_cur        <= 32'd0;
            dst_cur        <= 32'd0;
            rd_row         <= 16'd0;
            wr_row         <= 16'd0;
            rd_word        <= 16'd0;
            wr_word        <= 16'd0;
            held           <= 3'd0;
            rd_fire_d1     <= 1'b0;
            rd_fire_d2     <= 1'b0;
        end else begin
            // MMIO configuration writes (ignore transfer config writes while DMA is busy)
            if (mmio_we) begin
                case (mmio_addr)
                    6'h00: if (!wr_active) reg_src        <= mmio_wdata;
                    6'h04: if (!wr_active) reg_dst        <= mmio_wdata;
                    6'h08: if (!wr_active) begin
                        reg_row_words <= mmio_wdata[15:0];
                        reg_rows      <= mmio_wdata[31:16];
                    end
                    6'h0C: if (!wr_active) reg_src_stride <= mmio_wdata;
                    6'h10: if (!wr_active) reg_dst_stride <= mmio_wdata;
                    6'h14: begin
                        if (mmio_wdata[0] && !wr_active) begin
                            dma_done <= 1'b0;
                            if ((reg_rows != 16'd0) && (reg_row_words != 16'd0)) begin
                                rd_active    <= 1'b1;
                                wr_active    <= 1'b1;
                                src_row_base <= reg_src;
                                dst_row_base <= reg_dst;
                                src_cur      <= reg_src;
                                dst_cur      <= reg_dst;
                                rd_row       <= 16'd0;
                                wr_row       <= 16'd0;
                                rd_word      <= 16'd0;
                                wr_word      <= 16'd0;
                            end else begin
                                dma_done <= 1'b1;
                            end
                        end
                    end
                    6'h18: begin
                        if (mmio_wdata[0]) begin
                            active_bank <= ~active_bank;
                        end
                    end
                    default: ;
                endcase
            end

            rd_fire_d1 <= rd_fire;      // The SRAM reads
            rd_fire_d2 <= rd_fire_d1;   // Its output register holds the word
            held       <= held + {2'd0, rd_fire} - {2'd0, wr_fire};

            if (rd_fire) begin
                if (!rd_row_end) begin
                    rd_word <= rd_word + 16'd1;
                    src_cur <= src_cur + 32'd4;
                end else begin
                    rd_word      <= 16'd0;
                    rd_row       <= rd_row + 16'd1;
                    src_row_base <= src_row_base + reg_src_stride;
                    src_cur      <= src_row_base + reg_src_stride;
                end
                if (rd_last) rd_active <= 1'b0;
            end

            if (wr_fire) begin
                if (!wr_row_end) begin
                    wr_word <= wr_word + 16'd1;
                    dst_cur <= dst_cur + 32'd4;
                end else begin
                    wr_word      <= 16'd0;
                    wr_row       <= wr_row + 16'd1;
                    dst_row_base <= dst_row_base + reg_dst_stride;
                    dst_cur      <= dst_row_base + reg_dst_stride;
                end
                if (wr_last) begin
                    wr_active <= 1'b0;
                    dma_done  <= 1'b1;
                end
            end
        end
    end

    always @* begin
        case (mmio_addr)
            6'h00: mmio_rdata = reg_src;
            6'h04: mmio_rdata = reg_dst;
            6'h08: mmio_rdata = {reg_rows, reg_row_words};
            6'h0C: mmio_rdata = reg_src_stride;
            6'h10: mmio_rdata = reg_dst_stride;
            6'h14: mmio_rdata = {29'd0, active_bank, dma_done, dma_busy};
            6'h18: mmio_rdata = {31'd0, active_bank};
            default: mmio_rdata = 32'd0;
        endcase
    end

endmodule : tpu_dma_2d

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

    // Memory read port (synchronous 1-cycle OpenRAM read with grant)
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

    localparam logic [1:0] ST_IDLE   = 2'd0;
    localparam logic [1:0] ST_RD_REQ = 2'd1;
    localparam logic [1:0] ST_RD_CAP = 2'd2;
    localparam logic [1:0] ST_WR     = 2'd3;

    logic [1:0]  state;
    logic [31:0] reg_src;
    logic [31:0] reg_dst;
    logic [15:0] reg_rows;
    logic [15:0] reg_row_words;
    logic [31:0] reg_src_stride;
    logic [31:0] reg_dst_stride;

    logic [31:0] src_row_base;
    logic [31:0] dst_row_base;
    logic [31:0] src_cur;
    logic [31:0] dst_cur;
    logic [15:0] row_idx;
    logic [15:0] word_idx;
    logic [31:0] rd_buf;

    logic        dst_is_cim;
    logic        xfer_fire;

    assign dma_busy    = (state != ST_IDLE);
    assign dst_is_cim  = (dst_cur[31:16] == 16'h3000);
    assign xfer_fire   = (state == ST_WR) && (dst_is_cim ? (!cim_busy && cim_dma_gnt) : mem_wr_gnt);

    assign mem_rd_re   = (state == ST_RD_REQ);
    assign mem_rd_addr = src_cur;
    assign mem_wr_we   = (state == ST_WR) && !dst_is_cim;
    assign mem_wr_addr = dst_cur;
    assign mem_wr_data = rd_buf;

    assign cim_dma_valid = (state == ST_WR) && dst_is_cim && !cim_busy;
    assign cim_dma_op    = dst_cur[12] ? CIM_LDA : CIM_LDW;
    assign cim_dma_row   = dst_cur[7:4];
    assign cim_dma_grp   = dst_cur[3:2];
    assign cim_dma_wdata = rd_buf;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= ST_IDLE;
            dma_done       <= 1'b0;
            active_bank    <= 1'b0;
            reg_src        <= 32'd0;
            reg_dst        <= 32'd0;
            reg_rows       <= 16'd0;
            reg_row_words  <= 16'd0;
            reg_src_stride <= 32'd0;
            reg_dst_stride <= 32'd0;
            src_row_base   <= 32'd0;
            dst_row_base   <= 32'd0;
            src_cur        <= 32'd0;
            dst_cur        <= 32'd0;
            row_idx        <= 16'd0;
            word_idx       <= 16'd0;
            rd_buf         <= 32'd0;
        end else begin
            // MMIO configuration writes (ignore transfer config writes while DMA is busy)
            if (mmio_we) begin
                case (mmio_addr)
                    6'h00: if (state == ST_IDLE) reg_src        <= mmio_wdata;
                    6'h04: if (state == ST_IDLE) reg_dst        <= mmio_wdata;
                    6'h08: if (state == ST_IDLE) begin
                        reg_row_words <= mmio_wdata[15:0];
                        reg_rows      <= mmio_wdata[31:16];
                    end
                    6'h0C: if (state == ST_IDLE) reg_src_stride <= mmio_wdata;
                    6'h10: if (state == ST_IDLE) reg_dst_stride <= mmio_wdata;
                    6'h14: begin
                        if (mmio_wdata[0] && (state == ST_IDLE)) begin
                            dma_done <= 1'b0;
                            if ((reg_rows != 16'd0) && (reg_row_words != 16'd0)) begin
                                state        <= ST_RD_REQ;
                                src_row_base <= reg_src;
                                dst_row_base <= reg_dst;
                                src_cur      <= reg_src;
                                dst_cur      <= reg_dst;
                                row_idx      <= 16'd0;
                                word_idx     <= 16'd0;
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

            // Autonomous 2D strided synchronous read -> buffer -> write FSM
            case (state)
                ST_IDLE: ;

                ST_RD_REQ: begin
                    if (mem_rd_gnt) begin
                        state <= ST_RD_CAP;
                    end
                end

                ST_RD_CAP: begin
                    rd_buf <= mem_rd_data;
                    state  <= ST_WR;
                end

                ST_WR: begin
                    if (xfer_fire) begin
                        if (word_idx + 16'd1 < reg_row_words) begin
                            word_idx <= word_idx + 16'd1;
                            src_cur  <= src_cur + 32'd4;
                            dst_cur  <= dst_cur + 32'd4;
                            state    <= ST_RD_REQ;
                        end else if (row_idx + 16'd1 < reg_rows) begin
                            word_idx     <= 16'd0;
                            row_idx      <= row_idx + 16'd1;
                            src_row_base <= src_row_base + reg_src_stride;
                            dst_row_base <= dst_row_base + reg_dst_stride;
                            src_cur      <= src_row_base + reg_src_stride;
                            dst_cur      <= dst_row_base + reg_dst_stride;
                            state        <= ST_RD_REQ;
                        end else begin
                            state    <= ST_IDLE;
                            dma_done <= 1'b1;
                        end
                    end
                end

                default: state <= ST_IDLE;
            endcase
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

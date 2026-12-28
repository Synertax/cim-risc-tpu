`timescale 1ns/1ps
// =============================================================================
// Module: sram_bank_arb_1rw1r
// Description: Synthesizable per-bank arbiter for sky130A OpenRAM 1RW1R macros
//              (Port 0 = RW, Port 1 = R).
//              - Write priority (Port 0): CPU > DMA > SFU
//              - With BYTE_WR, DMA and SFU write with byte masks too. Such a write
//                waits while the CPU reads the same word: that read cannot be held
//                back, and the bypass below only holds whole words.
//              - Read priority  (Port 1 primary, Port 0 secondary when no write):
//                CPU > DMA > SFU_A > SFU_B
//              - Same-address Port 0 write + Port 1 read collision suppression:
//                deselects Port 1 (csb1=1) and forwards Port 0 din0 via a 1-cycle
//                bypass register (zero OpenRAM RW collision warnings, write-first).
//              - Output register: the SRAM starts to read at the falling clock edge and
//                needs up to 11 ns (ss), nearly the whole second half of a 28 ns cycle.
//                So nothing but the bypass comes before the next flip-flop. The data
//                is there two cycles after the request; there can be a request every cycle.
// =============================================================================
module sram_bank_arb_1rw1r #(
    parameter int AW      = 9,
    parameter bit BYTE_WR = 1'b0    // 0: DMA and SFU write whole words, their masks are ignored
) (
    input  logic          clk,
    input  logic          rst_n,

    // Write requests targeting this bank (Priority: CPU > DMA > SFU)
    input  logic          cpu_wr_req,
    input  logic [AW-1:0] cpu_wr_addr,
    input  logic [31:0]   cpu_wr_data,
    input  logic [3:0]    cpu_wr_mask,

    input  logic          dma_wr_req,
    input  logic [AW-1:0] dma_wr_addr,
    input  logic [31:0]   dma_wr_data,
    input  wire  [3:0]    dma_wr_mask = 4'b1111,
    output logic          dma_wr_gnt,

    input  logic          sfu_wr_req,
    input  logic [AW-1:0] sfu_wr_addr,
    input  logic [31:0]   sfu_wr_data,
    input  wire  [3:0]    sfu_wr_mask = 4'b1111,
    output logic          sfu_wr_gnt,

    // Read requests targeting this bank (Priority: CPU > DMA > SFU_A > SFU_B)
    input  logic          cpu_rd_req,
    input  logic [AW-1:0] cpu_rd_addr,

    input  logic          dma_rd_req,
    input  logic [AW-1:0] dma_rd_addr,
    output logic          dma_rd_gnt,
    output logic          dma_rd_p0,

    input  logic          sfu_rda_req,
    input  logic [AW-1:0] sfu_rda_addr,
    output logic          sfu_rda_gnt,
    output logic          sfu_rda_p0,

    input  logic          sfu_rdb_req,
    input  logic [AW-1:0] sfu_rdb_addr,
    output logic          sfu_rdb_gnt,
    output logic          sfu_rdb_p0,

    // OpenRAM 1rw1r macro interface (Port 0: RW, Port 1: R)
    output logic          csb0,
    output logic          web0,
    output logic [3:0]    wmask0,
    output logic [AW-1:0] addr0,
    output logic [31:0]   din0,
    input  logic [31:0]   raw_dout0,

    output logic          csb1,
    output logic [AW-1:0] addr1,
    input  logic [31:0]   raw_dout1,

    // Read data, two cycles after the request (with Port 0 -> Port 1 same-address write bypass)
    output logic [31:0]   dout0,
    output logic [31:0]   dout1
);
    logic          any_wr;
    logic [AW-1:0] wr_addr;
    logic [31:0]   wr_data;

    logic          p1_is_cpu, p1_is_dma, p1_is_sfua, p1_is_sfub, p1_en;
    logic [AW-1:0] p1_addr;

    logic          rem_dma, rem_sfua, rem_sfub;
    logic          p0_is_dma, p0_is_sfua, p0_is_sfub, p0_rd_en;
    logic [AW-1:0] p0_rd_addr;
    logic          p0_p1_hazard;
    logic          partial_hz;   // byte/half write hits the word being read: retry the read instead of bypassing

    logic [3:0]    dma_mask, sfu_mask;
    logic          dma_hold, sfu_hold;  // byte write to the word the CPU is reading
    logic          dma_wr, sfu_wr;      // this one writes now

    assign dma_mask   = BYTE_WR ? dma_wr_mask : 4'b1111;
    assign sfu_mask   = BYTE_WR ? sfu_wr_mask : 4'b1111;
    assign dma_hold   = BYTE_WR && cpu_rd_req && (cpu_rd_addr == dma_wr_addr) && (dma_mask != 4'b1111);
    assign sfu_hold   = BYTE_WR && cpu_rd_req && (cpu_rd_addr == sfu_wr_addr) && (sfu_mask != 4'b1111);
    assign dma_wr     = dma_wr_req && !cpu_wr_req && !dma_hold;
    assign sfu_wr     = sfu_wr_req && !cpu_wr_req && !dma_wr_req && !sfu_hold;

    assign any_wr     = cpu_wr_req || dma_wr || sfu_wr;
    assign dma_wr_gnt = !dma_wr_req || dma_wr;
    assign sfu_wr_gnt = !sfu_wr_req || sfu_wr;

    assign wr_addr    = cpu_wr_req ? cpu_wr_addr : (dma_wr_req ? dma_wr_addr : sfu_wr_addr);
    assign wr_data    = cpu_wr_req ? cpu_wr_data : (dma_wr_req ? dma_wr_data : sfu_wr_data);

    // Port 1 (R): highest-priority reader (CPU > DMA > SFU_A > SFU_B)
    assign p1_is_cpu  = cpu_rd_req;
    assign p1_is_dma  = !cpu_rd_req && dma_rd_req;
    assign p1_is_sfua = !cpu_rd_req && !dma_rd_req && sfu_rda_req;
    assign p1_is_sfub = !cpu_rd_req && !dma_rd_req && !sfu_rda_req && sfu_rdb_req;
    assign p1_en      = p1_is_cpu || p1_is_dma || p1_is_sfua || p1_is_sfub;
    assign p1_addr    = p1_is_cpu  ? cpu_rd_addr  :
                        p1_is_dma  ? dma_rd_addr  :
                        p1_is_sfua ? sfu_rda_addr : sfu_rdb_addr;

    // Port 0 (RW): secondary reader when no write hits this bank
    assign rem_dma    = dma_rd_req  && !p1_is_dma;
    assign rem_sfua   = sfu_rda_req && !p1_is_sfua;
    assign rem_sfub   = sfu_rdb_req && !p1_is_sfub;

    assign p0_is_dma  = !any_wr && rem_dma;
    assign p0_is_sfua = !any_wr && !rem_dma && rem_sfua;
    assign p0_is_sfub = !any_wr && !rem_dma && !rem_sfua && rem_sfub;
    assign p0_rd_en   = p0_is_dma || p0_is_sfua || p0_is_sfub;
    assign p0_rd_addr = p0_is_dma  ? dma_rd_addr  :
                        p0_is_sfua ? sfu_rda_addr : sfu_rdb_addr;

    assign dma_rd_gnt  = !dma_rd_req  || (p1_is_dma  && !partial_hz) || p0_is_dma;
    assign dma_rd_p0   = p0_is_dma;
    assign sfu_rda_gnt = !sfu_rda_req || (p1_is_sfua && !partial_hz) || p0_is_sfua;
    assign sfu_rda_p0  = p0_is_sfua;
    assign sfu_rdb_gnt = !sfu_rdb_req || (p1_is_sfub && !partial_hz) || p0_is_sfub;
    assign sfu_rdb_p0  = p0_is_sfub;

    // Suppress OpenRAM Port 1 on same-address Port 0 write; forward via bypass flop
    assign p0_p1_hazard = any_wr && p1_en && (wr_addr == p1_addr);
    assign partial_hz   = p0_p1_hazard && (wmask0 != 4'b1111);

    assign csb0   = !(any_wr || p0_rd_en);
    assign web0   = !any_wr;
    assign wmask0 = cpu_wr_req ? cpu_wr_mask : (dma_wr_req ? dma_mask : sfu_mask);
    assign addr0  = any_wr ? wr_addr : p0_rd_addr;
    assign din0   = wr_data;

    assign csb1   = !(p1_en && !p0_p1_hazard);
    assign addr1  = p1_addr;

    logic        p1_byp_v;
    logic [31:0] p1_byp_d;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p1_byp_v <= 1'b0;
            p1_byp_d <= 32'd0;
            dout0    <= 32'd0;
            dout1    <= 32'd0;
        end else begin
            p1_byp_v <= p0_p1_hazard;
            p1_byp_d <= wr_data;
            dout0    <= raw_dout0;
            dout1    <= p1_byp_v ? p1_byp_d : raw_dout1;
        end
    end

endmodule : sram_bank_arb_1rw1r

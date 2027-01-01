`timescale 1ns/1ps
// =============================================================================
// Module: cpu_timer
// Description: The standard RISC-V machine timer. mtime counts clock cycles, and
//              the timer interrupt is on while mtime >= mtimecmp.
//                +0x0 mtime    low, +0x4 high
//                +0x8 mtimecmp low, +0xC high (all ones after reset: no interrupt)
// =============================================================================
module cpu_timer (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        mmio_we,
    input  logic [3:0]  mmio_addr,
    input  logic [31:0] mmio_wdata,
    output logic [31:0] mmio_rdata,
    output logic        irq
);
    logic [31:0] time_lo, time_hi, cmp_lo, cmp_hi;
    logic        lo_wraps;
    assign lo_wraps = (time_lo == 32'hFFFFFFFF);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            time_lo <= 32'd0;
            time_hi <= 32'd0;
            cmp_lo  <= 32'hFFFFFFFF;
            cmp_hi  <= 32'hFFFFFFFF;
            irq     <= 1'b0;
        end else begin
            time_lo <= time_lo + 32'd1;
            if (lo_wraps && !(mmio_we && (mmio_addr[3:2] == 2'd0))) time_hi <= time_hi + 32'd1;    // A write to the low word replaces the wrap
            if (mmio_we) begin
                case (mmio_addr[3:2])
                    2'd0:    time_lo <= mmio_wdata;
                    2'd1:    time_hi <= mmio_wdata;
                    2'd2:    cmp_lo  <= mmio_wdata;
                    default: cmp_hi  <= mmio_wdata;
                endcase
            end
            // A write to mtimecmp takes the interrupt away at once, so the handler cannot be entered twice
            irq <= (({time_hi, time_lo} >= {cmp_hi, cmp_lo}) && !(mmio_we && mmio_addr[3]));
        end
    end

    always @* begin
        case (mmio_addr[3:2])
            2'd0:    mmio_rdata = time_lo;
            2'd1:    mmio_rdata = time_hi;
            2'd2:    mmio_rdata = cmp_lo;
            default: mmio_rdata = cmp_hi;
        endcase
    end
endmodule : cpu_timer

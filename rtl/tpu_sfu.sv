`timescale 1ns/1ps
// =============================================================================
// Module: tpu_sfu
// Description: Synthesizable Vector Special Function Unit (SFU) for non-linear
//              transformer/CNN post-processing: GELU, SiLU, Residual Add,
//              3-pass numerically stable Softmax, 3-pass LayerNorm, Requantize.
//              GELU, SiLU, Residual Add and Requantize are a pipeline: one value
//              per cycle. Softmax and LayerNorm take their values one by one.
//              Uses pure combinational exp(-x) ROM, shared Radix-4 sequential
//              multiplier, and sequential restoring divider / sqrt FSM.
// =============================================================================
module tpu_sfu (
    input  logic        clk,
    input  logic        rst_n,

    // MMIO register interface (base 0x4000_0100, offset addr[5:0])
    input  logic        mmio_we,
    input  logic [5:0]  mmio_addr,
    input  logic [31:0] mmio_wdata,
    output logic [31:0] mmio_rdata,

    output logic        sfu_busy,
    output logic        sfu_done,

    // Dual synchronous vector read ports with grant + registered write port with grant
    output logic        rd_a_re,
    output logic [31:0] rd_a_addr,
    input  logic [31:0] rd_a_data,
    output logic        rd_b_re,
    output logic [31:0] rd_b_addr,
    input  logic [31:0] rd_b_data,
    input  logic        rd_gnt,
    output logic        wr_we,
    output logic [31:0] wr_addr,
    output logic [31:0] wr_data,
    input  logic        wr_gnt
);

    localparam logic [2:0] SFU_GELU       = 3'd0;
    localparam logic [2:0] SFU_SILU       = 3'd1;
    localparam logic [2:0] SFU_RES_ADD    = 3'd2;
    localparam logic [2:0] SFU_SOFTMAX    = 3'd3;
    localparam logic [2:0] SFU_LAYERNORM  = 3'd4;
    localparam logic [2:0] SFU_REQUANT_I8 = 3'd5;

    localparam logic [3:0] ST_IDLE      = 4'd0;
    localparam logic [3:0] ST_PASS1     = 4'd1;
    localparam logic [3:0] ST_PASS2     = 4'd2;
    localparam logic [3:0] ST_PREP_P3   = 4'd3;
    localparam logic [3:0] ST_PASS3     = 4'd4;
    localparam logic [3:0] ST_DIV       = 4'd5;
    localparam logic [3:0] ST_SQRT      = 4'd6;
    localparam logic [3:0] ST_MUL       = 4'd7;
    localparam logic [3:0] ST_MUL_WB    = 4'd8;
    localparam logic [3:0] ST_PREP_MEAN = 4'd9;
    localparam logic [3:0] ST_WR_DRAIN  = 4'd10;
    localparam logic [3:0] ST_DIV_FIN   = 4'd11;
    localparam logic [3:0] ST_STREAM    = 4'd12;

    localparam logic [1:0] DIV_LN_MEAN  = 2'd0;
    localparam logic [1:0] DIV_SM_RECIP = 2'd1;
    localparam logic [1:0] DIV_LN_VAR   = 2'd2;
    localparam logic [1:0] DIV_LN_INV   = 2'd3;

    localparam logic [1:0] MUL_LN_P2     = 2'd1;
    localparam logic [1:0] MUL_SM_P3     = 2'd2;
    localparam logic [1:0] MUL_LN_P3     = 2'd3;

    logic [3:0]  state;
    logic [2:0]  active_op;
    logic [31:0] reg_src_a;
    logic [31:0] reg_src_b;
    logic [31:0] reg_dst;
    logic [15:0] reg_len;
    logic [31:0] reg_param; // [4:0]=shift, [15:8]=zp, [23:16]=eps
    logic signed [31:0] reg_stat0;
    logic signed [31:0] reg_stat1;

    logic [15:0] idx;
    logic signed [63:0] accum64;
    logic signed [31:0] sm_max;
    logic        [31:0] sm_exp_sum;
    logic        [31:0] sm_recip_q15;
    logic signed [31:0] ln_mean;
    logic signed [31:0] ln_inv_std_q8;

    // Shared sequential restoring divider, sqrt & Radix-4 multiplier registers
    logic [63:0] div_rem, div_quot, div_den;
    logic        div_neg;
    logic [5:0]  div_cnt;
    logic [1:0]  div_next_op;

    logic [63:0] sqrt_rad, sqrt_rem;
    logic [31:0] sqrt_root;
    logic [4:0]  sqrt_cnt;

    logic [31:0] mul_a, mul_hi, mul_lo;
    logic        mul_neg;
    logic [3:0]  mul_cnt;
    logic [1:0]  mul_mode;

    localparam logic [1:0] RD_REQ  = 2'd0;
    localparam logic [1:0] RD_CAP  = 2'd1;
    localparam logic [1:0] RD_EXEC = 2'd2;
    localparam logic [1:0] RD_WAIT = 2'd3;     // Between RD_REQ and RD_CAP: the SRAM reads

    // Registered memory read data, pipelined Softmax LUT index, and registered write outputs
    logic [31:0] a_reg;
    logic signed [31:0] b_reg;
    logic [1:0]  rd_phase;
    logic        sm_lut_valid;
    logic [7:0]  sm_lut_idx_r;
    logic        wr_we_r;
    logic [31:0] wr_addr_r;
    logic [31:0] wr_data_r;
    logic [31:0] rd_a_addr_r;
    logic [31:0] rd_b_addr_r;
    logic        wr_stall;

    // Pipeline for the operations that turn each value into one result:
    //   read -> SRAM and its output register -> memory data (a_reg, b_reg) -> operands (str_x, str_f) -> str_x * str_f / 256 -> buffer -> write
    // It never stops halfway. A read starts only if the buffer has room for its result.
    localparam int STR_DEPTH = 7;  // 6 values are on their way at full speed, one is a reserve
    logic               op_err;         // The last start was refused, see ST_IDLE
    logic               str_rd_more;
    logic [2:0]         str_held;       // Values read and not written yet
    logic               str_v0, str_v1, str_v2, str_v3;
    logic signed [31:0] str_x;
    logic [8:0]         str_f;          // 0..256
    logic signed [41:0] str_prod;
    logic               str_rd_fire, str_wr_fire, str_wr_we;
    logic [31:0]        str_wr_data;
    logic [15:0]        str_wr_idx;

    assign str_rd_fire = (state == ST_STREAM) && rd_a_re && rd_gnt;
    assign str_wr_fire = str_wr_we && wr_gnt;
    assign str_prod    = str_x * $signed({1'b0, str_f});

    word_fifo #(.DEPTH(STR_DEPTH)) u_str_buf (
        .clk(clk), .rst_n(rst_n),
        .push(str_v3), .din(str_prod[39:8]),
        .pop(str_wr_fire), .valid(str_wr_we), .dout(str_wr_data)
    );

    // Synthesizable combinational Q0.15 exp(-x) ROM: d = max - x in [0..2047] -> d[10:3]
    function automatic logic [15:0] exp_neg_rom(input logic [7:0] addr);
        case (addr)
            8'd0: exp_neg_rom = 16'd32768;
            8'd1: exp_neg_rom = 16'd31760;
            8'd2: exp_neg_rom = 16'd30783;
            8'd3: exp_neg_rom = 16'd29836;
            8'd4: exp_neg_rom = 16'd28918;
            8'd5: exp_neg_rom = 16'd28028;
            8'd6: exp_neg_rom = 16'd27166;
            8'd7: exp_neg_rom = 16'd26330;
            8'd8: exp_neg_rom = 16'd25520;
            8'd9: exp_neg_rom = 16'd24735;
            8'd10: exp_neg_rom = 16'd23974;
            8'd11: exp_neg_rom = 16'd23236;
            8'd12: exp_neg_rom = 16'd22521;
            8'd13: exp_neg_rom = 16'd21828;
            8'd14: exp_neg_rom = 16'd21157;
            8'd15: exp_neg_rom = 16'd20506;
            8'd16: exp_neg_rom = 16'd19875;
            8'd17: exp_neg_rom = 16'd19263;
            8'd18: exp_neg_rom = 16'd18671;
            8'd19: exp_neg_rom = 16'd18096;
            8'd20: exp_neg_rom = 16'd17539;
            8'd21: exp_neg_rom = 16'd17000;
            8'd22: exp_neg_rom = 16'd16477;
            8'd23: exp_neg_rom = 16'd15970;
            8'd24: exp_neg_rom = 16'd15479;
            8'd25: exp_neg_rom = 16'd15002;
            8'd26: exp_neg_rom = 16'd14541;
            8'd27: exp_neg_rom = 16'd14093;
            8'd28: exp_neg_rom = 16'd13660;
            8'd29: exp_neg_rom = 16'd13239;
            8'd30: exp_neg_rom = 16'd12832;
            8'd31: exp_neg_rom = 16'd12437;
            8'd32: exp_neg_rom = 16'd12055;
            8'd33: exp_neg_rom = 16'd11684;
            8'd34: exp_neg_rom = 16'd11324;
            8'd35: exp_neg_rom = 16'd10976;
            8'd36: exp_neg_rom = 16'd10638;
            8'd37: exp_neg_rom = 16'd10311;
            8'd38: exp_neg_rom = 16'd9994;
            8'd39: exp_neg_rom = 16'd9686;
            8'd40: exp_neg_rom = 16'd9388;
            8'd41: exp_neg_rom = 16'd9099;
            8'd42: exp_neg_rom = 16'd8819;
            8'd43: exp_neg_rom = 16'd8548;
            8'd44: exp_neg_rom = 16'd8285;
            8'd45: exp_neg_rom = 16'd8030;
            8'd46: exp_neg_rom = 16'd7783;
            8'd47: exp_neg_rom = 16'd7544;
            8'd48: exp_neg_rom = 16'd7312;
            8'd49: exp_neg_rom = 16'd7087;
            8'd50: exp_neg_rom = 16'd6869;
            8'd51: exp_neg_rom = 16'd6657;
            8'd52: exp_neg_rom = 16'd6452;
            8'd53: exp_neg_rom = 16'd6254;
            8'd54: exp_neg_rom = 16'd6061;
            8'd55: exp_neg_rom = 16'd5875;
            8'd56: exp_neg_rom = 16'd5694;
            8'd57: exp_neg_rom = 16'd5519;
            8'd58: exp_neg_rom = 16'd5349;
            8'd59: exp_neg_rom = 16'd5185;
            8'd60: exp_neg_rom = 16'd5025;
            8'd61: exp_neg_rom = 16'd4871;
            8'd62: exp_neg_rom = 16'd4721;
            8'd63: exp_neg_rom = 16'd4575;
            8'd64: exp_neg_rom = 16'd4435;
            8'd65: exp_neg_rom = 16'd4298;
            8'd66: exp_neg_rom = 16'd4166;
            8'd67: exp_neg_rom = 16'd4038;
            8'd68: exp_neg_rom = 16'd3914;
            8'd69: exp_neg_rom = 16'd3793;
            8'd70: exp_neg_rom = 16'd3676;
            8'd71: exp_neg_rom = 16'd3563;
            8'd72: exp_neg_rom = 16'd3454;
            8'd73: exp_neg_rom = 16'd3347;
            8'd74: exp_neg_rom = 16'd3244;
            8'd75: exp_neg_rom = 16'd3145;
            8'd76: exp_neg_rom = 16'd3048;
            8'd77: exp_neg_rom = 16'd2954;
            8'd78: exp_neg_rom = 16'd2863;
            8'd79: exp_neg_rom = 16'd2775;
            8'd80: exp_neg_rom = 16'd2690;
            8'd81: exp_neg_rom = 16'd2607;
            8'd82: exp_neg_rom = 16'd2527;
            8'd83: exp_neg_rom = 16'd2449;
            8'd84: exp_neg_rom = 16'd2374;
            8'd85: exp_neg_rom = 16'd2301;
            8'd86: exp_neg_rom = 16'd2230;
            8'd87: exp_neg_rom = 16'd2161;
            8'd88: exp_neg_rom = 16'd2095;
            8'd89: exp_neg_rom = 16'd2030;
            8'd90: exp_neg_rom = 16'd1968;
            8'd91: exp_neg_rom = 16'd1907;
            8'd92: exp_neg_rom = 16'd1849;
            8'd93: exp_neg_rom = 16'd1792;
            8'd94: exp_neg_rom = 16'd1737;
            8'd95: exp_neg_rom = 16'd1683;
            8'd96: exp_neg_rom = 16'd1631;
            8'd97: exp_neg_rom = 16'd1581;
            8'd98: exp_neg_rom = 16'd1533;
            8'd99: exp_neg_rom = 16'd1485;
            8'd100: exp_neg_rom = 16'd1440;
            8'd101: exp_neg_rom = 16'd1395;
            8'd102: exp_neg_rom = 16'd1352;
            8'd103: exp_neg_rom = 16'd1311;
            8'd104: exp_neg_rom = 16'd1271;
            8'd105: exp_neg_rom = 16'd1231;
            8'd106: exp_neg_rom = 16'd1194;
            8'd107: exp_neg_rom = 16'd1157;
            8'd108: exp_neg_rom = 16'd1121;
            8'd109: exp_neg_rom = 16'd1087;
            8'd110: exp_neg_rom = 16'd1053;
            8'd111: exp_neg_rom = 16'd1021;
            8'd112: exp_neg_rom = 16'd990;
            8'd113: exp_neg_rom = 16'd959;
            8'd114: exp_neg_rom = 16'd930;
            8'd115: exp_neg_rom = 16'd901;
            8'd116: exp_neg_rom = 16'd873;
            8'd117: exp_neg_rom = 16'd846;
            8'd118: exp_neg_rom = 16'd820;
            8'd119: exp_neg_rom = 16'd795;
            8'd120: exp_neg_rom = 16'd771;
            8'd121: exp_neg_rom = 16'd747;
            8'd122: exp_neg_rom = 16'd724;
            8'd123: exp_neg_rom = 16'd702;
            8'd124: exp_neg_rom = 16'd680;
            8'd125: exp_neg_rom = 16'd659;
            8'd126: exp_neg_rom = 16'd639;
            8'd127: exp_neg_rom = 16'd619;
            8'd128: exp_neg_rom = 16'd600;
            8'd129: exp_neg_rom = 16'd582;
            8'd130: exp_neg_rom = 16'd564;
            8'd131: exp_neg_rom = 16'd546;
            8'd132: exp_neg_rom = 16'd530;
            8'd133: exp_neg_rom = 16'd513;
            8'd134: exp_neg_rom = 16'd498;
            8'd135: exp_neg_rom = 16'd482;
            8'd136: exp_neg_rom = 16'd467;
            8'd137: exp_neg_rom = 16'd453;
            8'd138: exp_neg_rom = 16'd439;
            8'd139: exp_neg_rom = 16'd426;
            8'd140: exp_neg_rom = 16'd412;
            8'd141: exp_neg_rom = 16'd400;
            8'd142: exp_neg_rom = 16'd387;
            8'd143: exp_neg_rom = 16'd376;
            8'd144: exp_neg_rom = 16'd364;
            8'd145: exp_neg_rom = 16'd353;
            8'd146: exp_neg_rom = 16'd342;
            8'd147: exp_neg_rom = 16'd331;
            8'd148: exp_neg_rom = 16'd321;
            8'd149: exp_neg_rom = 16'd311;
            8'd150: exp_neg_rom = 16'd302;
            8'd151: exp_neg_rom = 16'd292;
            8'd152: exp_neg_rom = 16'd283;
            8'd153: exp_neg_rom = 16'd275;
            8'd154: exp_neg_rom = 16'd266;
            8'd155: exp_neg_rom = 16'd258;
            8'd156: exp_neg_rom = 16'd250;
            8'd157: exp_neg_rom = 16'd242;
            8'd158: exp_neg_rom = 16'd235;
            8'd159: exp_neg_rom = 16'd228;
            8'd160: exp_neg_rom = 16'd221;
            8'd161: exp_neg_rom = 16'd214;
            8'd162: exp_neg_rom = 16'd207;
            8'd163: exp_neg_rom = 16'd201;
            8'd164: exp_neg_rom = 16'd195;
            8'd165: exp_neg_rom = 16'd189;
            8'd166: exp_neg_rom = 16'd183;
            8'd167: exp_neg_rom = 16'd177;
            8'd168: exp_neg_rom = 16'd172;
            8'd169: exp_neg_rom = 16'd167;
            8'd170: exp_neg_rom = 16'd162;
            8'd171: exp_neg_rom = 16'd157;
            8'd172: exp_neg_rom = 16'd152;
            8'd173: exp_neg_rom = 16'd147;
            8'd174: exp_neg_rom = 16'd143;
            8'd175: exp_neg_rom = 16'd138;
            8'd176: exp_neg_rom = 16'd134;
            8'd177: exp_neg_rom = 16'd130;
            8'd178: exp_neg_rom = 16'd126;
            8'd179: exp_neg_rom = 16'd122;
            8'd180: exp_neg_rom = 16'd118;
            8'd181: exp_neg_rom = 16'd115;
            8'd182: exp_neg_rom = 16'd111;
            8'd183: exp_neg_rom = 16'd108;
            8'd184: exp_neg_rom = 16'd104;
            8'd185: exp_neg_rom = 16'd101;
            8'd186: exp_neg_rom = 16'd98;
            8'd187: exp_neg_rom = 16'd95;
            8'd188: exp_neg_rom = 16'd92;
            8'd189: exp_neg_rom = 16'd89;
            8'd190: exp_neg_rom = 16'd86;
            8'd191: exp_neg_rom = 16'd84;
            8'd192: exp_neg_rom = 16'd81;
            8'd193: exp_neg_rom = 16'd79;
            8'd194: exp_neg_rom = 16'd76;
            8'd195: exp_neg_rom = 16'd74;
            8'd196: exp_neg_rom = 16'd72;
            8'd197: exp_neg_rom = 16'd69;
            8'd198: exp_neg_rom = 16'd67;
            8'd199: exp_neg_rom = 16'd65;
            8'd200: exp_neg_rom = 16'd63;
            8'd201: exp_neg_rom = 16'd61;
            8'd202: exp_neg_rom = 16'd59;
            8'd203: exp_neg_rom = 16'd58;
            8'd204: exp_neg_rom = 16'd56;
            8'd205: exp_neg_rom = 16'd54;
            8'd206: exp_neg_rom = 16'd52;
            8'd207: exp_neg_rom = 16'd51;
            8'd208: exp_neg_rom = 16'd49;
            8'd209: exp_neg_rom = 16'd48;
            8'd210: exp_neg_rom = 16'd46;
            8'd211: exp_neg_rom = 16'd45;
            8'd212: exp_neg_rom = 16'd43;
            8'd213: exp_neg_rom = 16'd42;
            8'd214: exp_neg_rom = 16'd41;
            8'd215: exp_neg_rom = 16'd40;
            8'd216: exp_neg_rom = 16'd38;
            8'd217: exp_neg_rom = 16'd37;
            8'd218: exp_neg_rom = 16'd36;
            8'd219: exp_neg_rom = 16'd35;
            8'd220: exp_neg_rom = 16'd34;
            8'd221: exp_neg_rom = 16'd33;
            8'd222: exp_neg_rom = 16'd32;
            8'd223: exp_neg_rom = 16'd31;
            8'd224: exp_neg_rom = 16'd30;
            8'd225: exp_neg_rom = 16'd29;
            8'd226: exp_neg_rom = 16'd28;
            8'd227: exp_neg_rom = 16'd27;
            8'd228: exp_neg_rom = 16'd26;
            8'd229: exp_neg_rom = 16'd26;
            8'd230: exp_neg_rom = 16'd25;
            8'd231: exp_neg_rom = 16'd24;
            8'd232: exp_neg_rom = 16'd23;
            8'd233: exp_neg_rom = 16'd23;
            8'd234: exp_neg_rom = 16'd22;
            8'd235: exp_neg_rom = 16'd21;
            8'd236: exp_neg_rom = 16'd21;
            8'd237: exp_neg_rom = 16'd20;
            8'd238: exp_neg_rom = 16'd19;
            8'd239: exp_neg_rom = 16'd19;
            8'd240: exp_neg_rom = 16'd18;
            8'd241: exp_neg_rom = 16'd18;
            8'd242: exp_neg_rom = 16'd17;
            8'd243: exp_neg_rom = 16'd17;
            8'd244: exp_neg_rom = 16'd16;
            8'd245: exp_neg_rom = 16'd16;
            8'd246: exp_neg_rom = 16'd15;
            8'd247: exp_neg_rom = 16'd15;
            8'd248: exp_neg_rom = 16'd14;
            8'd249: exp_neg_rom = 16'd14;
            8'd250: exp_neg_rom = 16'd13;
            8'd251: exp_neg_rom = 16'd13;
            8'd252: exp_neg_rom = 16'd12;
            8'd253: exp_neg_rom = 16'd12;
            8'd254: exp_neg_rom = 16'd12;
            8'd255: exp_neg_rom = 16'd11;
            default: exp_neg_rom = 16'd0;
        endcase
    endfunction

    function automatic logic signed [31:0] sig_q8(input logic signed [33:0] z);
        logic signed [33:0] s;
        begin
            s = 34'sd128 + (z >>> 2);
            if (s < 34'sd0)        sig_q8 = 32'sd0;
            else if (s > 34'sd256) sig_q8 = 32'sd256;
            else                   sig_q8 = s[31:0];
        end
    endfunction

    assign sfu_busy  = (state != ST_IDLE);
    assign rd_a_addr = rd_a_addr_r;
    assign rd_b_addr = rd_b_addr_r;
    assign wr_we     = wr_we_r || str_wr_we;
    assign wr_addr   = wr_addr_r;
    assign wr_data   = str_wr_we ? str_wr_data : wr_data_r;
    assign wr_stall  = wr_we_r && !wr_gnt;

`ifndef SYNTHESIS
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // reset
        end else begin
            if (wr_stall && ((rd_phase == RD_WAIT) || (rd_phase == RD_CAP))) begin
                $display("ERROR: tpu_sfu invariant violated: wr_stall asserted while read data is on its way!");
                $fatal(1);
            end
            if ((rd_a_re || rd_b_re) &&
                ((rd_a_addr_r !== (((state == ST_PASS3) && (active_op == SFU_SOFTMAX)) ? (reg_dst + {14'd0, idx, 2'b00}) : (reg_src_a + {14'd0, idx, 2'b00}))) ||
                 (rd_b_addr_r !== (reg_src_b + {14'd0, idx, 2'b00})))) begin
                $display("ERROR: tpu_sfu registered rd_addr mismatch state=%0d op=%0d idx=%0d", state, active_op, idx);
                $fatal(1);
            end
        end
    end
`endif

    // Pure flop-driven synchronous read enables (avoids input->output comb paths through wr_gnt)
    logic str_rd_re;
    assign str_rd_re = (state == ST_STREAM) && str_rd_more && (str_held != STR_DEPTH[2:0]);
    assign rd_a_re  = str_rd_re ||
                      ((rd_phase == RD_REQ) &&
                       ((state == ST_PASS1) || (state == ST_PASS2) || (state == ST_PASS3)));
    assign rd_b_re  = (str_rd_re && (active_op == SFU_RES_ADD)) ||
                      ((rd_phase == RD_REQ) && (state == ST_PASS3) && (active_op == SFU_LAYERNORM));

    // Write-address lookahead (rd_a_addr/rd_b_addr are pure flop outputs rd_a_addr_r/rd_b_addr_r)
    logic [31:0] byte_off;
    logic [31:0] next_wr_addr;
    assign byte_off = {14'd0, idx, 2'b00};

    always @* begin
        next_wr_addr = reg_dst + byte_off;
    end

    // Combinational element arithmetic & shared Radix-4 step logic (all driven from registered flops)
    logic signed [31:0] a_s, b_s, zp_s, d_ln, eps_s;
    logic signed [33:0] z_gelu, rq_val;
    logic signed [32:0] sm_diff;
    logic [31:0] rq_clamped;
    logic [7:0]  lut_idx;
    logic [15:0] lut_e;
    logic [31:0] d_ln_abs, inv_abs, sig_v;
    logic [33:0] mul_3a, mul_pp, mul_sum;
    logic [63:0] mul_u64;
    logic signed [39:0] mul_s40;
    logic signed [31:0] div_mean_val;
    logic [63:0] div_var_val;
    // 2x32-bit carry-select 64-bit adder & negator (cuts 64-bit ripple carry in half for 28 ns closure)
    logic [63:0] acc_add_b, acc_add_res, acc_neg_res;
    logic [32:0] acc_lo_sum, acc_neg_lo;
    logic [31:0] acc_hi_c0, acc_hi_c1, acc_neg_hi_c0, acc_neg_hi_c1;

    assign a_s   = $signed(a_reg);
    assign b_s   = b_reg;
    assign zp_s  = {{24{reg_param[15]}}, reg_param[15:8]};
    assign eps_s = (reg_param[23:16] == 8'd0) ? 32'sd1 : {24'd0, reg_param[23:16]};

    always @* begin
        acc_add_b     = (state == ST_PASS1) ? {{32{a_s[31]}}, a_s} : {mul_hi, mul_lo};
        acc_lo_sum    = {1'b0, accum64[31:0]} + {1'b0, acc_add_b[31:0]};
        acc_hi_c0     = accum64[63:32] + acc_add_b[63:32];
        acc_hi_c1     = accum64[63:32] + acc_add_b[63:32] + 32'd1;
        acc_add_res   = {acc_lo_sum[32] ? acc_hi_c1 : acc_hi_c0, acc_lo_sum[31:0]};

        acc_neg_lo    = {1'b0, ~accum64[31:0]} + 33'd1;
        acc_neg_hi_c0 = ~accum64[63:32];
        acc_neg_hi_c1 = ~accum64[63:32] + 32'd1;
        acc_neg_res   = {acc_neg_lo[32] ? acc_neg_hi_c1 : acc_neg_hi_c0, acc_neg_lo[31:0]};

        rq_val = {{2{a_s[31]}}, (a_s >>> reg_param[4:0])} + {{2{zp_s[31]}}, zp_s};
        if (rq_val > 34'sd127)       rq_clamped = 32'd127;
        else if (rq_val < -34'sd128) rq_clamped = 32'hFFFFFF80;
        else                         rq_clamped = rq_val[31:0];

        z_gelu = {{2{a_s[31]}}, a_s} + {{2{a_s[31]}}, (a_s >>> 1)} + {{2{a_s[31]}}, (a_s >>> 3)};
        d_ln   = a_s - ln_mean;

        sm_diff = {sm_max[31], sm_max} - {a_s[31], a_s};
        if (sm_diff < 33'sd0)         lut_idx = 8'd0;
        else if (sm_diff > 33'sd2040) lut_idx = 8'd255;
        else                          lut_idx = sm_diff[10:3];
        lut_e = exp_neg_rom(sm_lut_idx_r);

        d_ln_abs = d_ln[31] ? $unsigned(-d_ln) : $unsigned(d_ln);
        inv_abs  = ln_inv_std_q8[31] ? $unsigned(-ln_inv_std_q8) : $unsigned(ln_inv_std_q8);
        sig_v    = (active_op == SFU_GELU) ? $unsigned(sig_q8(z_gelu)) : $unsigned(sig_q8({{2{a_s[31]}}, a_s}));

        // Shared Radix-4 unsigned shift-add multiplier combinational step
        mul_3a = {2'b00, mul_a} + {1'b0, mul_a, 1'b0};
        case (mul_lo[1:0])
            2'b00: mul_pp = 34'd0;
            2'b01: mul_pp = {2'b00, mul_a};
            2'b10: mul_pp = {1'b0, mul_a, 1'b0};
            default: mul_pp = mul_3a;
        endcase
        mul_sum = {2'b00, mul_hi} + mul_pp;

        mul_u64 = {mul_hi, mul_lo};
        mul_s40 = mul_neg ? -$signed(mul_u64[39:0]) : $signed(mul_u64[39:0]);

        // Registered divider finalization helpers (moved out of always_ff)
        div_mean_val = div_neg ? -$signed(div_quot[31:0]) : $signed(div_quot[31:0]);
        div_var_val  = div_quot + {32'd0, eps_s};
    end

    // Sequential restoring divider & sqrt combinational trial signals
    logic [64:0] div_trial;
    logic [63:0] div_next_rem, div_next_quot;
    logic [63:0] sqrt_next_rem;
    logic [33:0] sqrt_trial;
    logic [31:0] sqrt_next_root;

    always @* begin
        div_trial = {div_rem, div_quot[63]};
        if (div_trial >= {1'b0, div_den}) begin
            div_next_rem  = div_trial[63:0] - div_den;
            div_next_quot = {div_quot[62:0], 1'b1};
        end else begin
            div_next_rem  = div_trial[63:0];
            div_next_quot = {div_quot[62:0], 1'b0};
        end

        sqrt_next_rem = {sqrt_rem[61:0], sqrt_rad[63:62]};
        sqrt_trial    = {sqrt_root, 2'b01};
        if (sqrt_next_rem >= {30'd0, sqrt_trial}) begin
            sqrt_next_root = {sqrt_root[30:0], 1'b1};
        end else begin
            sqrt_next_root = {sqrt_root[30:0], 1'b0};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            sfu_done      <= 1'b0;
            reg_src_a     <= 32'd0;
            reg_src_b     <= 32'd0;
            reg_dst       <= 32'd0;
            reg_len       <= 16'd16;
            reg_param     <= 32'h00010000; // eps=1, zp=0, shift=0
            reg_stat0     <= 32'sd0;
            reg_stat1     <= 32'sd0;
            active_op     <= 3'd0;
            idx           <= 16'd0;
            accum64       <= 64'sd0;
            sm_max        <= -32'sd2147483648;
            sm_exp_sum    <= 32'd0;
            sm_recip_q15  <= 32'd0;
            ln_mean       <= 32'sd0;
            ln_inv_std_q8 <= 32'sd256;
            div_rem       <= 64'd0;
            div_quot      <= 64'd0;
            div_den       <= 64'd1;
            div_neg       <= 1'b0;
            div_cnt       <= 6'd0;
            div_next_op   <= 2'd0;
            sqrt_rad      <= 64'd0;
            sqrt_rem      <= 64'd0;
            sqrt_root     <= 32'd0;
            sqrt_cnt      <= 5'd0;
            mul_a         <= 32'd0;
            mul_hi        <= 32'd0;
            mul_lo        <= 32'd0;
            mul_neg       <= 1'b0;
            op_err        <= 1'b0;
            str_rd_more   <= 1'b0;
            str_held      <= 3'd0;
            str_v0        <= 1'b0;
            str_v1        <= 1'b0;
            str_v2        <= 1'b0;
            str_v3        <= 1'b0;
            str_x         <= 32'sd0;
            str_f         <= 9'd0;
            str_wr_idx    <= 16'd0;
            mul_cnt       <= 4'd0;
            mul_mode      <= 2'd0;
            a_reg         <= 32'd0;
            b_reg         <= 32'sd0;
            rd_phase      <= RD_REQ;
            sm_lut_valid  <= 1'b0;
            sm_lut_idx_r  <= 8'd0;
            wr_we_r       <= 1'b0;
            wr_addr_r     <= 32'd0;
            wr_data_r     <= 32'd0;
            rd_a_addr_r   <= 32'd0;
            rd_b_addr_r   <= 32'd0;
        end else begin
            // Ignore configuration writes while SFU is busy to prevent mid-op corruption
            if (mmio_we && (state == ST_IDLE)) begin
                case (mmio_addr)
                    6'h00: reg_src_a <= mmio_wdata;
                    6'h04: reg_src_b <= mmio_wdata;
                    6'h08: reg_dst   <= mmio_wdata;
                    6'h0C: reg_len   <= mmio_wdata[15:0];
                    6'h10: reg_param <= mmio_wdata;
                    6'h14: begin
                        if (mmio_wdata[0]) begin
                            sfu_done     <= 1'b0;
                            active_op    <= mmio_wdata[3:1];
                            idx          <= 16'd0;
                            rd_a_addr_r  <= reg_src_a;
                            rd_b_addr_r  <= reg_src_b;
                            accum64      <= 64'sd0;
                            sm_max       <= -32'sd2147483648;
                            sm_exp_sum   <= 32'd0;
                            rd_phase     <= RD_REQ;
                            sm_lut_valid <= 1'b0;
                            wr_addr_r    <= reg_dst;
                            str_wr_idx   <= 16'd0;
                            op_err       <= 1'b0;
                            if (reg_len == 16'd0) begin
                                sfu_done <= 1'b1;
                            end else if ((mmio_wdata[3:1] > SFU_REQUANT_I8) ||
                                         ((mmio_wdata[3:1] == SFU_SOFTMAX) && (reg_dst[31:21] == 11'h108))) begin
                                // No such operation, or Softmax into the packed view of the scratchpads:
                                // it has to read its intermediate values back, and the view cannot be read
                                sfu_done <= 1'b1;
                                op_err   <= 1'b1;
                            end else if ((mmio_wdata[3:1] == SFU_SOFTMAX) || (mmio_wdata[3:1] == SFU_LAYERNORM)) begin
                                state <= ST_PASS1;
                            end else begin
                                str_rd_more <= 1'b1;
                                state       <= ST_STREAM;
                            end
                        end
                    end
                    default: ;
                endcase
            end

            // The pipeline. It moves on every cycle, so it is outside of the part that waits for the write port
            str_v0   <= str_rd_fire;    // The SRAM reads
            str_v1   <= str_v0;         // Its output register holds the data
            str_v2   <= str_v1;         // a_reg, b_reg
            str_v3   <= str_v2;         // str_x, str_f
            str_held <= str_held + {2'd0, str_rd_fire} - {2'd0, str_wr_fire};
            if (str_v1) begin
                a_reg <= rd_a_data;
                b_reg <= $signed(rd_b_data);
            end
            if (str_v2) begin
                str_f <= 9'd256;
                case (active_op)
                    SFU_RES_ADD:    str_x <= a_s + b_s;
                    SFU_REQUANT_I8: str_x <= $signed(rq_clamped);
                    default: begin  str_x <= a_s; str_f <= sig_v[8:0]; end // GELU, SiLU
                endcase
            end
            if (str_rd_fire) begin
                idx         <= idx + 16'd1;
                rd_a_addr_r <= rd_a_addr_r + 32'd4;
                rd_b_addr_r <= rd_b_addr_r + 32'd4;
                if (idx + 16'd1 >= reg_len) str_rd_more <= 1'b0;
            end
            if (str_wr_fire) begin
                str_wr_idx <= str_wr_idx + 16'd1;
                wr_addr_r  <= wr_addr_r + 32'd4;
                if (str_wr_idx + 16'd1 >= reg_len) begin
                    sfu_done <= 1'b1;
                    state    <= ST_IDLE;
                end
            end

            // Hold pending write and freeze FSM if memory write port loses arbitration
            if (!wr_stall) begin
                wr_we_r <= 1'b0;

                case (state)
                    ST_IDLE, ST_STREAM: ;

                    ST_PASS1: begin
                        if (rd_phase == RD_REQ) begin
                            if (rd_gnt) rd_phase <= RD_WAIT;
                        end else if (rd_phase == RD_WAIT) begin
                            rd_phase <= RD_CAP;
                        end else if (rd_phase == RD_CAP) begin
                            a_reg    <= rd_a_data;
                            b_reg    <= $signed(rd_b_data);
                            rd_phase <= RD_EXEC;
                        end else begin
                            if ((active_op == SFU_SOFTMAX) && (idx == 16'd0 || a_s > sm_max)) begin
                                sm_max <= a_s;
                            end else if (active_op == SFU_LAYERNORM) begin
                                accum64 <= $signed(acc_add_res);
                            end

                            rd_phase <= RD_REQ;
                            if (idx + 16'd1 < reg_len) begin
                                idx         <= idx + 16'd1;
                                rd_a_addr_r <= rd_a_addr_r + 32'd4;
                                rd_b_addr_r <= rd_b_addr_r + 32'd4;
                            end else begin
                                idx <= 16'd0;
                                if (active_op == SFU_SOFTMAX) begin
                                    reg_stat0    <= (a_s > sm_max || idx == 16'd0) ? a_s : sm_max;
                                    sm_exp_sum   <= 32'd0;
                                    sm_lut_valid <= 1'b0;
                                    rd_a_addr_r  <= reg_src_a;
                                    rd_b_addr_r  <= reg_src_b;
                                    state        <= ST_PASS2;
                                end else begin
                                    state <= ST_PREP_MEAN;
                                end
                            end
                        end
                    end

                    ST_PREP_MEAN: begin
                        div_rem     <= 64'd0;
                        div_quot    <= accum64[63] ? acc_neg_res : $unsigned(accum64);
                        div_den     <= {48'd0, reg_len};
                        div_neg     <= accum64[63];
                        div_cnt     <= 6'd63;
                        div_next_op <= DIV_LN_MEAN;
                        state       <= ST_DIV;
                    end

                    ST_PASS2: begin
                        if (rd_phase == RD_REQ) begin
                            if (rd_gnt) rd_phase <= RD_WAIT;
                        end else if (rd_phase == RD_WAIT) begin
                            rd_phase <= RD_CAP;
                        end else if (rd_phase == RD_CAP) begin
                            a_reg        <= rd_a_data;
                            rd_phase     <= RD_EXEC;
                            sm_lut_valid <= 1'b0;
                        end else if (active_op == SFU_SOFTMAX) begin
                            if (!sm_lut_valid) begin
                                sm_lut_idx_r <= lut_idx;
                                sm_lut_valid <= 1'b1;
                            end else begin
                                sm_exp_sum   <= sm_exp_sum + {16'd0, lut_e};
                                wr_we_r      <= 1'b1;
                                wr_addr_r    <= next_wr_addr;
                                wr_data_r    <= {16'd0, lut_e};
                                rd_phase     <= RD_REQ;
                                sm_lut_valid <= 1'b0;
                                if (idx + 16'd1 < reg_len) begin
                                    idx         <= idx + 16'd1;
                                    rd_a_addr_r <= rd_a_addr_r + 32'd4;
                                    rd_b_addr_r <= rd_b_addr_r + 32'd4;
                                end else begin
                                    idx   <= 16'd0;
                                    state <= ST_PREP_P3;
                                end
                            end
                        end else begin
                            mul_a     <= d_ln_abs;
                            mul_lo    <= d_ln_abs;
                            mul_hi    <= 32'd0;
                            mul_neg   <= 1'b0;
                            mul_cnt   <= 4'd15;
                            mul_mode  <= MUL_LN_P2;
                            rd_phase  <= RD_REQ;
                            state     <= ST_MUL;
                        end
                    end

                    ST_PREP_P3: begin
                        if (active_op == SFU_SOFTMAX) begin
                            reg_stat1 <= $signed(sm_exp_sum);
                            if (sm_exp_sum != 32'd0) begin
                                div_rem     <= 64'd0;
                                div_quot    <= 64'd1073741824;
                                div_den     <= {32'd0, sm_exp_sum};
                                div_neg     <= 1'b0;
                                div_cnt     <= 6'd63;
                                div_next_op <= DIV_SM_RECIP;
                                state       <= ST_DIV;
                            end else begin
                                sm_recip_q15 <= 32'd32768;
                                rd_phase     <= RD_REQ;
                                rd_a_addr_r  <= reg_dst;
                                rd_b_addr_r  <= reg_src_b;
                                state        <= ST_PASS3;
                            end
                        end else begin
                            div_rem     <= 64'd0;
                            div_quot    <= $unsigned(accum64);
                            div_den     <= {48'd0, reg_len};
                            div_neg     <= 1'b0;
                            div_cnt     <= 6'd63;
                            div_next_op <= DIV_LN_VAR;
                            state       <= ST_DIV;
                        end
                    end

                    ST_DIV: begin
                        div_rem  <= div_next_rem;
                        div_quot <= div_next_quot;
                        if (div_cnt != 6'd0) begin
                            div_cnt <= div_cnt - 6'd1;
                        end else begin
                            state <= ST_DIV_FIN;
                        end
                    end

                    ST_DIV_FIN: begin
                        case (div_next_op)
                            DIV_LN_MEAN: begin
                                ln_mean     <= div_mean_val;
                                reg_stat0   <= div_mean_val;
                                accum64     <= 64'sd0;
                                rd_phase    <= RD_REQ;
                                rd_a_addr_r <= reg_src_a;
                                rd_b_addr_r <= reg_src_b;
                                state       <= ST_PASS2;
                            end
                            DIV_SM_RECIP: begin
                                sm_recip_q15 <= div_quot[31:0];
                                rd_phase     <= RD_REQ;
                                rd_a_addr_r  <= reg_dst;
                                rd_b_addr_r  <= reg_src_b;
                                state        <= ST_PASS3;
                            end
                            DIV_LN_VAR: begin
                                // A deviation of 2^24 or more: its inverse is 0 in any case, so the largest radicand will do
                                sqrt_rad  <= (|div_var_val[63:48]) ? 64'hFFFFFFFFFFFFFFFF : {div_var_val[47:0], 16'd0};
                                sqrt_rem  <= 64'd0;
                                sqrt_root <= 32'd0;
                                sqrt_cnt  <= 5'd31;
                                state     <= ST_SQRT;
                            end
                            DIV_LN_INV: begin
                                ln_inv_std_q8 <= $signed(div_quot[31:0]);
                                reg_stat1     <= $signed(div_quot[31:0]);
                                rd_phase      <= RD_REQ;
                                rd_a_addr_r   <= reg_src_a;
                                rd_b_addr_r   <= reg_src_b;
                                state         <= ST_PASS3;
                            end
                            default: begin
                                rd_phase    <= RD_REQ;
                                rd_a_addr_r <= reg_src_a;
                                rd_b_addr_r <= reg_src_b;
                                state       <= ST_PASS3;
                            end
                        endcase
                    end

                    ST_SQRT: begin
                        if (sqrt_next_rem >= {30'd0, sqrt_trial}) begin
                            sqrt_rem <= sqrt_next_rem - {30'd0, sqrt_trial};
                        end else begin
                            sqrt_rem <= sqrt_next_rem;
                        end
                        sqrt_root <= sqrt_next_root;
                        sqrt_rad  <= {sqrt_rad[61:0], 2'b00};
                        if (sqrt_cnt != 5'd0) begin
                            sqrt_cnt <= sqrt_cnt - 5'd1;
                        end else begin
                            if (sqrt_next_root != 32'd0) begin
                                div_rem     <= 64'd0;
                                div_quot    <= 64'd65536;
                                div_den     <= {32'd0, sqrt_next_root};
                                div_neg     <= 1'b0;
                                div_cnt     <= 6'd63;
                                div_next_op <= DIV_LN_INV;
                                state       <= ST_DIV;
                            end else begin
                                ln_inv_std_q8 <= 32'sd65535;
                                reg_stat1     <= 32'sd65535;
                                rd_phase      <= RD_REQ;
                                rd_a_addr_r   <= reg_src_a;
                                rd_b_addr_r   <= reg_src_b;
                                state         <= ST_PASS3;
                            end
                        end
                    end

                    ST_PASS3: begin
                        if (rd_phase == RD_REQ) begin
                            if (rd_gnt) rd_phase <= RD_WAIT;
                        end else if (rd_phase == RD_WAIT) begin
                            rd_phase <= RD_CAP;
                        end else if (rd_phase == RD_CAP) begin
                            a_reg    <= rd_a_data;
                            b_reg    <= $signed(rd_b_data);
                            rd_phase <= RD_EXEC;
                        end else if (active_op == SFU_SOFTMAX) begin
                            mul_a     <= a_reg;
                            mul_lo    <= sm_recip_q15;
                            mul_hi    <= 32'd0;
                            mul_neg   <= 1'b0;
                            mul_cnt   <= 4'd15;
                            mul_mode  <= MUL_SM_P3;
                            rd_phase  <= RD_REQ;
                            state     <= ST_MUL;
                        end else begin
                            mul_a     <= d_ln_abs;
                            mul_lo    <= inv_abs;
                            mul_hi    <= 32'd0;
                            mul_neg   <= d_ln[31] ^ ln_inv_std_q8[31];
                            mul_cnt   <= 4'd15;
                            mul_mode  <= MUL_LN_P3;
                            rd_phase  <= RD_REQ;
                            state     <= ST_MUL;
                        end
                    end

                    ST_MUL: begin
                        mul_hi <= mul_sum[33:2];
                        mul_lo <= {mul_sum[1:0], mul_lo[31:2]};
                        if (mul_cnt != 4'd0) begin
                            mul_cnt <= mul_cnt - 4'd1;
                        end else begin
                            state <= ST_MUL_WB;
                        end
                    end

                    ST_MUL_WB: begin
                        case (mul_mode)
                            MUL_LN_P2: begin
                                accum64 <= $signed(acc_add_res);
                                if (idx + 16'd1 < reg_len) begin
                                    idx         <= idx + 16'd1;
                                    rd_a_addr_r <= rd_a_addr_r + 32'd4;
                                    rd_b_addr_r <= rd_b_addr_r + 32'd4;
                                    rd_phase    <= RD_REQ;
                                    state       <= ST_PASS2;
                                end else begin
                                    idx   <= 16'd0;
                                    state <= ST_PREP_P3;
                                end
                            end
                            MUL_SM_P3: begin
                                wr_we_r   <= 1'b1;
                                wr_addr_r <= next_wr_addr;
                                wr_data_r <= mul_u64[46:15];
                                if (idx + 16'd1 < reg_len) begin
                                    idx         <= idx + 16'd1;
                                    rd_a_addr_r <= rd_a_addr_r + 32'd4;
                                    rd_b_addr_r <= rd_b_addr_r + 32'd4;
                                    rd_phase    <= RD_REQ;
                                    state       <= ST_PASS3;
                                end else begin
                                    idx   <= 16'd0;
                                    state <= ST_WR_DRAIN;
                                end
                            end
                            default: begin // MUL_LN_P3
                                wr_we_r   <= 1'b1;
                                wr_addr_r <= next_wr_addr;
                                wr_data_r <= $unsigned($signed(mul_s40[39:8]) + b_reg);
                                if (idx + 16'd1 < reg_len) begin
                                    idx         <= idx + 16'd1;
                                    rd_a_addr_r <= rd_a_addr_r + 32'd4;
                                    rd_b_addr_r <= rd_b_addr_r + 32'd4;
                                    rd_phase    <= RD_REQ;
                                    state       <= ST_PASS3;
                                end else begin
                                    idx   <= 16'd0;
                                    state <= ST_WR_DRAIN;
                                end
                            end
                        endcase
                    end

                    ST_WR_DRAIN: begin
                        sfu_done <= 1'b1;
                        state    <= ST_IDLE;
                    end

                    default: state <= ST_IDLE;
                endcase
            end
        end
    end

    always @* begin
        case (mmio_addr)
            6'h00: mmio_rdata = reg_src_a;
            6'h04: mmio_rdata = reg_src_b;
            6'h08: mmio_rdata = reg_dst;
            6'h0C: mmio_rdata = {16'd0, reg_len};
            6'h10: mmio_rdata = reg_param;
            6'h14: mmio_rdata = {29'd0, op_err, sfu_done, sfu_busy};
            6'h18: mmio_rdata = $unsigned(reg_stat0);
            6'h1C: mmio_rdata = $unsigned(reg_stat1);
            default: mmio_rdata = 32'd0;
        endcase
    end

endmodule : tpu_sfu

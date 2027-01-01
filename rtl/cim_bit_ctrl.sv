`timescale 1ns/1ps
// =============================================================================
// Module: cim_bit_ctrl
// Description: Controller of the in-memory block (cim_bit_macro, 128 x 128 cells
//              that store the weights and add up on the column wires).
//
//   result[o] = sum over 124 inputs i of x[i] * w[i][o],  16 outputs, all INT8
//
//   Column 8*o+j holds bit j of the weights of output o, row by row one input.
//   A product takes 8 steps, one per activation bit, highest bit first. Each
//   step counts the ones of all 128 columns at once.
//
// One step is 4 clock cycles (112 ns at 28 ns). Three stages overlap:
//   LOAD     words 0..3 of the next activation plane are chosen, and one cycle
//            later go into the first latches
//   CONVERT  cycle 0: rows change (first half), columns sample (second half),
//            then the ADCs run; the codes are stored at the end of cycle 3
//   ADD      two columns per output and cycle, in four short stages (count, correct,
//            weight bits, activation bits). Each end of the block works on its own
//            codes, because no wire can cross the block
// So a product takes 46 cycles, and a new one can start every 32.
//
// Pulses last half a clock cycle and have no glitches (see "Pulses" at the end):
//   cycle        |   0   |   1   |   2   |   3   |
//   UPD          |####   |       |       |       |   rows take their new values
//   PRE          |   ####|       |       |       |   sampling, 14 ns (needs 9)
//   PH           |       |       |#######|#######|   last two decisions, 28 ns after sampling (needs 23)
//   LE[0..3]     |   0000|   1111|   2222|   3333|   DIN changes in the middle of the cycle
//   codes stored |       |       |       |       *   84 ns after sampling (needs 53)
// The clock period has to be at least 23 ns.
//
// Weights: a row of 16 INT8 weights is four words, written straight from the
// DMA, plus one cycle for the word line.
//
// What the ADC needs, and who takes care:
//   - counts of at most 69: columns with more than 62 ones are stored inverted.
//     Software sets FLIP before it loads the weights. The block stores the
//     inverse and returns (ones in the plane) - (count).
//   - counts of at least 4: rows 124..127 are always on and always store ones.
//   - offset of every comparator: two trim bits in the block, whole counts in
//     OFFSET. Software measures them with the CAL mode (sw/lib/imc.c).
//
// What software or the bus can do at a bad moment:
//   - a start while the DMA still loads weights or activations waits until that
//     transfer has ended. A transfer that begins after the start belongs to the
//     next product and waits for this one
//   - a start with an incomplete row of weights is refused, a result that nobody
//     took in time is overwritten, and FLIP, TRIM and OFFSET take no writes while
//     the block is busy. All of this sets bit 3 of the status, and so does a write
//     behind the last row or the last activation, which is dropped
//   - a write to 0x04 also gives up an incomplete row and activations no product
//     has used
// =============================================================================
module cim_bit_ctrl (
    input  logic         clk,
    input  logic         rst_n,

    // Registers (base 0x4000_0500)
    input  logic         mmio_we,
    input  logic [7:0]   mmio_addr,
    input  logic [31:0]  mmio_wdata,
    output logic [31:0]  mmio_rdata,
    output logic         done,          // One cycle when a result is there

    // Writes of the DMA: 0x0000 + 16*i + 4*z weights 4z..4z+3 of input i, 0x1000 + 4*k activations 4k..4k+3
    input  logic         wr_req,
    input  logic [12:0]  wr_addr,
    input  logic [31:0]  wr_data,
    output logic         wr_gnt,
    input  logic         wr_busy,       // A transfer into the block is running, also between two of its words

    // Result reads of the SFU and the DMA (cim_result_window)
    input  logic         res_req,
    input  logic [3:0]   res_col,
    output logic         res_gnt,
    output logic [31:0]  res_data,
    input  logic         res_taken,     // The reader takes what is granted. If not, it will repeat the read

    // cim_bit_macro
    output logic         m_pre,
    output logic         m_ph,
    output logic [15:0]  m_tg0,
    output logic [15:0]  m_tg1,
    output logic [127:0] m_td,
    input  logic [1023:0] m_q,          // Column c, decision b: bit 8*c+b
    input  logic [127:0] m_eoc,
    output logic [31:0]  m_din,
    output logic [3:0]   m_le,
    output logic         m_upd,
    output logic [6:0]   m_wa,
    output logic         m_wle,
    output logic         m_we,
    output logic         m_wst,
    output logic [1:0]   m_wsel
);
    localparam int OUTS = 16, WORDS = 31;

    // =========================================================================
    // Registers
    //   0x00 write: [0] start, [1] add to the last result, [2] more products follow, [3] CAL, [6:4] column of CAL, [12:8] shift
    //        read:  [0] busy, [1] a start waits, [2] result not read yet, [3] a result, a start or a register write was lost, [4] an ADC did not finish
    //   0x04 write: clears [2] to [4], and gives up an incomplete row and activations that no product has used
    //   0x10..0x1C FLIP    one bit per column
    //   0x20..0x2C TRIM0, 0x30..0x3C TRIM1   write only, kept in the block
    //   0x40..0x7C OFFSET  one word per output, 4 bits per column, -8..7
    //   0x80..0xBC RESULT  read only, not shifted. Valid while the block is idle
    // =========================================================================
    logic         start_we, clr_we, trim_we, set_we, idle, w_busy;
    logic [127:0] flip;
    logic [31:0]  offs [0:OUTS-1];
    logic signed [31:0] acc [0:OUTS-1];

    logic         pend, p_add, p_more, p_cal;           // The product that waits for its start
    logic         p_rdy;                                // It is complete: the transfer that ran at the time of the start has ended
    logic         w_open;                               // A row of weights is not complete yet
    logic         refuse;
    logic [2:0]   p_cal_col;
    logic [4:0]   p_shift;
    logic         fresh, lost, eoc_miss;
    logic         start_now;

    assign start_we = mmio_we && (mmio_addr == 8'h00) && mmio_wdata[0];
    assign clr_we   = mmio_we && (mmio_addr == 8'h04);
    assign trim_we  = mmio_we && (mmio_addr[7:5] == 3'b001) && idle;
    assign set_we   = mmio_we && !mmio_addr[7] && (mmio_addr[6:4] != 3'd0);    // FLIP, TRIM, OFFSET
    assign refuse   = pend && w_open && !wr_busy;

    integer ri;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            flip      <= 128'd0;
            pend      <= 1'b0;
            p_rdy     <= 1'b0;
            {p_add, p_more, p_cal} <= 3'd0;
            p_cal_col <= 3'd0;
            p_shift   <= 5'd0;
            for (ri = 0; ri < OUTS; ri = ri + 1) offs[ri] <= 32'd0;
        end else begin
            if (mmio_we && idle) begin
                if (mmio_addr[7:4] == 4'h1) flip[32 * mmio_addr[3:2] +: 32] <= mmio_wdata;
                if (mmio_addr[7:6] == 2'b01) offs[mmio_addr[5:2]] <= mmio_wdata;
            end
            if (pend && !wr_busy) p_rdy <= 1'b1;
            if (start_now || refuse) {pend, p_rdy} <= 2'b00;
            if (start_we && (!pend || start_now)) begin
                pend      <= 1'b1;
                p_rdy     <= !wr_busy;
                p_add     <= mmio_wdata[1];
                p_more    <= mmio_wdata[2];
                p_cal     <= mmio_wdata[3];
                p_cal_col <= mmio_wdata[6:4];
                p_shift   <= mmio_wdata[12:8];
            end
        end
    end

    // Trim bits: word z holds columns 32z..32z+31, that is two groups below the array (2z, 2z+1) and two above it (8+2z, 9+2z)
    logic [31:0] td_p, td_n;
    logic [15:0] tg0_p, tg1_p;
    logic [15:0] trim_grp;
    assign trim_grp = 16'h0303 << {mmio_addr[3:2], 1'b0};
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            td_p  <= 32'd0;
            tg0_p <= 16'd0;
            tg1_p <= 16'd0;
        end else begin
            if (trim_we) td_p <= mmio_wdata;
            tg0_p <= (trim_we && !mmio_addr[4]) ? trim_grp : 16'd0;
            tg1_p <= (trim_we &&  mmio_addr[4]) ? trim_grp : 16'd0;
        end
    end

    // =========================================================================
    // Activations: two buffers of 31 words. The DMA fills one while the other is used. They change places when a product
    // starts. Words that were not written since then count as 0.
    // =========================================================================
    logic [31:0] act [0:63];                            // {buffer, word}, words 31 and 63 are not used
    logic [63:0] act_used;
    logic        side;                                  // Buffer in use; the DMA fills the other one
    logic        wr_act, wr_wgt, wr_bad;

    // A write behind the last row or the last activation is taken from the bus and dropped. It sets status bit 3, otherwise it would land in row 0
    assign wr_bad = wr_addr[12] ? (wr_addr[11:7] != 5'd0) : wr_addr[11];
    assign wr_act = wr_req && wr_gnt && !wr_bad &&  wr_addr[12] && (wr_addr[6:2] != 5'd31);
    assign wr_wgt = wr_req && wr_gnt && !wr_bad && !wr_addr[12];

    always_ff @(posedge clk) if (wr_act) act[{!side, wr_addr[6:2]}] <= wr_data;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            act_used <= 64'd0;
            side     <= 1'b0;
        end else if (start_now) begin
            side <= !side;                              // The buffer just used is the next one to fill
            if (side) act_used[63:32] <= 32'd0;
            else      act_used[31:0]  <= 32'd0;
        end else if (clr_we && !pend && !wr_busy) begin
            if (side) act_used[31:0]  <= 32'd0;
            else      act_used[63:32] <= 32'd0;
        end else if (wr_act) begin
            act_used[{!side, wr_addr[6:2]}] <= 1'b1;
        end
    end

    // =========================================================================
    // LOAD: lcnt = {step, word}. Plane 7 first
    // =========================================================================
    logic        l_on;
    logic [4:0]  lcnt;
    logic        l_end;
    logic        r_add, r_more, r_cal;                  // Settings of the product in the LOAD stage
    logic [2:0]  r_cal_col;
    logic [4:0]  r_shift;
    logic [31:0] plane_word;
    logic [31:0] load_word;
    logic        d_on, d_first, d_last;                 // The word chosen in the cycle before, on its way to DIN
    logic [1:0]  d_word;
    logic        d_add, d_more, d_cal;
    logic [2:0]  d_cal_col;
    logic [4:0]  d_shift;
    logic [31:0] d_data;
    logic [6:0]  d_pop;
    logic [6:0]  pop_l, pop_word;

    assign l_end     = l_on && (lcnt == 5'd31);
    assign start_now = p_rdy && !w_busy && (!l_on || l_end);

    integer wi, bi, pi;
    logic [31:0] w_sel;
    always @* begin
        plane_word = 32'd0;
        for (wi = 0; wi < 8; wi = wi + 1) begin
            w_sel = act_used[{side, lcnt[1:0], wi[2:0]}] ? act[{side, lcnt[1:0], wi[2:0]}] : 32'd0;
            for (bi = 0; bi < 4; bi = bi + 1) plane_word[4 * wi + bi] = w_sel[8 * bi + {29'd0, ~lcnt[4:2]}];
        end
        load_word = plane_word;
        if (lcnt[1:0] == 2'd3) load_word[31:28] = 4'hF;             // Rows 124..127 are always on
        pop_word = 7'd0;
        for (pi = 0; pi < 32; pi = pi + 1) pop_word = pop_word + {6'd0, plane_word[pi]};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            l_on <= 1'b0;
            lcnt <= 5'd0;
            {r_add, r_more, r_cal} <= 3'd0;
            r_cal_col <= 3'd0;
            r_shift   <= 5'd0;
            pop_l     <= 7'd0;
            {d_on, d_first, d_last} <= 3'd0;
            d_word    <= 2'd0;
        end else begin
            d_on    <= l_on;
            d_word  <= lcnt[1:0];
            d_first <= (lcnt[4:2] == 3'd0);
            d_last  <= l_end;
            if (d_on) pop_l <= ((d_word == 2'd0) ? 7'd0 : pop_l) + d_pop;
            if (start_now) begin
                l_on      <= 1'b1;
                lcnt      <= 5'd0;
                r_add     <= p_add;
                r_more    <= p_more;
                r_cal     <= p_cal;
                r_cal_col <= p_cal_col;
                r_shift   <= p_shift;
            end else if (l_on) begin
                l_on <= !l_end;
                lcnt <= lcnt + 5'd1;
            end
        end
    end
    always_ff @(posedge clk) if (l_on) begin
        d_data <= load_word;
        {d_add, d_more, d_cal, d_cal_col, d_shift} <= {r_add, r_more, r_cal, r_cal_col, r_shift};
        d_pop  <= pop_word;
    end

    // =========================================================================
    // CONVERT and ADD: the settings travel with the step
    // =========================================================================
    logic        c_on, s_on, c_first, c_last, s_first, s_last;
    logic [1:0]  ccnt, scnt;
    logic        c_add, c_more, c_cal, s_add, s_more, s_cal;
    logic [2:0]  c_cal_col, s_cal_col;
    logic [4:0]  c_shift, s_shift, res_shift;
    logic [6:0]  c_pop, s_pop;
    logic [1023:0] code;
    logic        c_new, s_new;

    assign c_new = d_on && (d_word == 2'd3);
    assign s_new = c_on && (ccnt == 2'd3);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {c_on, c_first, c_last, c_add, c_more, c_cal} <= 6'd0;
            {s_on, s_first, s_last, s_add, s_more, s_cal} <= 6'd0;
            ccnt      <= 2'd0;
            scnt      <= 2'd0;
            c_cal_col <= 3'd0;
            s_cal_col <= 3'd0;
            c_shift   <= 5'd0;
            s_shift   <= 5'd0;
            c_pop     <= 7'd0;
            s_pop     <= 7'd0;
        end else begin
            ccnt <= c_new ? 2'd0 : ccnt + 2'd1;
            scnt <= s_new ? 2'd0 : scnt + 2'd1;
            if (c_new) begin
                c_on      <= 1'b1;
                c_first   <= d_first;
                c_last    <= d_last;
                c_add     <= d_add;
                c_more    <= d_more;
                c_cal     <= d_cal;
                c_cal_col <= d_cal_col;
                c_shift   <= d_shift;
                c_pop     <= pop_l + d_pop;
            end else if (ccnt == 2'd3) c_on <= 1'b0;
            if (s_new) begin
                s_on      <= 1'b1;
                s_first   <= c_first;
                s_last    <= c_last;
                s_add     <= c_add;
                s_more    <= c_more;
                s_cal     <= c_cal;
                s_cal_col <= c_cal_col;
                s_shift   <= c_shift;
                s_pop     <= c_pop;
            end else if (scnt == 2'd3) s_on <= 1'b0;
        end
    end
    always_ff @(posedge clk) if (s_new) code <= m_q;

    // All ADCs ready? Every end of the block answers for itself, the status follows one cycle later
    logic [1:0] eoc_and, eoc_all;
    logic       s_chk;
    integer     ei;
    always @* begin
        eoc_and = 2'b11;
        for (ei = 0; ei < 128; ei = ei + 1) eoc_and[ei[1]] = eoc_and[ei[1]] & m_eoc[ei];
    end
    always_ff @(posedge clk) if (s_new) eoc_all <= eoc_and;
    always_ff @(posedge clk or negedge rst_n) if (!rst_n) s_chk <= 1'b0; else s_chk <= s_new;

    // ADD in stages: s counts, e corrects, t adds up the weight bits, u the activation bits
    logic        e_on, t_on, u_on, fin;                 // fin: psum is complete
    logic [1:0]  ecnt, tcnt;
    logic        e_first, e_last, e_add, e_more, e_cal, t_first, t_last, t_add, t_more, t_cal, u_first, u_last, u_add, u_more, u_cal, f_add, f_more;
    logic [2:0]  e_cal_col;
    logic [4:0]  e_shift, t_shift, u_shift, f_shift;
    logic [6:0]  e_pop;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) {e_on, t_on, u_on, fin} <= 4'd0;
        else        {e_on, t_on, u_on, fin} <= {s_on, e_on, t_on && (tcnt == 2'd3), u_on && u_last};
    end
    always_ff @(posedge clk) begin
        {ecnt, e_first, e_last, e_add, e_more, e_cal, e_shift} <= {scnt, s_first, s_last, s_add, s_more, s_cal, s_shift};
        {e_cal_col, e_pop}                                     <= {s_cal_col, s_pop};
        {tcnt, t_first, t_last, t_add, t_more, t_cal, t_shift} <= {ecnt, e_first, e_last, e_add, e_more, e_cal, e_shift};
        {u_first, u_last, u_add, u_more, u_cal, u_shift}       <= {t_first, t_last, t_add, t_more, t_cal, t_shift};
        {f_add, f_more, f_shift}                               <= {u_add, u_more, u_shift};
    end

    // Code of one column: the decisions with the weights of the ADC steps
    function automatic logic [6:0] weigh(input logic [7:0] q);
        weigh = {1'b0, q[7], 5'd0} + {2'd0, q[6], 4'd0} + {3'd0, q[5], 3'd0} + {4'd0, q[4], 1'b0, q[4]} + {5'd0, q[3], q[3]}
              + {5'd0, q[2], 1'b0} + {5'd0, q[1], 1'b0} + {6'd0, q[0]};
    endfunction
    // Count of one column: minus the four rows that are always on and the offset, and turned around if the column is stored
    // inverted. In CAL mode the plain code
    function automatic logic signed [8:0] count(input logic [6:0] c, input logic [3:0] off, input logic inv, input logic cal, input logic [6:0] pop);
        logic signed [8:0] n;
        n = $signed({2'b00, c}) - 9'sd4 - $signed({{5{off[3]}}, off});
        count = cal ? $signed({2'b00, c}) : inv ? $signed({2'b00, pop}) - n : n;
    endfunction

    logic signed [19:0] part [0:OUTS-1];                // One activation plane, all 8 weight bits
    logic signed [26:0] psum [0:OUTS-1];
    genvar o, h;
    generate
        for (o = 0; o < OUTS; o = o + 1) begin : g_out
            // The ADCs of weight bits 7 6 3 2 are above the array, those of 5 4 1 0 below it, and no wire can cross the
            // block. So each end counts and corrects its own codes, and only one sum per end leaves it. The ends take
            // turns: above, below, above, below
            logic signed [10:0] t_two [0:1];            // 0 while it is the turn of the other end
            logic signed [19:0] base;
            for (h = 0; h < 2; h = h + 1) begin : g_end // 1: above
                localparam bit ABOVE = (h == 1);
                localparam int LOW = 64 * o + 16 * h;   // Codes of weight bits 3 2 or 1 0; those of 7 6 or 5 4 are 32 further
                logic [6:0]         e_hi, e_lo;         // Higher and lower bit of the pair
                logic [2:0]         hi, lo;
                logic signed [8:0]  c_hi, c_lo;
                logic signed [10:0] two;
                assign hi   = {~ecnt[1], ABOVE, 1'b1};
                assign lo   = {~ecnt[1], ABOVE, 1'b0};
                assign c_hi = count(e_hi, offs[o][4 * hi +: 4], flip[8 * o + hi], e_cal, e_pop);
                assign c_lo = count(e_lo, offs[o][4 * lo +: 4], flip[8 * o + lo], e_cal, e_pop);
                always @* begin
                    if (e_cal)                          two = ((hi == e_cal_col) ? 11'(c_hi) : 11'sd0) + ((lo == e_cal_col) ? 11'(c_lo) : 11'sd0);
                    else if (ABOVE && !ecnt[1])         two = 11'(c_lo) - (11'(c_hi) <<< 1);              // Bit 7 counts negative
                    else                                two = 11'(c_lo) + (11'(c_hi) <<< 1);
                end
                always_ff @(posedge clk) begin
                    if (s_on && (scnt[0] != ABOVE)) begin
                        e_hi <= weigh(scnt[1] ? code[LOW + 8 +: 8] : code[LOW + 40 +: 8]);
                        e_lo <= weigh(scnt[1] ? code[LOW +: 8]     : code[LOW + 32 +: 8]);
                    end
                    if (e_on) t_two[h] <= (ecnt[0] != ABOVE) ? two : 11'sd0;
                end
            end
            assign base = (tcnt == 2'd0) ? 20'sd0 : part[o];
            always_ff @(posedge clk) begin
                if (t_on) part[o] <= (t_cal ? base : (base <<< 2)) + 20'($signed(t_two[0] | t_two[1]));
                if (u_on) begin
                    if (u_cal)        psum[o] <= u_first ? 27'(part[o]) : psum[o] + 27'(part[o]);
                    else if (u_first) psum[o] <= -27'(part[o]);                                      // So does activation bit 7
                    else              psum[o] <= (psum[o] <<< 1) + 27'(part[o]);
                end
            end
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n)   acc[o] <= 32'sd0;
                else if (fin) acc[o] <= f_add ? acc[o] + 32'(psum[o]) : 32'(psum[o]);
            end
        end
    endgenerate

    // =========================================================================
    // Result and status. A read of the window waits for a result that was not read yet, as long as one is on its way.
    // Taking the last output marks it as read.
    // =========================================================================
    logic running, computing, took_last;
    assign computing = l_on || d_on || c_on || s_on || e_on || t_on || u_on || fin;
    assign running   = pend || computing;
    assign idle      = !running && !w_busy;
    assign took_last = res_req && res_gnt && res_taken && (res_col == 4'd15);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {fresh, lost, eoc_miss, done} <= 4'd0;
            res_shift <= 5'd0;
        end else begin
            done    <= fin && !f_more;
            if (clr_we) {fresh, lost, eoc_miss} <= 3'd0;
            if (took_last) fresh <= 1'b0;
            if (fin) begin
                res_shift <= f_shift;
                if (fresh && !took_last) lost <= 1'b1;
                fresh <= !f_more;
            end
            if ((start_we && pend && !start_now) || refuse || (set_we && !idle) || (wr_req && wr_gnt && wr_bad)) lost <= 1'b1;
            if (s_chk && !(&eoc_all)) eoc_miss <= 1'b1;
        end
    end
    assign res_gnt  = res_req && (fresh || !running);
    assign res_data = $signed(acc[res_col]) >>> res_shift;

    // =========================================================================
    // Weights: words 0..3 of a row in this order, one per cycle, then the word line. While the bit lines are in use no
    // product starts, and while one runs no weights are taken.
    // =========================================================================
    logic        w_v, w_line;
    logic [31:0] w_data;
    logic [6:0]  w_row;
    logic [1:0]  w_z;
    // w_busy is WE. A flip-flop of its own: a glitch would connect all bit lines to ground
    // A waiting product that is complete owns the buffer and comes before new weights
    assign wr_gnt = wr_addr[12] ? !p_rdy : (!(w_v && (w_z == 2'd3)) && (w_open || !(p_rdy || computing)));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {w_v, w_line, w_open, w_busy} <= 4'd0;
            w_data <= 32'd0;
            w_row  <= 7'd0;
            w_z    <= 2'd0;
        end else begin
            w_v    <= wr_wgt;
            w_line <= w_v && (w_z == 2'd3);
            w_busy <= wr_wgt || w_open || (w_v && (w_z == 2'd3));
            if (clr_we && !wr_busy) w_open <= 1'b0;
            if (wr_wgt) begin
                w_open <= (wr_addr[3:2] != 2'd3);
                w_row  <= wr_addr[10:4];
                w_z    <= wr_addr[3:2];
                w_data <= (wr_addr[10:4] >= 7'd124) ? 32'hFFFF_FFFF : (wr_data ^ flip[32 * wr_addr[3:2] +: 32]);
            end
        end
    end
    // Input 32k+b sits in row 4b+k: the wires in the row drivers fit only this way
    assign m_wa   = {w_row[4:0], w_row[6:5]};
    assign m_wsel = w_z;
    assign m_we   = w_busy;

    // =========================================================================
    // Pulses. Every one has its own flip-flop p, so nothing can glitch.
    //   Second half of a cycle: p & ~clk. p changes just after the rising edge, when the gate is closed.
    //   First half: p & ~n, where n follows p at the falling edge. Never two cycles in a row.
    // DIN and TD change in the middle of a cycle, together with the start of the pulse that uses them, and stay for half a
    // cycle after its end. The address of a word line and the word of a write stay too, or change to what is written next.
    // =========================================================================
    logic        upd_p, upd_n, wle_n, pre_p, ph_p;
    logic [3:0]  le_p;
    logic [31:0] din_n;
    logic        le_open;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {upd_p, pre_p, ph_p} <= 3'd0;
            le_p <= 4'd0;
        end else begin
            upd_p <= c_new;
            pre_p <= c_new;
            ph_p  <= c_on && ((ccnt == 2'd1) || (ccnt == 2'd2));
            le_p  <= l_on ? (4'b0001 << lcnt[1:0]) : 4'd0;
        end
    end
    always_ff @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {upd_n, wle_n} <= 2'd0;
            din_n <= 32'd0;
            td_n  <= 32'd0;
        end else begin
            upd_n <= upd_p;
            wle_n <= w_line;
            din_n <= w_busy ? w_data : d_on ? d_data : 32'd0;
            td_n  <= td_p;
        end
    end

    // UPD ends when LE[0] opens. As in a flip-flop, the second latch has to be closed before the first one changes: LE waits
    // until UPD is low, and some delay gates more for the different wires in the block
    cim_bit_gap u_gap (.upd(m_upd), .open(le_open));

    assign m_upd  = upd_p & ~upd_n;
    assign m_wle  = w_line & ~wle_n;
    assign m_pre  = pre_p & ~clk;
    assign m_le   = le_p & {4{~clk & le_open}};
    assign m_wst  = w_v & ~clk;
    assign m_tg0  = tg0_p & {16{~clk}};
    assign m_tg1  = tg1_p & {16{~clk}};
    assign m_ph   = ph_p;
    assign m_din  = din_n;
    assign m_td   = {4{td_n}};

    always @* begin
        if (mmio_addr[7:6] == 2'b10)        mmio_rdata = acc[mmio_addr[5:2]];
        else if (mmio_addr[7:6] == 2'b01)   mmio_rdata = offs[mmio_addr[5:2]];
        else if (mmio_addr[7:4] == 4'h1)    mmio_rdata = flip[32 * mmio_addr[3:2] +: 32];
        else if (mmio_addr[7:2] == 6'd0)    mmio_rdata = {27'd0, eoc_miss, lost, fresh, pend, running || w_busy};
        else                                mmio_rdata = 32'd0;
    end
endmodule : cim_bit_ctrl

// =============================================================================
// Module: cim_bit_gap
// Description: High a while after UPD has gone low, low at once when UPD rises.
// =============================================================================
module cim_bit_gap (
    input  logic upd,
    output logic open
);
`ifdef SYNTHESIS
    logic d1, d2;
    (* keep *) sky130_fd_sc_hd__dlygate4sd3_1 u_d1 (.A(upd), .X(d1));
    (* keep *) sky130_fd_sc_hd__dlygate4sd3_1 u_d2 (.A(d1),  .X(d2));
    assign open = ~(upd | d1 | d2);
`else
    logic late;
    initial late = 1'b0;
    always @(upd) late <= #0.7 upd;
    assign open = ~(upd | late);
`endif
endmodule : cim_bit_gap

`timescale 1ns/1ps
// =============================================================================
// Controller of the in-memory block together with the model of the block, against
// plain arithmetic: random weights and activations, extreme values, partly filled
// buffers, products back to back and added up, loading while computing, trims and
// calibration with random comparator offsets. At the end what software can do wrong
// or the bus can do at a bad moment: the results have to be right or a flag set.
//   -Ptb_cim_bit_ctrl.OFF=0.86   random offsets (counts), found by the calibration
//   -Ptb_cim_bit_ctrl.PERIOD=23  shortest clock period
//   -Ptb_cim_bit_ctrl.STOP=50    percent of the cycles in which the clock stands still (low), to shake the timing
// =============================================================================
module tb_cim_bit_ctrl;
    parameter real PERIOD = 28.0, OFF = 0.0, NOISE = 0.0, T_CONV = 55.0;
    parameter integer SEED = 1, PRODUCTS = 60, STOP = 0;
    logic clk = 0, rst_n = 0;
    logic free = 0, run = 1;                    // Free running clock; run changes while it is low, as in a clock gate
    integer stop_seed = 5;
    always #(PERIOD / 2) free = ~free;
    always @(negedge free) run <= #1 ($unsigned($random(stop_seed)) % 100) >= STOP;
    always @(free) clk = free & run;

    logic         mmio_we = 0, wr_req = 0, res_req = 0, done, wr_gnt, res_gnt;
    logic [7:0]   mmio_addr = 0;
    logic [31:0]  mmio_wdata = 0, mmio_rdata, wr_data = 0, res_data;
    logic [12:0]  wr_addr = 0;
    logic [3:0]   res_col = 0;
    logic         pre, ph, upd, wle, we, wst;
    logic [15:0]  tg0, tg1;
    logic [127:0] td, eoc, eoc_off = 0;         // eoc_off: these ADCs never report that they are done
    logic [1023:0] q;
    logic [31:0]  din;
    logic         wr_busy = 0, res_taken = 1;   // A DMA transfer into the block runs; the reader takes what is granted
    logic [3:0]   le;
    logic [6:0]   wa;
    logic [1:0]   wsel;

    cim_bit_ctrl u_ctl (.clk(clk), .rst_n(rst_n), .mmio_we(mmio_we), .mmio_addr(mmio_addr), .mmio_wdata(mmio_wdata), .mmio_rdata(mmio_rdata), .done(done),
        .wr_req(wr_req), .wr_addr(wr_addr), .wr_data(wr_data), .wr_gnt(wr_gnt),
`ifndef OLD_PORTS
        .wr_busy(wr_busy), .res_taken(res_taken),
`endif
        .res_req(res_req), .res_col(res_col), .res_gnt(res_gnt), .res_data(res_data),
        .m_pre(pre), .m_ph(ph), .m_tg0(tg0), .m_tg1(tg1), .m_td(td), .m_q(q), .m_eoc(eoc & ~eoc_off), .m_din(din), .m_le(le), .m_upd(upd), .m_wa(wa), .m_wle(wle), .m_we(we), .m_wst(wst), .m_wsel(wsel));
    cim_bit_macro #(.T_CONV(T_CONV), .OFF_SIG(OFF), .NOISE(NOISE), .SEED(SEED)) u_mac (.PRE({16{pre}}), .PH({16{ph}}), .TG0(tg0), .TG1(tg1), .TD(td), .Q(q), .EOC(eoc),
        .DIN(din), .LE(le), .UPD(upd), .WA(wa), .WLE(wle), .WE(we), .WST(wst), .WSEL(wsel));

    integer errors = 0, checks = 0, seed = 77, i, j, o, n, t, z, r, b, wrong_by_one = 0;
    logic signed [7:0]  w [0:123][0:15];
    logic signed [7:0]  x [0:123];
    logic signed [31:0] want [0:15], want2 [0:15], got [0:15];
    localparam integer FAST = 22;
    logic signed [31:0] fast [0:16*FAST-1];
    logic [127:0]       flip;
    logic [31:0]        d;

    // Inputs change just after the clock edge, like those of a flip-flop
    task sync; begin @(posedge clk); #0.5; end endtask
    task reg_wr(input [7:0] a, input [31:0] v); begin mmio_we = 1; mmio_addr = a; mmio_wdata = v; sync; mmio_we = 0; end endtask
    task reg_rd(input [7:0] a, output [31:0] v); begin mmio_addr = a; #1 v = mmio_rdata; end endtask
    task bus_wr(input [12:0] a, input [31:0] v); begin
        wr_req = 1; wr_addr = a; wr_data = v; #1;
        while (!wr_gnt) begin sync; #1; end
        sync; wr_req = 0;
    end endtask
    task wait_idle; begin reg_rd(0, d); while (d[0]) begin sync; reg_rd(0, d); end end endtask
    task read_all(input integer shift, input integer which);
        for (o = 0; o < 16; o = o + 1) begin
            res_req = 1; res_col = o[3:0]; #1;
            while (!res_gnt) begin sync; #1; end
            got[o] = res_data; checks = checks + 1;
            if (got[o] !== ((which ? want2[o] : want[o]) >>> shift)) begin
                errors = errors + 1;
                if (errors < 12) $display("ERROR: output %0d: %0d instead of %0d", o, got[o], (which ? want2[o] : want[o]) >>> shift);
            end
            sync; res_req = 0;
        end
    endtask
    function signed [7:0] rnd(input integer kind);
        case (kind)
            0:       rnd = $random(seed);
            1:       rnd = ($random(seed) & 1) ? 8'sh80 : 8'sh7F;
            2:       rnd = ($random(seed) & 7) ? 8'sd0 : $random(seed);
            3:       rnd = -8'sd1;
            default: rnd = 8'sh80;
        endcase
    endfunction
    task load_weights(input integer kind, input integer gaps); begin
        for (i = 0; i < 124; i = i + 1) for (o = 0; o < 16; o = o + 1) w[i][o] = rnd(kind);
        for (j = 0; j < 128; j = j + 1) begin
            n = 0; for (i = 0; i < 124; i = i + 1) n = n + w[i][j / 8][j % 8];
            flip[j] = (n > 62);
        end
        wait_idle;
        for (z = 0; z < 4; z = z + 1) reg_wr(8'h10 + 4 * z, flip[32 * z +: 32]);
        for (i = 0; i < 128; i = i + 1) for (z = 0; z < 4; z = z + 1) begin
            if (gaps && ($random(seed) & 3) == 0) repeat (1 + ($random(seed) & 3)) sync;
            bus_wr(16 * i + 4 * z, (i < 124) ? {w[i][4*z+3], w[i][4*z+2], w[i][4*z+1], w[i][4*z]} : $random(seed));
        end
    end endtask
    // count: activations that are written, the rest has to count as 0. Whole words
    task load_acts(input integer kind, input integer count, input integer gaps); begin
        for (i = 0; i < 124; i = i + 1) x[i] = (i < count) ? rnd(kind) : 8'sd0;
        for (i = 0; i < count; i = i + 4) begin
            if (gaps && ($random(seed) & 3) == 0) sync;
            bus_wr(13'h1000 + i, {x[i+3], x[i+2], x[i+1], x[i]});
        end
    end endtask
    task reckon(input integer add, input integer which); begin
        for (o = 0; o < 16; o = o + 1) begin
            t = 0; for (i = 0; i < 124; i = i + 1) t = t + x[i] * w[i][o];
            if (which) want2[o] = t + (add ? want2[o] : 0); else want[o] = t + (add ? want[o] : 0);
        end
    end endtask

    // The offset of every comparator from known counts: the codes of all four trim settings, about a quarter count apart, are added up. A trim lowers
    // the code, so without noise this sum is floor(4 * offset - 1) and shows the offset to a quarter count. In units of a quarter: sum + 1 = 4 * whole + trim.
    integer up, best_t [0:127], best_o [0:127];
    task calibrate; begin
        wait_idle;                                          // Registers take no writes while the block is busy
        for (z = 0; z < 4; z = z + 1) reg_wr(8'h10 + 4 * z, 0);
        for (i = 0; i < 128; i = i + 1) for (z = 0; z < 4; z = z + 1) bus_wr(16 * i + 4 * z, 32'hFFFFFFFF);
        for (b = 0; b < 8; b = b + 1) begin
            for (t = 0; t < 4; t = t + 1) begin
                wait_idle;
                for (z = 0; z < 4; z = z + 1) begin reg_wr(8'h20 + 4 * z, {32{t[0]}}); reg_wr(8'h30 + 4 * z, {32{t[1]}}); end
                for (r = 0; r < 8; r = r + 1) begin         // 4 + 8 r ones in every plane
                    for (i = 0; i < 2 * r; i = i + 1) bus_wr(13'h1000 + 4 * i, 32'hFFFFFFFF);
                    reg_wr(8'h00, 32'h9 | ((t + r != 0) ? 2 : 0) | 4 | (b << 4));
                    reg_rd(0, d); while (d[1]) begin sync; reg_rd(0, d); end
                end
            end
            wait_idle;
            for (o = 0; o < 16; o = o + 1) begin
                reg_rd(8'h80 + 4 * o, d);
                up = d - 4 * 8 * (8 * 4 + 8 * 28);          // 64 conversions per setting
                up = (up + 64 * 1000 + 63) / 64 - 1000;     // Rounded up
                t = (1001 + up) % 4;
                r = (up + 1 - t) / 4;                       // Divides without rest
                best_t[8 * o + b] = t; best_o[8 * o + b] = r;
            end
        end
        for (z = 0; z < 4; z = z + 1) begin
            for (i = 0; i < 32; i = i + 1) d[i] = best_t[32 * z + i][0]; reg_wr(8'h20 + 4 * z, d);
            for (i = 0; i < 32; i = i + 1) d[i] = best_t[32 * z + i][1]; reg_wr(8'h30 + 4 * z, d);
        end
        for (o = 0; o < 16; o = o + 1) begin for (i = 0; i < 8; i = i + 1) d[4 * i +: 4] = best_o[8 * o + i][3:0]; reg_wr(8'h40 + 4 * o, d); end
    end endtask

    integer p, k, c0, c1, cyc = 0, stall, early;
    always @(posedge clk) cyc = cyc + 1;
    initial begin
        repeat (3) sync; rst_n = 1; repeat (2) sync;
        if (OFF != 0.0) calibrate;
        else for (z = 0; z < 8; z = z + 1) reg_wr(8'h20 + 4 * z, 32'd0);
        reg_wr(8'h04, 0);

        // One product at a time: all kinds of weights and activations, reads that wait for the result
        for (k = 0; k < 5; k = k + 1) begin
            load_weights(k, k & 1);
            for (p = 0; p < PRODUCTS / 5; p = p + 1) begin
                load_acts(p % 5, ($random(seed) & 1) ? 4 * (1 + ($random(seed) & 15)) : 124, p & 1); reckon(0, 0);
                c0 = cyc; reg_wr(8'h00, 1 | ((p % 7) << 8)); read_all(p % 7, 0);
                if (p == 0 && k == 0) $display("one product and its 16 results: %0d cycles", cyc - c0);
            end
        end
        // Trims in every state: they must not matter without offsets, and every bit has to reach its own column
        if (OFF == 0.0) begin
            for (z = 0; z < 4; z = z + 1) begin reg_wr(8'h20 + 4 * z, 32'h12345678 * (z + 1)); reg_wr(8'h30 + 4 * z, 32'h9ABCDEF1 * (z + 3)); end
            repeat (2) sync;
            for (z = 0; z < 4; z = z + 1) begin
                d = 32'h12345678 * (z + 1); if (u_mac.tr0[32 * z +: 32] !== d) begin errors = errors + 1; $display("ERROR: trim 0, word %0d", z); end
                d = 32'h9ABCDEF1 * (z + 3); if (u_mac.tr1[32 * z +: 32] !== d) begin errors = errors + 1; $display("ERROR: trim 1, word %0d", z); end
            end
            for (z = 0; z < 8; z = z + 1) reg_wr(8'h20 + 4 * z, 32'd0);
        end
        // A sum of three products gives one result; shift of the last one
        load_weights(0, 0);
        load_acts(0, 124, 0); reckon(0, 0); reg_wr(8'h00, 32'h5);
        load_acts(0, 124, 0); reckon(1, 0); reg_wr(8'h00, 32'h7);
        load_acts(1, 124, 0); reckon(1, 0); reg_wr(8'h00, 32'h303); read_all(3, 0);
        // Products as fast as possible: the activations of the next one are loaded while one runs, and the results of one are read
        // while the next runs
        fork
            for (p = 0; p < FAST; p = p + 1) begin
                load_acts(0, 124, 0); reckon(0, 0);
                for (o = 0; o < 16; o = o + 1) fast[16 * p + o] = want[o] >>> (p % 5);
                reg_rd(0, d); while (d[1]) begin sync; reg_rd(0, d); end
                if (p == 1) c0 = cyc; if (p == FAST - 1) c1 = cyc;
                reg_wr(8'h00, 1 | ((p % 5) << 8));
            end
            read_fast;
        join
        $display("products back to back: %0d cycles each", (c1 - c0) / (FAST - 2));
        // Weights that arrive during a product wait, a start during a write waits
        load_weights(0, 1); load_acts(0, 124, 0); reckon(0, 0); reg_wr(8'h00, 1);
        wr_busy = 1; c0 = cyc; bus_wr(16 * 3, {w[3][3], w[3][2], w[3][1], w[3][0]}); if (cyc - c0 < 30) begin errors = errors + 1; $display("ERROR: weights written during a product"); end
        for (i = 0; i < 124; i = i + 4) bus_wr(13'h1000 + i, {x[i+3], x[i+2], x[i+1], x[i]});
        read_all(0, 0);
        reg_wr(8'h00, 1); repeat (20) sync;
        for (z = 1; z < 4; z = z + 1) bus_wr(16 * 3 + 4 * z, {w[3][4*z+3], w[3][4*z+2], w[3][4*z+1], w[3][4*z]});
        wr_busy = 0; read_all(0, 0);
        reg_rd(0, d); if (d[4:0] !== 5'd0) begin errors = errors + 1; $display("ERROR: status %b", d[4:0]); end
        // Flags: a second waiting start, a result that nobody read
        reg_wr(8'h00, 1); reg_wr(8'h00, 1); sync; reg_wr(8'h00, 1); reg_rd(0, d); if (!d[3]) begin errors = errors + 1; $display("ERROR: lost start not reported"); end
        wait_idle; reg_wr(8'h04, 0); reg_rd(0, d); if (d[4:0] !== 5'd0) begin errors = errors + 1; $display("ERROR: status not cleared"); end
        reg_wr(8'h00, 1); wait_idle; reg_wr(8'h00, 1); wait_idle; reg_rd(0, d); if (d[4:0] !== 5'b01100) begin errors = errors + 1; $display("ERROR: lost result not reported, status %b", d[4:0]); end
        // One ADC that does not finish has to be noticed, whichever it is
        for (i = 0; i < 128; i = i + 1) begin
            eoc_off = 128'd1 << i; reg_wr(8'h00, 1); wait_idle; reg_rd(0, d); eoc_off = 0;
            if (!d[4]) begin errors = errors + 1; $display("ERROR: ADC %0d did not finish, not reported", i); end
            reg_wr(8'h04, 0);
        end
        reg_wr(8'h00, 1); wait_idle; reg_rd(0, d); if (d[4]) begin errors = errors + 1; $display("ERROR: ADC error reported without a reason"); end

        // ---------------------------------------------------------------------
        // Faults of the first version. All of these have to give right results or a flag, never neither
        // ---------------------------------------------------------------------
        // The vector unit repeats a read when its other port gets no grant, here at output 15 while the next product runs
        reg_wr(8'h04, 0);
        for (k = 0; k < 4; k = k + 1) begin
            stall = (k == 0) ? 1 : (k == 1) ? 5 : (k == 2) ? 12 : 60;
            two_products;
            take_all(0, 15, 0);
            hold_read(15, stall);
            reg_rd(0, d);
            if (d[3] !== (stall == 60)) fail("repeated read, flag", stall);
            if (!d[3]) begin take_all(15, 16, 0); take_all(0, 16, 1); end
            wait_idle; reg_rd(0, d); if (!d[3] && d[2]) fail("repeated read, a result is left", stall);
            reg_wr(8'h04, 0);
        end
        // A start while the DMA is still loading waits for the end of that transfer: weights (with and without gaps), then activations
        for (k = 0; k < 6; k = k + 1) begin
            load_acts(0, 124, 0);
            early = 1 + ($unsigned($random(seed)) % 400);
            for (i = 0; i < 124; i = i + 1) for (o = 0; o < 16; o = o + 1) w[i][o] = rnd(0) & 8'sh7E;     // no column needs FLIP...
            for (z = 0; z < 4; z = z + 1) reg_wr(8'h10 + 4 * z, 0);
            for (i = 0; i < 124; i = i + 2) for (o = 0; o < 16; o = o + 1) w[i][o] = 8'sd0;                // ...with half of the rows empty
            reckon(0, 0); wr_busy = 1;
            for (i = 0; i < 124; i = i + 1) for (z = 0; z < 4; z = z + 1) begin
                if (4 * i + z == early) reg_wr(8'h00, 1);
                if ((k & 1) && ($random(seed) & 7) == 0) repeat (1 + ($random(seed) & 31)) sync;
                bus_wr(16 * i + 4 * z, {w[i][4*z+3], w[i][4*z+2], w[i][4*z+1], w[i][4*z]});
            end
            wr_busy = 0; read_all(0, 0); reg_rd(0, d); if (d[3:2] !== 2'b00) fail("start while weights are loaded, flags", early);
        end
        for (k = 0; k < 8; k = k + 1) begin                                 // k odd: while a product runs already
            if (k & 1) begin load_acts(0, 124, 0); reckon(0, 1); reg_wr(8'h00, 1); reg_rd(0, d); while (d[1]) begin sync; reg_rd(0, d); end end
            early = 4 * ($unsigned($random(seed)) % 31);
            for (i = 0; i < 124; i = i + 1) x[i] = rnd(0);
            reckon(0, 0); wr_busy = 1;
            for (i = 0; i < 124; i = i + 4) begin
                if (i == early) reg_wr(8'h00, 1);
                if (k & 2) repeat ($random(seed) & 7) sync;
                bus_wr(13'h1000 + i, {x[i+3], x[i+2], x[i+1], x[i]});
            end
            wr_busy = 0;
            if (k & 1) take_all(0, 16, 1);
            read_all(0, 0); reg_rd(0, d); if (d[3:2] !== 2'b00) fail("start while activations are loaded, flags", early);
        end
        // A row that is never completed: a start is refused and reported. "clear" gives the row up, and the activations nobody used
        for (k = 0; k < 3; k = k + 1) begin
            load_acts(0, 124, 0);
            for (z = 0; z <= k; z = z + 1) bus_wr(16 * 7 + 4 * z, 32'h5A5A5A5A);
            reg_wr(8'h00, 1); repeat (3) sync;
            reg_rd(0, d); if (d[3] !== 1'b1 || d[1] !== 1'b0) fail("start with an incomplete row, status", d[4:0]);
            reg_wr(8'h04, 0); repeat (3) sync;
            reg_rd(0, d); if (d[4:0] !== 5'd0) fail("incomplete row, status after clear", d[4:0]);
            else begin load_acts(0, 16, 0); reckon(0, 0); reg_wr(8'h00, 1); read_all(0, 0); end
        end
        // A reader that stops half way, then "clear"
        load_acts(0, 124, 0); reckon(0, 0); reg_wr(8'h00, 1); take_all(0, 5, 0); reg_wr(8'h04, 0);
        load_acts(0, 124, 0); reckon(0, 0); reg_wr(8'h00, 1); read_all(0, 0);
        reg_rd(0, d); if (d[4:0] !== 5'd0) fail("status after a result read half", d[4:0]);
        // FLIP, trims and offsets take no writes while a product runs. That has to be reported
        for (k = 1; k < 8; k = k + 1) begin
            reg_wr(8'h00, 1); repeat (5) sync; reg_wr(16 * k, 0); reg_rd(0, d); if (!d[3]) fail("register write while busy not reported", 16 * k);
            wait_idle; reg_wr(8'h04, 0);
        end
        // Addresses behind the last row and behind the last activation: dropped and reported, they do not come back to row 0
        load_weights(0, 0); load_acts(0, 124, 0); reckon(0, 0);
        for (k = 0; k < 2; k = k + 1) begin
            bus_wr(k ? 13'h1080 : 13'h0800, 32'h7F7F7F7F); sync; reg_rd(0, d); if (d[4:0] !== 5'b01000) fail("write behind the end, status", d[4:0]);
            if (k == 0) begin reg_wr(8'h04, 0); load_acts(0, 124, 0); reckon(0, 0); end     // clear also gives up the activations
        end
        reg_wr(8'h00, 1); read_all(0, 0); reg_wr(8'h04, 0);
        reg_rd(0, d); if (d[4:0] !== 5'd0) fail("status at the end", d[4:0]);

        errors = errors + u_mac.errors;
        if (errors == 0) $display("TB_BIT_CTRL PASSED: %0d results, period %0.1f ns", checks, PERIOD); else begin $display("TB_BIT_CTRL FAILED: %0d errors", errors); $fatal(1); end
        $finish;
    end
    task fail(input [8*48-1:0] what, input integer v); begin errors = errors + 1; $display("ERROR: %0s (%0d)", what, v); end endtask
    task two_products; begin                    // want: the first one, want2: the second one, which starts while the first runs
        load_acts(0, 124, 0); reckon(0, 0); reg_wr(8'h00, 1);
        reg_rd(0, d); while (d[1]) begin sync; reg_rd(0, d); end
        load_acts(0, 124, 0); reckon(0, 1); reg_wr(8'h00, 1);
    end endtask
    task take_all(input integer from, input integer to, input integer which);
        for (o = from; o < to; o = o + 1) begin
            res_req = 1; res_col = o[3:0]; #1; while (!res_gnt) begin sync; #1; end
            checks = checks + 1;
            if (res_data !== (which ? want2[o] : want[o])) fail("output after a disturbance", o);
            sync; res_req = 0;
        end
    endtask
    task hold_read(input integer col, input integer cycles); begin      // granted here, but not taken
        res_req = 1; res_col = col[3:0]; res_taken = 0; #1; while (!res_gnt) begin sync; #1; end
        repeat (cycles) sync;
        res_req = 0; res_taken = 1;
    end endtask
    // Reader for the fast case, with its own variables
    integer os, ps;
    task read_fast;
        for (ps = 0; ps < FAST; ps = ps + 1) for (os = 0; os < 16; os = os + 1) begin
            res_req = 1; res_col = os[3:0]; #1;
            while (!res_gnt || (ps == 0 && !u_ctl.running)) begin sync; #1; end
            checks = checks + 1;
            if (res_data !== fast[16 * ps + os]) begin errors = errors + 1; if (errors < 12) $display("ERROR: fast product %0d, output %0d: %0d instead of %0d", ps, os, $signed(res_data), fast[16 * ps + os]); end
            sync; res_req = 0;
        end
    endtask
    initial begin #(PERIOD * 40000 * 100 / (100 - STOP)); $display("TB_BIT_CTRL FAILED: timeout"); $fatal(1); end
endmodule

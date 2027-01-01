`timescale 1ns/1ps
// =============================================================================
// Module: cim_bit_macro (behavioural model)
// Description: In-memory block: 128 x 128 cells, 128 ADCs, row drivers and write
//              circuits, at the pins of the layout. The layout has one pin per
//              bit: Q<b>_<column> is Q[8*column+b], PRE_G<g> is PRE[g] and so on.
//
// The model works like the circuit: two latches per row, bit lines that keep
// their value, an ADC with the uneven steps 32 16 8 5 3 2 2 1, and an offset,
// noise and trim bits for every comparator. Rows are the physical ones.
//
// It checks the pulses against what the circuit simulations covered, prints an
// ERROR for every violation and counts them in "errors".
// =============================================================================
module cim_bit_macro #(
    parameter real T_CONV   = 55.0,     // End of sampling to EOC, slow corner, -40 C, 1.60 V
    parameter real T_LAST   = 27.0,     // The same from PH on: the last decisions wait for it
    parameter real TRIM0 = 0.32, TRIM1 = 0.53,     // What the trim bits take off the code, in counts (extracted layout): they pull the reference down
    parameter real OFF_SIG  = 0.0,      // Offset of the comparators, one sigma, in counts (5.5 mV = 0.86)
    parameter real NOISE    = 0.0,      // Noise of one conversion, one sigma, in counts (0.62 mV = 0.10)
    parameter integer SEED  = 1
) (
    input  wire [15:0]   PRE, PH, TG0, TG1,     // One per group of 8 ADCs: 0..7 below the array, 8..15 above
    input  wire [127:0]  TD,
    output reg  [1023:0] Q,
    output reg  [127:0]  EOC,
    input  wire [31:0]   DIN,
    input  wire [3:0]    LE,
    input  wire          UPD,
    input  wire [6:0]    WA,
    input  wire          WLE, WE, WST,
    input  wire [1:0]    WSEL
);
    integer errors;
    task fail(input [8*60-1:0] what);
        begin errors = errors + 1; if (errors <= 20) $display("ERROR: %m at %0t: %0s", $time, what); end
    endtask

    // Column to group: columns 0, 1, 4, 5 of every 8 have their ADC below the array, the others above
    function integer group(input integer c); group = c / 16 + ((c % 4 > 1) ? 8 : 0); endfunction

    reg [127:0] cells [0:127];                  // Column, physical row
    reg [31:0]  l1 [0:3];                       // First latches: word k, bit b is row 4b+k
    reg [127:0] ia;                             // Row lines
    reg [127:0] bl;
    reg [127:0] tr0, tr1;
    real        off [0:127];
    integer     i, j, k, c, s, n, m, seed;
    real        v;

    initial begin
        errors = 0; seed = SEED;
        for (i = 0; i < 128; i = i + 1) begin
            cells[i] = {128{1'bx}};
            off[i] = OFF_SIG * $dist_normal(seed, 0, 1000) / 1000.0;
        end
        Q = {1024{1'bx}}; EOC = 128'd0; ia = {128{1'bx}}; bl = {128{1'bx}}; tr0 = {128{1'bx}}; tr1 = {128{1'bx}};
    end

    // ------------------------------------------------------------------ rows
    realtime t_ia, t_din, t_le [0:3], t_upd, t_upd_end;
    initial begin t_ia = 0; t_din = 0; t_upd = 0; t_upd_end = 0; for (k = 0; k < 4; k = k + 1) t_le[k] = 0; end
    always @(DIN) t_din = $realtime;
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : g_le
        always @(LE[g] or DIN) if (LE[g] !== 1'b0) l1[g] <= #0.2 (LE[g] === 1'b1) ? DIN : 32'hx;
        always @(posedge LE[g]) begin
            t_le[g] = $realtime;
            if (UPD !== 1'b0 || $realtime - t_upd_end < 0.5) fail("LE less than 0.5 ns after UPD: the second latch takes the new word");
        end
        always @(negedge LE[g]) if (t_le[g] > 0) begin
            if ($realtime - t_le[g] < 2.0) fail("LE shorter than 2 ns");
            if ($realtime - t_din < 2.0 && t_din != $realtime) fail("DIN changes less than 2 ns before the end of LE");
            #1.9 if ($realtime - t_din < 1.95) fail("DIN changes less than 2 ns after the end of LE");
        end
    end endgenerate
    wire [127:0] l1_rows;
    generate for (g = 0; g < 128; g = g + 1) begin : g_row assign l1_rows[g] = l1[g % 4][g / 4]; end endgenerate
`ifndef ROW_GATES
    always @(UPD or l1_rows) if (UPD !== 1'b0 && ia !== l1_rows) begin ia <= #1.5 (UPD === 1'b1) ? l1_rows : {128{1'bx}}; t_ia = $realtime + 1.5; end
`endif
    always @(posedge UPD) t_upd = $realtime;
    always @(negedge UPD) if (t_upd > 0) begin t_upd_end = $realtime; if ($realtime - t_upd < 4.0) fail("UPD shorter than 4 ns"); end

    // ------------------------------------------------------------------ writing
    realtime t_wst, t_wle, t_wa, t_ws, t_we;
    initial begin t_wst = 0; t_wle = 0; t_wa = 0; t_ws = 0; t_we = 0; end
`ifdef ROW_GATES
    // The gates of the layout instead of the lines above and below (module cim_bit_rows, made from the netlist by the layout scripts)
    wire [127:0] ia_g, wl_g, bl_g;
    cim_bit_rows u_rows (.DIN(DIN), .LE(LE), .UPD(UPD), .WA(WA), .WLE(WLE), .WE(WE), .WST(WST), .WSEL(WSEL), .ia(ia_g), .wl(wl_g), .bl(bl_g));
    always @(ia_g) begin ia = ia_g; t_ia = $realtime; end
    always @(bl_g) bl = bl_g;
    integer rg, cg;
    always @(wl_g or bl_g) for (rg = 0; rg < 128; rg = rg + 1) if (wl_g[rg] !== 1'b0) for (cg = 0; cg < 128; cg = cg + 1) cells[cg][rg] = wl_g[rg] & bl_g[cg];
`else
    // WE 0: all switches on, data lines at ground. WE 1: the switches of one word while WST is 1
    reg [3:0] sw;
    always @(WE or WST or WSEL or DIN) begin
        sw = (WE === 1'b0) ? 4'b1111 : (WE === 1'b1 && WST === 1'b0) ? 4'b0000 : (WE === 1'b1 && WST === 1'b1) ? (4'b0001 << WSEL) : 4'bxxxx;
        for (m = 0; m < 4; m = m + 1)
            if (sw[m] === 1'bx)      bl[32 * m +: 32] <= #0.5 32'hx;
            else if (sw[m] === 1'b1) bl[32 * m +: 32] <= #0.5 (WE ? DIN : 32'd0);
    end
    // verilator lint_off LATCH
    always @(WLE or bl or WA) if (WLE !== 1'b0) begin
        if ((^WA) === 1'bx || WLE === 1'bx) fail("word line or its address unknown"); else for (n = 0; n < 128; n = n + 1) cells[n][WA] = bl[n];
    end
    // verilator lint_on LATCH
`endif
    always @(WA) begin t_wa = $realtime; if (WLE === 1'b1) fail("WA changes while a word line is on"); end
    always @(WSEL) t_ws = $realtime;
    always @(WE) begin t_we = $realtime; if (WLE === 1'b1) fail("WE changes while a word line is on"); end
    always @(posedge WLE) begin
        t_wle = $realtime;
        if (WE !== 1'b1) fail("WLE without WE");
        if ($realtime - t_wa < 2.0) fail("WA changes less than 2 ns before WLE");
    end
    always @(negedge WLE) if (t_wle > 0) begin
        if ($realtime - t_wle < 5.0) fail("WLE shorter than 5 ns");
        #1.9 if ($realtime - t_wa < 1.95 || $realtime - t_we < 1.95) fail("WA or WE change less than 2 ns after WLE");
    end
    always @(posedge WST) begin t_wst = $realtime; if ($realtime - t_ws < 2.0 && WE === 1'b1) fail("WSEL changes less than 2 ns before WST"); end
    always @(negedge WST) if (WE === 1'b1 && t_wst > 0) begin
        if ($realtime - t_wst < 4.0) fail("WST shorter than 4 ns");
        if ($realtime - t_din < 4.0 && t_din != $realtime) fail("DIN changes less than 4 ns before the end of WST");
        #1.9 if ($realtime - t_din < 1.95) fail("DIN changes less than 2 ns after the end of WST");
    end

    // ------------------------------------------------------------------ ADC groups
    generate for (g = 0; g < 128; g = g + 1) begin : g_trim
        always @(TG0[group(g)] or TD[g]) if (TG0[group(g)]) tr0[g] <= #0.2 TD[g];
        always @(TG1[group(g)] or TD[g]) if (TG1[group(g)]) tr1[g] <= #0.2 TD[g];
    end endgenerate
    realtime t_td; initial t_td = 0;
    reg trimmed; initial trimmed = 0;           // Not for the change from unknown to 0 at the start
    always @(posedge |TG0 or posedge |TG1) trimmed = 1;
    always @(TD) t_td = $realtime;
    generate for (g = 0; g < 16; g = g + 1) begin : g_tg
        always @(negedge TG0[g] or negedge TG1[g]) if (trimmed) begin
            if ($realtime - t_td < 2.0) fail("TD changes less than 2 ns before the end of TG");
            #1.9 if ($realtime - t_td < 1.95) fail("TD changes less than 2 ns after the end of TG");
        end
    end endgenerate

    realtime t_pre, t_smp, t_ph;
    reg      busy, smp;                         // converting, sampling
    reg      ph_ok;
    reg [127:0] col;
    reg [7:0]   cnt [0:127];
    reg [7:0]   code;
    initial begin t_pre = 0; t_smp = 0; t_ph = 0; busy = 0; smp = 0; ph_ok = 0; end
    always @(PRE) if (PRE !== 16'h0000 && PRE !== 16'hFFFF) fail("PRE of the groups differ (the model runs them together)");
    always @(PH) #1 if (PH !== 16'h0000 && PH !== 16'hFFFF) fail("PH of the groups differ for more than 1 ns (the model runs them together)");
    always @(posedge PRE[0]) begin
        if (busy) fail("PRE before the last conversion ended");
        if (PH[0] !== 1'b0) fail("PH is high at the start of a step");
        t_pre = $realtime; smp = 1'b1; ph_ok = 1'b0;
        EOC <= #0.5 128'd0; Q <= #0.5 1024'd0;
    end
    always @(posedge PH[0]) begin ph_ok = busy; t_ph = $realtime; if (busy && $realtime - t_smp < 22.9) fail("PH less than 23 ns after sampling"); end
    // Nothing may move while the column wires hold the charge
    always @(ia) if (busy) fail("rows change during a conversion");
    always @(WE or bl) if ((busy || smp) && (WE !== 1'b0 || bl !== 128'd0)) fail("bit lines not at ground during a conversion");
    always @(tr0 or tr1) if (busy || smp) fail("trim changes during a conversion");
    always @(negedge PRE[0]) if (smp) begin
        smp = 1'b0; busy = 1'b1; t_smp = $realtime;
        if ($realtime - t_pre < 9.0)  fail("PRE shorter than 9 ns");
        if ($realtime - t_ia < 13.0)  fail("rows change less than 4 ns before PRE and 9 ns of sampling");
        if (WE !== 1'b0 || bl !== 128'd0) fail("bit lines not at ground while sampling");
        Q <= #1.0 {1024{1'bx}};                 // Decisions appear one after the other
        for (c = 0; c < 128; c = c + 1) begin
            col = ia & cells[c];
            if ((^col) === 1'bx) begin cnt[c] = 8'hx; if (c == 0) fail("unknown cells or rows"); end
            else begin
                s = $countones(col);
                v = s + 0.5 + off[c] - TRIM0 * tr0[c] - TRIM1 * tr1[c] + NOISE * $dist_normal(seed, 0, 1000) / 1000.0;
                if (tr0[c] === 1'bx || tr1[c] === 1'bx) begin v = 0; fail("trim bits were never set"); end
                s = (v < 0.0) ? 0 : (v >= 69.0) ? 69 : $rtoi(v);
                code = 8'd0;
                for (j = 7; j >= 0; j = j - 1) begin
                    k = (j == 7) ? 32 : (j == 6) ? 16 : (j == 5) ? 8 : (j == 4) ? 5 : (j == 3) ? 3 : (j == 0) ? 1 : 2;
                    if (s >= k) begin code[j] = 1'b1; s = s - k; end
                end
                cnt[c] = code;
            end
        end
        if (!ph_ok) @(posedge PH[0]);
        #0.01 if ($realtime < t_smp + T_CONV) #(t_smp + T_CONV - $realtime);
        if ($realtime < t_ph + T_LAST) #(t_ph + T_LAST - $realtime);
        for (c = 0; c < 128; c = c + 1) Q[8 * c +: 8] = cnt[c];
        EOC = {128{1'b1}}; busy = 1'b0;
    end
endmodule

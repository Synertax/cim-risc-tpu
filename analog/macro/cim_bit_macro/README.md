# `cim_bit_macro`: in-memory block, 128 × 128 cells

124 INT8 inputs × 16 INT8 outputs per product, 572.23 × 1246.29 µm. `rtl/cim_bit_ctrl.sv` drives it; see `docs/isa.md`.

| File | Content |
|---|---|
| `cim_bit_macro.lef` | Outline, five supplies on metals 4 and 5, 1,393 signal pins: `Q`, `EOC`, `TD` on metal 2 and `PRE`, `PH`, `TG0`, `TG1` on metal 4 at the bottom and top edge, the rest on metal 3 at the left edge. Blockages everywhere else |
| `lib/` | Timing at four corners: slow −40 °C and 100 °C (1.60 V), typical, fast −40 °C (1.95 V) |
| `cim_bit_macro.gds.gz` | Layout |
| `verilog/cim_bit_macro.v` | Behavioural model. It checks every pulse against the limits of the layout |

## Rules for the chip layout

`physical/full_chip/floorplan` follows these rules. The supply parts of rules 5, 8 and 9 are drawn in `analog/macro/cim_bit_supply`, and the buffers and diodes of rules 1 and 2 are in `cim_soc_top_pnr.sv`.

1. **A diode at each of the 128 `TD` pins** (`sky130_fd_sc_hd__diode_2`), close to the pin. **The wire from the pin to the diode must stay on metals 1 to 3**: the diode has to be connected before metal 4 is made. The wires behind these pins break the antenna rule of metal 4 on their own. The other pins are clean inside the block, but the wires of the chip can add violations there, so the usual antenna repair is still needed. The chip has a buffer of its own (`buf_4`) in front of each diode, so that no repair buffer ends up between diode and pin.
2. **One buffer for every `PRE` pin** (`clkbuf_8` or larger), 16 in all. A pin is 0.14 pF, and the pins are spread over both long ends of the block.
3. **At most 0.03 pF on `Q` and `EOC`**, so a buffer close to the pin. The flip-flop behind a `Q` pin also sets the DAC of its ADC. In SPICE 0.03 pF costs 0.6 ns and 0.10 pF costs 1.9 ns, with the right codes in both cases.
4. **Timing exceptions**, because a conversion takes several cycles:
   ```tcl
   set_multicycle_path -setup 3 -from    [get_pins u_imc/PRE*]
   set_multicycle_path -hold  2 -from    [get_pins u_imc/PRE*]
   set_multicycle_path -setup 2 -through [get_pins u_imc/PH*]
   set_multicycle_path -hold  1 -through [get_pins u_imc/PH*]
   create_generated_clock -name wle -source [get_ports clk] -divide_by 1 [get_pins u_imc/WLE]
   ```
   Without the last line the tools do not check `WA` and `WE`.
   **Every pulse is a flip-flop and `~clk` through one AND gate. The flip-flop must not change before the gate is closed.** OpenSTA does not check this by itself: it only finds the gates of `PRE`, and it compares them with the clock edge one period too early (27.5 ns of slack reported where −0.47 ns is right). `set_clock_gating_check` does not help. These two lines for every gate do, with `A` from the flip-flop and `B` from `~clk`:
   ```tcl
   set_data_check -fall_from [get_pins <gate>/B] -to [get_pins <gate>/A] -hold 0
   set_multicycle_path -hold -end -1 -to [get_pins <gate>/A]
   ```
   Keep the flip-flop and the gate on the same branch of the clock tree.
5. **`VDDQ` and `VSSQ` are the quiet supply** of the ADCs. They must not be joined to `VPWR` and `VGND` near the block, and they need a feed at the metal 5 straps at the left edge as well.
6. **Place the block at an edge of the chip**, right side at the edge, and everything it talks to on the left. Nothing can cross it on metals 1 to 4, so every wire to the far side goes around. In a trial with 277 µm above and below the block, controller and block route without violations.
7. **Fill:** diffusion, local interconnect and metals 1, 2 and 5 are below the minimum density. No layer is too dense.
8. **`VCM` (0.25 V) comes from two resistors on the quiet supply**, 2,880 Ω to `VDDQ` and 464 Ω to `VSSQ` (400 Ω together, 0.54 mA at 1.80 V), with 200 pF to `VSSQ`. It does not have to be exact: column and reference are sampled from the same line. In SPICE all codes are right with 0.08 to 0.45 V. A high value only costs time: at 0.42 V a conversion at −40 °C and 1.60 V ends 65.5 ns after sampling instead of 52 ns; the codes are stored after 84 ns.
9. **Keep the noise of the other logic away from `VPWR` and `VGND` of the block**, best with supply pins of its own. At 100 °C and 1.60 V the last decision can fall right behind a clock edge. 80 mV more dip on `VPWR` shift it by 0.04 counts, 170 mV by 0.13, 360 mV by 0.35. Up to about 100 mV is fine.

The comparators have a systematic offset of about +0.35 counts (0.2 to 0.45 over the corners), and a trim bit **lowers** the code, by 0.32 (`TG0`) and 0.53 counts (`TG1`).

## Not covered

- The times come from SPICE at −40 °C (slow, fast). The file for 100 °C uses the times of −40 °C, which is slower.
- The liberty files have no leakage and only the energy of a conversion.

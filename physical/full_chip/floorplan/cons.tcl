# Constraints of the chip with the in-memory block
create_clock -name clk -period 28 [get_ports clk]
set_clock_uncertainty -setup 0.50 [get_clocks clk]
set_clock_uncertainty -hold  0.25 [get_clocks clk]
set_input_transition 0.25 [all_inputs]
set_load 0.05 [all_outputs]
set_input_delay  -max 4.00 -clock clk [all_inputs -no_clocks]
set_input_delay  -min 1.50 -clock clk [all_inputs -no_clocks]
set_output_delay -max 2.00 -clock clk [all_outputs]
set_output_delay -min 0.50 -clock clk [all_outputs]
set_max_fanout 26 [current_design]
set_max_transition 1.25 [current_design]
# In-memory block: a conversion takes several cycles, and the word line pulse is a clock for WA and WE
set_multicycle_path -setup 3 -from    [get_pins u_imc/PRE*]
set_multicycle_path -hold  2 -from    [get_pins u_imc/PRE*]
set_multicycle_path -setup 2 -through [get_pins u_imc/PH*]
set_multicycle_path -hold  1 -through [get_pins u_imc/PH*]
create_generated_clock -name wle -source [get_ports clk] -divide_by 1 [get_pins u_imc/WLE]
# The reset comes at any time and goes into a synchronizer of two registers
set_false_path -from [get_ports rst_n]
# Exact array: bank and precision of a product are stored when it starts, its last weights at the same edge, and the accumulators are cleared in the next cycle. The first sum
# that uses them is stored two cycles after the start, and until then the accumulators do not take their data input
proc drivers {pat} { set r {}; foreach n [get_nets $pat] { if {[string match *accum* [get_full_name $n]]} continue; foreach p [get_pins -of_objects $n] { if {[get_property $p lib_pin_name] eq "Q"} { lappend r $p } } }; return $r }
proc cells_of {pins} { set r {}; foreach p $pins { lappend r [get_cells -of_objects $p] }; return $r }
set start_regs [cells_of [concat [drivers {cim_active_bank*}] [drivers {u_cim_array.cfg_latched*}]]]
set weights    [cells_of [drivers {u_cim_array.gen_col*gen_sb_ff*}]]
set acc_regs   [cells_of [drivers {u_cim_array.acc*}]]
if {[llength $start_regs]!=12 || [llength $weights]!=16384 || [llength $acc_regs]!=512} { puts "ERROR constraints: [llength $start_regs] start registers, [llength $weights] weight bits, [llength $acc_regs] accumulator bits" }
set_multicycle_path -setup 2 -from [concat $start_regs $weights] -to $acc_regs
set_multicycle_path -hold  1 -from [concat $start_regs $weights] -to $acc_regs

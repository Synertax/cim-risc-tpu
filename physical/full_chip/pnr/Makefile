# =============================================================================
# The whole chip, from RTL to the signoff gate.
#
#   make -k -j            run every step that is missing or out of date
#   make -n               show what that would be
#   make -j sta_max_ss    run one step and what it needs
#
# A step is done when it ends without an error and its log says that it passed.
# work_v3/done/<step> records this. If a script, the RTL of the chip top or a
# layout of a hard macro changes, all steps that depend on it run again.
# This flow does not build the hard macros (CPU, DMA, SFU). After a change to
# their RTL, harden them first, set the new run name in the scripts and below,
# and let ../../post_layout_dv/run_dv_audit.sh prove that they match the RTL.
# THREADS is the number of threads for detailed routing and IR drop.
# On 8 threads the layout takes about 2.5 hours.
# Every step says how much memory it needs, and with_memory.py lets it start
# when that much is left. All steps together stay below MEMORY_GB, 10 GB if
# you do not set it. With 12 GB the checks take less time.
# =============================================================================
SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
.DELETE_ON_ERROR:
THREADS     ?= 8
export THREADS

W        := work_v3
DONE     := $(W)/done
OPENROAD := openroad -no_init -no_splash -exit

# KLayout checks both layouts, each in five independent runs: the rules of the transistor layers, and four groups of wire
# layers. 04e_drc_rules.py writes the rule decks of these groups. The last one also checks the manufacturing grid.
# As for the first chip, the seal ring rules are off, because the chip has no seal ring.
# $(call KLAYOUT_DRC,layout,report,part)
RULES      := /foss/pdks/sky130A/libs.tech/klayout/drc/sky130A_mr.drc
DRC_PARTS  := feol li ct m1 wires
DRC_STEPS  := $(DRC_PARTS:%=drc_unfilled_%) $(DRC_PARTS:%=drc_filled_%)
MAGIC_ROWS := $(foreach i,0 1 2 3 4 5 6 7 8,magic_row_$i)
DRC_GB_feol := 2.5
DRC_GB_li := 3
DRC_GB_ct := 5
DRC_GB_m1 := 6
DRC_GB_wires := 7
DRC_RULES_feol  := -r $(RULES) -rd feol=true
DRC_RULES_li    := -r $(W)/04e_rules_li.drc -rd beol=true
DRC_RULES_ct    := -r $(W)/04e_rules_ct.drc -rd beol=true
DRC_RULES_m1    := -r $(W)/04e_rules_m1.drc -rd beol=true
DRC_RULES_wires := -r $(W)/04e_rules_wires.drc -rd beol=true -rd offgrid=true
KLAYOUT_DRC = klayout -b $(DRC_RULES_$(3)) -rd input=$(CURDIR)/$(W)/$(1).gds \
              -rd report=$(CURDIR)/$(W)/04e_klayout_drc_$(2)_$(3).lyrdb -rd seal=false -rd thr=2

# $(call run,command,log,text that shows success,memory in GB)
define run
@mkdir -p $(DONE); t=$$SECONDS; echo "$$(date +%T) start  $(@F)"; \
if python3 with_memory.py $(4) env $(1) > $(W)/$(2) 2>&1 && grep -q -F -- "$(3)" $(W)/$(2); then \
    touch $@; echo "$$(date +%T) PASSED $(@F) after $$((SECONDS - t)) s ($$(grep -a "^MEMORY: " $(W)/$(2) | tail -n 1 | cut -c9-))"; \
else \
    echo "$$(date +%T) FAILED $(@F) after $$((SECONDS - t)) s, see $(W)/$(2)"; \
    grep -n -i -E "error|fail|assert" $(W)/$(2) | tail -n 5 | cut -c1-200; exit 1; \
fi
endef

LAYOUT := synth floorplan place cts hold_ff spread polish groute droute edges taps via4
CHECKS := gds fill $(DRC_STEPS) drc_report magic_cut $(MAGIC_ROWS) magic_drc lvs \
          rcx_max rcx_min rcx_max_cc sta_max_ss sta_min_ff coupling sta_miller2x stress \
          gls_views gls_func gls_nn gls_power gls_max_ss gls_min_ff ir_em

.PHONY: all layout $(LAYOUT) $(CHECKS) gate
all: gate
layout: via4
$(LAYOUT) $(CHECKS) gate: %: $(DONE)/%

# --- Synthesis, floorplan, placement, clock tree ---
SETUP := cim_soc_top_pnr.sdc pdk_lib.tcl pnr_rc_cal.tcl openram_derate.tcl

MACRO_RUNS := ../../cim_risc_core/runs/sky130_core_v9_byte_enable ../../tpu_dma_2d/runs/sky130_dma_v4_openram \
              ../../tpu_sfu/runs/sky130_sfu_v10_openram
MACROS     := $(foreach r,$(MACRO_RUNS),$(foreach m,$(word 3,$(subst /, ,$(r))),\
              $(r)/final/lef/$(m).lef $(r)/final/gds/$(m).gds $(r)/final/nl/$(m).nl.v))

$(DONE)/synth: 00_synth.sh cim_soc_top_pnr.sv cim_sar_mmio_ctrl.sv $(wildcard ../../../rtl/*.sv) $(MACROS)
	$(call run,bash 00_synth.sh,00_synth.console.log,PASSED,2)

$(DONE)/floorplan: $(DONE)/synth 01_floorplan_pdn.tcl
	$(call run,$(OPENROAD) 01_floorplan_pdn.tcl,01_floorplan_pdn.log,PNR_STAGE1_SPLIT_DOMAIN_FLOORPLAN_PDN PASSED,2)

$(DONE)/place: $(DONE)/floorplan 02a_gpl_td.tcl density_limits.tcl $(SETUP)
	$(call run,$(OPENROAD) 02a_gpl_td.tcl,02a_gpl_td.log,PNR_STAGE2A1_TD_GPL PASSED,3)

$(DONE)/cts: $(DONE)/place 02_place_cts.tcl $(SETUP)
	$(call run,REUSE_PRE_CTS=1 $(OPENROAD) 02_place_cts.tcl,02_place_cts.log,PNR_STAGE2A_PLACE_CTS_SS PASSED,3)

# These three change 02_cts.odb one after the other, and the first one starts it afresh.
$(DONE)/hold_ff: $(DONE)/cts 02b_hold_ff.tcl 02b2_spread.tcl 02c_polish_drv.tcl density_limits.tcl
	$(call run,$(OPENROAD) 02b_hold_ff.tcl,02b_hold_ff.log,PNR_STAGE2B_HOLD_FF PASSED,3)

$(DONE)/spread: $(DONE)/hold_ff
	$(call run,$(OPENROAD) 02b2_spread.tcl,02b2_spread.log,PNR_STAGE2B2_SPREAD PASSED,3)

$(DONE)/polish: $(DONE)/spread
	$(call run,$(OPENROAD) 02c_polish_drv.tcl,02c_polish_drv.log,PNR_STAGE2C_POLISH PASSED,3)

# --- Routing ---
$(DONE)/groute: $(DONE)/polish 03_route_spef.sh 03_route_spef.tcl route_buffers.tcl $(SETUP)
	$(call run,bash 03_route_spef.sh,03_route_spef.console.log,STAGE 3A ORCHESTRATOR COMPLETE!,4)

$(DONE)/droute: $(DONE)/groute 03b_drt_spef.tcl
	$(call run,SKIP_PRE_ANT=1 $(OPENROAD) 03b_drt_spef.tcl,03b_drt_spef.log,PNR_STAGE3B_DRT_FILL PASSED!,8)

# The finished wires show a few nets that are slower than global routing predicted. They get stronger drivers.
$(DONE)/edges: $(DONE)/droute 03b2_slow_edges.sh 03b2_find_slow.tcl 03b2_fix_slow.tcl route_buffers.tcl \
               03c_rcx_spef.tcl 04b_coupling_miller.py $(SETUP)
	$(call run,bash 03b2_slow_edges.sh,03b2_slow_edges.log,PNR_STAGE3B2_SLOW_EDGES PASSED,8)

# Well taps in the narrow rows, and a second supply contact on each stripe of the hard macros. The second script
# changes the result of the first.
$(DONE)/taps: $(DONE)/edges 03f_sliver_welltap_eco.tcl 03g_macro_via4.tcl
	$(call run,IN_DB=$(CURDIR)/$(W)/03_drt_edges.odb $(OPENROAD) 03f_sliver_welltap_eco.tcl,03f_sliver_welltap_eco.log,PNR_STAGE3F_SLIVER_WELLTAP_ECO PASSED!,1.5)

$(DONE)/via4: $(DONE)/taps
	$(call run,$(OPENROAD) 03g_macro_via4.tcl,03g_macro_via4.log,PNR_STAGE3G_MACRO_VIA4 PASSED!,1.5)

# --- Checks of the wires: extraction, timing in the slow and the fast corner, coupling, supply grid ---
$(DONE)/rcx_max $(DONE)/rcx_min $(DONE)/rcx_max_cc: $(DONE)/rcx_%: $(DONE)/via4 03c_rcx_spef.tcl
	$(call run,CORNER=$* $(OPENROAD) 03c_rcx_spef.tcl,03c_rcx_$*.log,OPENRCX_$*_CALIBRE_LEF_RES PASSED,1.5)

STA_FILES := 04_sta_spef.tcl cim_soc_top_pnr.sdc openram_derate.tcl pdk_lib.tcl

$(DONE)/sta_max_ss: $(DONE)/rcx_max $(STA_FILES)
	$(call run,CORNER=max_ss sta -exit 04_sta_spef.tcl,04_sta_max_ss.log,POST_ROUTE_SPEF_STA_max_ss PASSED!,1.5)

$(DONE)/sta_min_ff: $(DONE)/rcx_min $(STA_FILES)
	$(call run,CORNER=min_ff sta -exit 04_sta_spef.tcl,04_sta_min_ff.log,POST_ROUTE_SPEF_STA_min_ff PASSED!,1.5)

$(DONE)/coupling: $(DONE)/rcx_max_cc 04b_coupling_miller.py
	$(call run,python3 04b_coupling_miller.py,04b_coupling.console.log,ANALOG_COUPLING_AUDIT PASSED,1.5)

$(DONE)/sta_miller2x: $(DONE)/coupling $(STA_FILES)
	$(call run,CORNER=max_ss SPEF_OVERRIDE=$(CURDIR)/$(W)/cim_soc_top_max_analog_miller2x.spef sta -exit 04_sta_spef.tcl,04_sta_miller2x.log,POST_ROUTE_SPEF_STA_max_ss PASSED!,1.5)

$(DONE)/stress: $(DONE)/coupling $(DONE)/rcx_min 04b_global_miller_stress.sh $(STA_FILES)
	$(call run,bash 04b_global_miller_stress.sh,04b_stress.console.log,STAGE4B_GLOBAL_STRESS_LOG_WRITTEN,1.5)

$(DONE)/ir_em: $(DONE)/rcx_max $(DONE)/gls_power 04c_ir_em.tcl
	$(call run,$(OPENROAD) 04c_ir_em.tcl,04c_ir_em.log,PNR_STAGE4C_IR_EM PASSED!,3)

# --- Simulation of the routed netlist: without delays, the demo network, and with the delays of both corners ---
$(DONE)/gls_views: $(DONE)/sta_max_ss $(DONE)/sta_min_ff 04d_sdf_gls.sh
	$(call run,bash 04d_sdf_gls.sh --prep-only,04d_views.console.log,SDF_SANITIZE min_ff,1)

$(DONE)/gls_func: $(DONE)/gls_views 04_tb_pnr_gls_v2.sv
	$(call run,bash 04d_sdf_gls.sh func,04d_func.console.log,PNR_POST_ROUTE_GLS PASSED!,2.5)

$(DONE)/gls_nn: $(DONE)/gls_views 04_tb_nn_gls_v2.sv 04d_eval_nn_gls.py $(wildcard ../../../sim/nn_*)
	$(call run,bash 04d_sdf_gls.sh nn,04d_nn.console.log,NN_GOLDEN_CHECK PASSED,2.5)

# The heaviest load, for the supply grid check
$(DONE)/gls_power: $(DONE)/gls_views 04_tb_power_gls_v2.sv
	$(call run,bash 04d_sdf_gls.sh power,04d_power.console.log,POWER_LOAD PASSED,2.5)

$(DONE)/gls_max_ss $(DONE)/gls_min_ff: $(DONE)/gls_%: $(DONE)/gls_views 04_tb_pnr_gls_v2.sv fast_sdf.c
	$(call run,bash 04d_sdf_gls.sh $*,04d_$*.console.log,PNR_POST_ROUTE_GLS PASSED!,0)

# --- Checks of the layout: merge the macros, add fill, design rules with two tools, layout versus netlist ---
$(DONE)/gds: $(DONE)/via4 04_gds_merge.py
	$(call run,klayout -zz -r 04_gds_merge.py,04_gds_merge.log,PNR_STAGE4_GDS_MERGE PASSED!,2)

$(DONE)/fill: $(DONE)/gds 04e_cmp_fill.py
	$(call run,klayout -zz -r 04e_cmp_fill.py,04e_cmp_fill.log,PNR_STAGE4E_CMP_FILL PASSED!,2.5)

$(DONE)/drc_rules: 04e_drc_rules.py
	@mkdir -p $(DONE)
	for p in li ct m1 wires; do python3 04e_drc_rules.py $$p > $(W)/04e_rules_$$p.drc || exit 1; done
	touch $@

$(DRC_PARTS:%=$(DONE)/drc_unfilled_%): $(DONE)/drc_unfilled_%: $(DONE)/gds $(DONE)/drc_rules
	$(call run,$(call KLAYOUT_DRC,cim_soc_top_pnr,unfilled,$*),04e_klayout_drc_unfilled_$*.log,Total elapsed:,$(DRC_GB_$*))

$(DRC_PARTS:%=$(DONE)/drc_filled_%): $(DONE)/drc_filled_%: $(DONE)/fill $(DONE)/drc_rules
	$(call run,$(call KLAYOUT_DRC,cim_soc_top_pnr_filled,filled,$*),04e_klayout_drc_filled_$*.log,Total elapsed:,$(DRC_GB_$*))

$(DONE)/drc_report: $(addprefix $(DONE)/,$(DRC_STEPS)) 04e_parse_drc.py
	$(call run,python3 04e_parse_drc.py,04e_drc_report.console.log,PNR_STAGE4E_KLAYOUT_DRC PASSED!,1)

# Magic checks the same layout in nine rows
$(DONE)/magic_cut: $(DONE)/gds 04e_magic_drc.sh 04e_magic_rows.py
	$(call run,bash 04e_magic_drc.sh cut,04e_magic_cut.log,MAGIC_ROWS WRITTEN,2)

$(MAGIC_ROWS:%=$(DONE)/%): $(DONE)/magic_row_%: $(DONE)/magic_cut
	$(call run,bash 04e_magic_drc.sh row $*,04e_magic_row_$*.log,MAGIC_ROW_$* CHECKED,1)

$(DONE)/magic_drc: $(MAGIC_ROWS:%=$(DONE)/%) 04e_magic_report.py
	$(call run,bash 04e_magic_drc.sh report,04e_magic_drc.console.log,MAGIC_DRC_CHECK PASSED!,0.5)

$(DONE)/lvs: $(DONE)/gds 04e_magic_lvs.sh
	$(call run,bash 04e_magic_lvs.sh,04e_lvs.console.log,PNR_STAGE4E_MAGIC_LVS PASSED!,5.5)

# --- The gate reads all logs once more ---
$(DONE)/gate: $(addprefix $(DONE)/,$(CHECKS)) 04_signoff.sh
	$(call run,bash 04_signoff.sh,04_signoff.log,PNR_V2_FULL_SIGNOFF PASSED!,1)

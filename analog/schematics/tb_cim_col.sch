v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
T {tb_cim_col  (Interactive Testbench: 16-Row CIM Column + 4-Bit pMOS WFS SAR ADC)} -760 -520 0 0 0.6 0.6 {}
T {Sweeps WFS k = 0..8 (50 ns/cycle, realistic 0.5 ns PRE slew) at tt / 27 C / 1.8 V; samples glitch-free Q3..Q0.} -760 -475 0 0 0.25 0.25 {}
C {cim_col_adc.sym} 0 0 0 0 {name=X1}
C {lab_pin.sym} 0 -390 0 0 {name=l1 sig_type=std_logic lab=VDD}
C {gnd.sym} 0 390 0 0 {name=g2 lab=0}
N 130 -40 240 -40 {lab=Q3}
C {lab_pin.sym} 240 -40 0 1 {name=l3 sig_type=std_logic lab=Q3}
N 130 -20 240 -20 {lab=Q2}
C {lab_pin.sym} 240 -20 0 1 {name=l4 sig_type=std_logic lab=Q2}
N 130 0 240 0 {lab=Q1}
C {lab_pin.sym} 240 0 0 1 {name=l5 sig_type=std_logic lab=Q1}
N 130 20 240 20 {lab=Q0}
C {lab_pin.sym} 240 20 0 1 {name=l6 sig_type=std_logic lab=Q0}
N 130 60 240 60 {lab=EOC}
C {lab_pin.sym} 240 60 0 1 {name=l7 sig_type=std_logic lab=EOC}
N -200 -340 -130 -340 {lab=PRE}
C {lab_pin.sym} -200 -340 0 0 {name=l8 sig_type=std_logic lab=PRE}
N -190 40 -190 340 {lab=VDD}
C {lab_pin.sym} -190 40 0 0 {name=l9 sig_type=std_logic lab=VDD}
N -190 40 -130 40 {lab=VDD}
N -190 60 -130 60 {lab=VDD}
N -190 80 -130 80 {lab=VDD}
N -190 100 -130 100 {lab=VDD}
N -190 120 -130 120 {lab=VDD}
N -190 140 -130 140 {lab=VDD}
N -190 160 -130 160 {lab=VDD}
N -190 180 -130 180 {lab=VDD}
N -190 200 -130 200 {lab=VDD}
N -190 220 -130 220 {lab=VDD}
N -190 240 -130 240 {lab=VDD}
N -190 260 -130 260 {lab=VDD}
N -190 280 -130 280 {lab=VDD}
N -190 300 -130 300 {lab=VDD}
N -190 320 -130 320 {lab=VDD}
N -190 340 -130 340 {lab=VDD}
N -220 -140 -220 0 {lab=0}
C {gnd.sym} -220 0 0 0 {name=g10 lab=0}
N -220 -140 -130 -140 {lab=0}
N -220 -120 -130 -120 {lab=0}
N -220 -100 -130 -100 {lab=0}
N -220 -80 -130 -80 {lab=0}
N -220 -60 -130 -60 {lab=0}
N -220 -40 -130 -40 {lab=0}
N -220 -20 -130 -20 {lab=0}
N -220 0 -130 0 {lab=0}
N -180 -300 -130 -300 {lab=ACT0}
C {lab_pin.sym} -180 -300 0 0 {name=l11 sig_type=std_logic lab=ACT0}
N -180 -280 -130 -280 {lab=ACT1}
C {lab_pin.sym} -180 -280 0 0 {name=l12 sig_type=std_logic lab=ACT1}
N -180 -260 -130 -260 {lab=ACT2}
C {lab_pin.sym} -180 -260 0 0 {name=l13 sig_type=std_logic lab=ACT2}
N -180 -240 -130 -240 {lab=ACT3}
C {lab_pin.sym} -180 -240 0 0 {name=l14 sig_type=std_logic lab=ACT3}
N -180 -220 -130 -220 {lab=ACT4}
C {lab_pin.sym} -180 -220 0 0 {name=l15 sig_type=std_logic lab=ACT4}
N -180 -200 -130 -200 {lab=ACT5}
C {lab_pin.sym} -180 -200 0 0 {name=l16 sig_type=std_logic lab=ACT5}
N -180 -180 -130 -180 {lab=ACT6}
C {lab_pin.sym} -180 -180 0 0 {name=l17 sig_type=std_logic lab=ACT6}
N -180 -160 -130 -160 {lab=ACT7}
C {lab_pin.sym} -180 -160 0 0 {name=l18 sig_type=std_logic lab=ACT7}
C {devices/vsource.sym} -720 -360 0 0 {name=Vvdd value=1.8 savecurrent=true}
C {lab_pin.sym} -720 -390 0 0 {name=l19 sig_type=std_logic lab=VDD}
C {gnd.sym} -720 -330 0 0 {name=g20 lab=0}
C {devices/vsource.sym} -500 -360 0 0 {name=Vpre value="PULSE(1.8 0 10n 500p 500p 39.5n 50n)" savecurrent=false}
C {lab_pin.sym} -500 -390 0 0 {name=l21 sig_type=std_logic lab=PRE}
C {gnd.sym} -500 -330 0 0 {name=g22 lab=0}
C {devices/vsource.sym} -720 -190 0 0 {name=Vact0 value="PWL(0 0 52n 0 52.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -720 -220 0 0 {name=l23 sig_type=std_logic lab=ACT0}
C {gnd.sym} -720 -160 0 0 {name=g24 lab=0}
C {devices/vsource.sym} -480 -190 0 0 {name=Vact1 value="PWL(0 0 102n 0 102.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -480 -220 0 0 {name=l25 sig_type=std_logic lab=ACT1}
C {gnd.sym} -480 -160 0 0 {name=g26 lab=0}
C {devices/vsource.sym} -720 -60 0 0 {name=Vact2 value="PWL(0 0 152n 0 152.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -720 -90 0 0 {name=l27 sig_type=std_logic lab=ACT2}
C {gnd.sym} -720 -30 0 0 {name=g28 lab=0}
C {devices/vsource.sym} -480 -60 0 0 {name=Vact3 value="PWL(0 0 202n 0 202.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -480 -90 0 0 {name=l29 sig_type=std_logic lab=ACT3}
C {gnd.sym} -480 -30 0 0 {name=g30 lab=0}
C {devices/vsource.sym} -720 70 0 0 {name=Vact4 value="PWL(0 0 252n 0 252.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -720 40 0 0 {name=l31 sig_type=std_logic lab=ACT4}
C {gnd.sym} -720 100 0 0 {name=g32 lab=0}
C {devices/vsource.sym} -480 70 0 0 {name=Vact5 value="PWL(0 0 302n 0 302.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -480 40 0 0 {name=l33 sig_type=std_logic lab=ACT5}
C {gnd.sym} -480 100 0 0 {name=g34 lab=0}
C {devices/vsource.sym} -720 200 0 0 {name=Vact6 value="PWL(0 0 352n 0 352.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -720 170 0 0 {name=l35 sig_type=std_logic lab=ACT6}
C {gnd.sym} -720 230 0 0 {name=g36 lab=0}
C {devices/vsource.sym} -480 200 0 0 {name=Vact7 value="PWL(0 0 402n 0 402.2n 1.8)" savecurrent=false}
C {lab_pin.sym} -480 170 0 0 {name=l37 sig_type=std_logic lab=ACT7}
C {gnd.sym} -480 230 0 0 {name=g38 lab=0}
C {code_shown.sym} 320 -360 0 0 {name=SIM only_toplevel=false value="* tb_cim_col: WFS k=0..8 sweep (50 ns/cycle, 500 ps PRE slew)
.lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice tt
.include /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice
.include /foss/pdks/sky130A/libs.ref/sky130_fd_pr/spice/sky130_fd_pr__cap_vpp_01p8x01p8_m1m2_noshield.model.spice
.temp 27
.option reltol=2e-4 abstol=1e-13 vntol=1e-7 chgtol=1e-16 method=gear klu rshunt=1e15
.save v(pre) v(eoc) v(q3) v(q2) v(q1) v(q0) v(x1.cbl) v(x1.vdac) v(x1.clkb) i(vvdd)
.tran 20p 450n 0 50p uic

.control
  run
  let code = 8*(v(q3) gt 0.9) + 4*(v(q2) gt 0.9) + 2*(v(q1) gt 0.9) + (v(q0) gt 0.9)
  meas tran i_avg AVG i(vvdd) FROM=0n TO=450n
  let e_pj = -1.8 * i_avg * 50e-9 * 1e12
  echo Avg energy per conversion: $&e_pj pJ
  plot code v(eoc) v(pre)
  plot v(x1.cbl) v(x1.vdac) v(x1.clkb)
.endc
"}

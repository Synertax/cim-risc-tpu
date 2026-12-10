v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
T {cim_cdac4  (Matched 4-Bit Binary CDAC, 208 Cu Total)} -360 -260 0 0 0.6 0.6 {}
T {Shared non-overlapping PRE_SW (M_PRE W=0.50/L=0.15) & PREB match cim_col16 identically.} -360 -215 0 0 0.26 0.26 {}
T {Binary 64+32+16+8 + 88 dummy = 208 Cu (163 fF); B3 driven by nand2_2 + inv_8.} -360 -190 0 0 0.26 0.26 {}
C {iopin.sym} -360 -130 0 0 {name=p1 lab=VDD}
C {iopin.sym} -360 -100 0 0 {name=p2 lab=VSS}
C {ipin.sym} -360 -50 0 0 {name=p3 lab=PRE_SW}
C {ipin.sym} -360 -20 0 0 {name=p4 lab=PREB}
L 3 -340 20 480 20 {dash=4}
L 3 480 20 480 620 {dash=4}
L 3 480 620 -340 620 {dash=4}
L 3 -340 620 -340 20 {dash=4}
T {Fast Inverted Bottom-Plate Drivers (BiB from o21ai -> inv_12/4) + Binary VPP Caps (120 Cu)} -320 32 0 0 0.24 0.24 {}
C {ipin.sym} -320 110 0 0 {name=p5 lab=B3}
N -320 110 40 110 {lab=B3}
C {sky130_stdcells/inv_12.sym} 80 110 0 0 {name=XDRV_B3 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 120 110 280 110 {lab=DRV_B3}
C {lab_wire.sym} 175 110 0 0 {name=l6 sig_type=std_logic lab=DRV_B3}
C {sky130_fd_pr/vpp_cap.sym} 310 110 3 0 {name=C_B3 model=cap_vpp_01p8x01p8_m1m2_noshield mult=64 spiceprefix=X}
N 320 130 320 160 {lab=VSS}
C {lab_pin.sym} 320 160 0 0 {name=l7 sig_type=std_logic lab=VSS}
T {64 Cu} 180 82 0 0 0.2 0.2 {}
N 340 110 430 110 {lab=VDAC}
C {ipin.sym} -320 240 0 0 {name=p8 lab=B2}
N -320 240 40 240 {lab=B2}
C {sky130_stdcells/inv_12.sym} 80 240 0 0 {name=XDRV_B2 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 120 240 280 240 {lab=DRV_B2}
C {lab_wire.sym} 175 240 0 0 {name=l9 sig_type=std_logic lab=DRV_B2}
C {sky130_fd_pr/vpp_cap.sym} 310 240 3 0 {name=C_B2 model=cap_vpp_01p8x01p8_m1m2_noshield mult=32 spiceprefix=X}
N 320 260 320 290 {lab=VSS}
C {lab_pin.sym} 320 290 0 0 {name=l10 sig_type=std_logic lab=VSS}
T {32 Cu} 180 212 0 0 0.2 0.2 {}
N 340 240 430 240 {lab=VDAC}
C {ipin.sym} -320 370 0 0 {name=p11 lab=B1}
N -320 370 40 370 {lab=B1}
C {sky130_stdcells/inv_4.sym} 80 370 0 0 {name=XDRV_B1 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 120 370 280 370 {lab=DRV_B1}
C {lab_wire.sym} 175 370 0 0 {name=l12 sig_type=std_logic lab=DRV_B1}
C {sky130_fd_pr/vpp_cap.sym} 310 370 3 0 {name=C_B1 model=cap_vpp_01p8x01p8_m1m2_noshield mult=16 spiceprefix=X}
N 320 390 320 420 {lab=VSS}
C {lab_pin.sym} 320 420 0 0 {name=l13 sig_type=std_logic lab=VSS}
T {16 Cu} 180 342 0 0 0.2 0.2 {}
N 340 370 430 370 {lab=VDAC}
C {ipin.sym} -320 500 0 0 {name=p14 lab=B0}
N -320 500 40 500 {lab=B0}
C {sky130_stdcells/inv_4.sym} 80 500 0 0 {name=XDRV_B0 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 120 500 280 500 {lab=DRV_B0}
C {lab_wire.sym} 175 500 0 0 {name=l15 sig_type=std_logic lab=DRV_B0}
C {sky130_fd_pr/vpp_cap.sym} 310 500 3 0 {name=C_B0 model=cap_vpp_01p8x01p8_m1m2_noshield mult=8 spiceprefix=X}
N 320 520 320 550 {lab=VSS}
C {lab_pin.sym} 320 550 0 0 {name=l16 sig_type=std_logic lab=VSS}
T {8 Cu} 180 472 0 0 0.2 0.2 {}
N 340 500 430 500 {lab=VDAC}
L 3 -100 660 480 660 {dash=4}
L 3 480 660 480 940 {dash=4}
L 3 480 940 -100 940 {dash=4}
L 3 -100 940 -100 660 {dash=4}
T {Matched Dummy Cap (56 Cu -> 176 Cu active) & Precharge Switch} -80 672 0 0 0.24 0.24 {}
C {sky130_fd_pr/vpp_cap.sym} 310 760 3 0 {name=C_DUM model=cap_vpp_01p8x01p8_m1m2_noshield mult=56 spiceprefix=X}
N 200 760 280 760 {lab=VSS}
C {lab_pin.sym} 200 760 0 0 {name=l17 sig_type=std_logic lab=VSS}
N 320 780 320 810 {lab=VSS}
C {lab_pin.sym} 320 810 0 0 {name=l18 sig_type=std_logic lab=VSS}
N 340 760 430 760 {lab=VDAC}
T {Dummy 56 Cu} 160 732 0 0 0.2 0.2 {}
C {sky130_fd_pr/nfet_01v8.sym} 410 870 0 0 {name=M_PRE L=0.15 W=0.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
N 310 870 390 870 {lab=PRE_SW}
C {lab_pin.sym} 310 870 0 0 {name=l19 sig_type=std_logic lab=PRE_SW}
N 430 870 430 900 {lab=VSS}
N 430 900 430 925 {lab=VSS}
C {lab_pin.sym} 430 925 0 0 {name=l20 sig_type=std_logic lab=VSS}
N 430 110 430 840 {lab=VDAC}
N 430 370 580 370 {lab=VDAC}
C {lab_wire.sym} 500 370 0 0 {name=l21 sig_type=std_logic lab=VDAC}
C {iopin.sym} 580 370 0 0 {name=p22 lab=VDAC}

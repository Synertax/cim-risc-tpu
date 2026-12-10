v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
T {cim_col16  (16-Row Charge-Domain CIM Column, 208 Cu Matched Array)} -420 -240 0 0 0.6 0.6 {}
T {Shared non-overlapping PRE_SW (M_PRE W=0.50/L=0.15, bin .161) and delayed PREB eliminate slow-slew overlap.} -420 -195 0 0 0.25 0.25 {}
T {Total = 16x8 + 4 (+0.5 LSB) + 76 (dummy) = 208 Cu (163 fF). Layout: |dC(CBL,VDAC)| <= 1 fF, m3 keepout.} -420 -170 0 0 0.25 0.25 {}
C {iopin.sym} -420 -110 0 0 {name=p1 lab=VDD}
C {iopin.sym} -420 -80 0 0 {name=p2 lab=VSS}
C {ipin.sym} -420 -30 0 0 {name=p3 lab=PRE_SW}
C {ipin.sym} -420 0 0 0 {name=p4 lab=PREB}
L 3 -400 40 280 40 {dash=4}
L 3 280 40 280 1400 {dash=4}
L 3 280 1400 -400 1400 {dash=4}
L 3 -400 1400 -400 40 {dash=4}
T {Rows 0..7  (64 Cu)} -380 50 0 0 0.26 0.26 {}
L 3 360 40 1040 40 {dash=4}
L 3 1040 40 1040 1400 {dash=4}
L 3 1040 1400 360 1400 {dash=4}
L 3 360 1400 360 40 {dash=4}
T {Rows 8..15  (64 Cu)} 380 50 0 0 0.26 0.26 {}
C {cim_cell.sym} 0 160 0 0 {name=XCELL0}
C {ipin.sym} -230 140 0 0 {name=p5 lab=ACT0}
N -230 140 -90 140 {lab=ACT0}
C {ipin.sym} -230 160 0 0 {name=p6 lab=W0}
N -230 160 -90 160 {lab=W0}
N -130 180 -90 180 {lab=PREB}
C {lab_pin.sym} -130 180 0 0 {name=l7 sig_type=std_logic lab=PREB}
C {lab_pin.sym} 0 100 0 0 {name=l8 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 220 0 0 {name=l9 sig_type=std_logic lab=VSS}
N 90 160 220 160 {lab=CBL}
C {cim_cell.sym} 0 320 0 0 {name=XCELL1}
C {ipin.sym} -230 300 0 0 {name=p10 lab=ACT1}
N -230 300 -90 300 {lab=ACT1}
C {ipin.sym} -230 320 0 0 {name=p11 lab=W1}
N -230 320 -90 320 {lab=W1}
N -130 340 -90 340 {lab=PREB}
N -130 180 -130 340 {lab=PREB}
C {lab_pin.sym} 0 260 0 0 {name=l12 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 380 0 0 {name=l13 sig_type=std_logic lab=VSS}
N 90 320 220 320 {lab=CBL}
C {cim_cell.sym} 0 480 0 0 {name=XCELL2}
C {ipin.sym} -230 460 0 0 {name=p14 lab=ACT2}
N -230 460 -90 460 {lab=ACT2}
C {ipin.sym} -230 480 0 0 {name=p15 lab=W2}
N -230 480 -90 480 {lab=W2}
N -130 500 -90 500 {lab=PREB}
N -130 340 -130 500 {lab=PREB}
C {lab_pin.sym} 0 420 0 0 {name=l16 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 540 0 0 {name=l17 sig_type=std_logic lab=VSS}
N 90 480 220 480 {lab=CBL}
C {cim_cell.sym} 0 640 0 0 {name=XCELL3}
C {ipin.sym} -230 620 0 0 {name=p18 lab=ACT3}
N -230 620 -90 620 {lab=ACT3}
C {ipin.sym} -230 640 0 0 {name=p19 lab=W3}
N -230 640 -90 640 {lab=W3}
N -130 660 -90 660 {lab=PREB}
N -130 500 -130 660 {lab=PREB}
C {lab_pin.sym} 0 580 0 0 {name=l20 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 700 0 0 {name=l21 sig_type=std_logic lab=VSS}
N 90 640 220 640 {lab=CBL}
C {cim_cell.sym} 0 800 0 0 {name=XCELL4}
C {ipin.sym} -230 780 0 0 {name=p22 lab=ACT4}
N -230 780 -90 780 {lab=ACT4}
C {ipin.sym} -230 800 0 0 {name=p23 lab=W4}
N -230 800 -90 800 {lab=W4}
N -130 820 -90 820 {lab=PREB}
N -130 660 -130 820 {lab=PREB}
C {lab_pin.sym} 0 740 0 0 {name=l24 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 860 0 0 {name=l25 sig_type=std_logic lab=VSS}
N 90 800 220 800 {lab=CBL}
C {cim_cell.sym} 0 960 0 0 {name=XCELL5}
C {ipin.sym} -230 940 0 0 {name=p26 lab=ACT5}
N -230 940 -90 940 {lab=ACT5}
C {ipin.sym} -230 960 0 0 {name=p27 lab=W5}
N -230 960 -90 960 {lab=W5}
N -130 980 -90 980 {lab=PREB}
N -130 820 -130 980 {lab=PREB}
C {lab_pin.sym} 0 900 0 0 {name=l28 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 1020 0 0 {name=l29 sig_type=std_logic lab=VSS}
N 90 960 220 960 {lab=CBL}
C {cim_cell.sym} 0 1120 0 0 {name=XCELL6}
C {ipin.sym} -230 1100 0 0 {name=p30 lab=ACT6}
N -230 1100 -90 1100 {lab=ACT6}
C {ipin.sym} -230 1120 0 0 {name=p31 lab=W6}
N -230 1120 -90 1120 {lab=W6}
N -130 1140 -90 1140 {lab=PREB}
N -130 980 -130 1140 {lab=PREB}
C {lab_pin.sym} 0 1060 0 0 {name=l32 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 1180 0 0 {name=l33 sig_type=std_logic lab=VSS}
N 90 1120 220 1120 {lab=CBL}
C {cim_cell.sym} 0 1280 0 0 {name=XCELL7}
C {ipin.sym} -230 1260 0 0 {name=p34 lab=ACT7}
N -230 1260 -90 1260 {lab=ACT7}
C {ipin.sym} -230 1280 0 0 {name=p35 lab=W7}
N -230 1280 -90 1280 {lab=W7}
N -130 1300 -90 1300 {lab=PREB}
N -130 1140 -130 1300 {lab=PREB}
C {lab_pin.sym} 0 1220 0 0 {name=l36 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 0 1340 0 0 {name=l37 sig_type=std_logic lab=VSS}
N 90 1280 220 1280 {lab=CBL}
C {cim_cell.sym} 760 160 0 0 {name=XCELL8}
C {ipin.sym} 530 140 0 0 {name=p38 lab=ACT8}
N 530 140 670 140 {lab=ACT8}
C {ipin.sym} 530 160 0 0 {name=p39 lab=W8}
N 530 160 670 160 {lab=W8}
N 630 180 670 180 {lab=PREB}
C {lab_pin.sym} 630 180 0 0 {name=l40 sig_type=std_logic lab=PREB}
C {lab_pin.sym} 760 100 0 0 {name=l41 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 220 0 0 {name=l42 sig_type=std_logic lab=VSS}
N 850 160 980 160 {lab=CBL}
C {cim_cell.sym} 760 320 0 0 {name=XCELL9}
C {ipin.sym} 530 300 0 0 {name=p43 lab=ACT9}
N 530 300 670 300 {lab=ACT9}
C {ipin.sym} 530 320 0 0 {name=p44 lab=W9}
N 530 320 670 320 {lab=W9}
N 630 340 670 340 {lab=PREB}
N 630 180 630 340 {lab=PREB}
C {lab_pin.sym} 760 260 0 0 {name=l45 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 380 0 0 {name=l46 sig_type=std_logic lab=VSS}
N 850 320 980 320 {lab=CBL}
C {cim_cell.sym} 760 480 0 0 {name=XCELL10}
C {ipin.sym} 530 460 0 0 {name=p47 lab=ACT10}
N 530 460 670 460 {lab=ACT10}
C {ipin.sym} 530 480 0 0 {name=p48 lab=W10}
N 530 480 670 480 {lab=W10}
N 630 500 670 500 {lab=PREB}
N 630 340 630 500 {lab=PREB}
C {lab_pin.sym} 760 420 0 0 {name=l49 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 540 0 0 {name=l50 sig_type=std_logic lab=VSS}
N 850 480 980 480 {lab=CBL}
C {cim_cell.sym} 760 640 0 0 {name=XCELL11}
C {ipin.sym} 530 620 0 0 {name=p51 lab=ACT11}
N 530 620 670 620 {lab=ACT11}
C {ipin.sym} 530 640 0 0 {name=p52 lab=W11}
N 530 640 670 640 {lab=W11}
N 630 660 670 660 {lab=PREB}
N 630 500 630 660 {lab=PREB}
C {lab_pin.sym} 760 580 0 0 {name=l53 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 700 0 0 {name=l54 sig_type=std_logic lab=VSS}
N 850 640 980 640 {lab=CBL}
C {cim_cell.sym} 760 800 0 0 {name=XCELL12}
C {ipin.sym} 530 780 0 0 {name=p55 lab=ACT12}
N 530 780 670 780 {lab=ACT12}
C {ipin.sym} 530 800 0 0 {name=p56 lab=W12}
N 530 800 670 800 {lab=W12}
N 630 820 670 820 {lab=PREB}
N 630 660 630 820 {lab=PREB}
C {lab_pin.sym} 760 740 0 0 {name=l57 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 860 0 0 {name=l58 sig_type=std_logic lab=VSS}
N 850 800 980 800 {lab=CBL}
C {cim_cell.sym} 760 960 0 0 {name=XCELL13}
C {ipin.sym} 530 940 0 0 {name=p59 lab=ACT13}
N 530 940 670 940 {lab=ACT13}
C {ipin.sym} 530 960 0 0 {name=p60 lab=W13}
N 530 960 670 960 {lab=W13}
N 630 980 670 980 {lab=PREB}
N 630 820 630 980 {lab=PREB}
C {lab_pin.sym} 760 900 0 0 {name=l61 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 1020 0 0 {name=l62 sig_type=std_logic lab=VSS}
N 850 960 980 960 {lab=CBL}
C {cim_cell.sym} 760 1120 0 0 {name=XCELL14}
C {ipin.sym} 530 1100 0 0 {name=p63 lab=ACT14}
N 530 1100 670 1100 {lab=ACT14}
C {ipin.sym} 530 1120 0 0 {name=p64 lab=W14}
N 530 1120 670 1120 {lab=W14}
N 630 1140 670 1140 {lab=PREB}
N 630 980 630 1140 {lab=PREB}
C {lab_pin.sym} 760 1060 0 0 {name=l65 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 1180 0 0 {name=l66 sig_type=std_logic lab=VSS}
N 850 1120 980 1120 {lab=CBL}
C {cim_cell.sym} 760 1280 0 0 {name=XCELL15}
C {ipin.sym} 530 1260 0 0 {name=p67 lab=ACT15}
N 530 1260 670 1260 {lab=ACT15}
C {ipin.sym} 530 1280 0 0 {name=p68 lab=W15}
N 530 1280 670 1280 {lab=W15}
N 630 1300 670 1300 {lab=PREB}
N 630 1140 630 1300 {lab=PREB}
C {lab_pin.sym} 760 1220 0 0 {name=l69 sig_type=std_logic lab=VDD}
C {lab_pin.sym} 760 1340 0 0 {name=l70 sig_type=std_logic lab=VSS}
N 850 1280 980 1280 {lab=CBL}
N 220 160 220 1460 {lab=CBL}
N 980 160 980 1460 {lab=CBL}
N 220 1460 1340 1460 {lab=CBL}
C {lab_wire.sym} 620 1460 0 0 {name=l71 sig_type=std_logic lab=CBL}
L 3 1100 40 1560 40 {dash=4}
L 3 1560 40 1560 600 {dash=4}
L 3 1560 600 1100 600 {dash=4}
L 3 1100 600 1100 40 {dash=4}
T {Precharge, +0.5 LSB Offset & Dummy (80 Cu)} 1120 52 0 0 0.24 0.24 {}
N 1340 140 1340 1460 {lab=CBL}
C {sky130_fd_pr/nfet_01v8.sym} 1240 170 0 0 {name=M_PRE L=0.15 W=0.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
N 1260 140 1340 140 {lab=CBL}
N 1140 170 1220 170 {lab=PRE_SW}
C {lab_pin.sym} 1140 170 0 0 {name=l72 sig_type=std_logic lab=PRE_SW}
N 1260 170 1260 200 {lab=VSS}
N 1260 200 1260 230 {lab=VSS}
C {lab_pin.sym} 1260 230 0 0 {name=l73 sig_type=std_logic lab=VSS}
C {sky130_fd_pr/vpp_cap.sym} 1250 340 3 0 {name=C_OFF model=cap_vpp_01p8x01p8_m1m2_noshield mult=4 spiceprefix=X}
N 1140 340 1220 340 {lab=PREB}
C {lab_pin.sym} 1140 340 0 0 {name=l74 sig_type=std_logic lab=PREB}
N 1280 340 1340 340 {lab=CBL}
N 1260 360 1260 390 {lab=VSS}
C {lab_pin.sym} 1260 390 0 0 {name=l75 sig_type=std_logic lab=VSS}
T {+0.5 LSB (4 Cu)} 1120 305 0 0 0.2 0.2 {}
C {sky130_fd_pr/vpp_cap.sym} 1250 500 3 0 {name=C_DUM model=cap_vpp_01p8x01p8_m1m2_noshield mult=44 spiceprefix=X}
N 1140 500 1220 500 {lab=VSS}
C {lab_pin.sym} 1140 500 0 0 {name=l76 sig_type=std_logic lab=VSS}
N 1280 500 1340 500 {lab=CBL}
N 1260 520 1260 550 {lab=VSS}
C {lab_pin.sym} 1260 550 0 0 {name=l77 sig_type=std_logic lab=VSS}
T {Dummy (44 Cu)} 1120 465 0 0 0.2 0.2 {}
N 1340 700 1540 700 {lab=CBL}
C {iopin.sym} 1540 700 0 0 {name=p78 lab=CBL}

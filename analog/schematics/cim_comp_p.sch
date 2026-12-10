v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
T {cim_comp_p  (2-Stage pMOS Double-Tail Miyahara Comparator - Pure Custom MOS)} -540 -420 0 0 0.56 0.56 {}
T {CLKB=1 (reset): FN=FP=0 -> OUTPB=OUTNB=VDD.   CLKB=0 (eval): INP > INN => FP rises first -> OUTPB=0, OUTNB=VDD.} -540 -375 0 0 0.25 0.25 {}
T {Bin-safe sizing (>5.2-sigma @ ss 1.6V, Vcm=0.06..0.55V): M1/M2 15/0.45 nf=6, M0/M0B/MP1/MP2 2.5/0.20, latch 4/0.30 nf=2.} -540 -350 0 0 0.24 0.24 {}
C {iopin.sym} -540 -280 0 0 {name=p1 lab=VDD}
C {iopin.sym} -540 -250 0 0 {name=p2 lab=VSS}
L 3 -460 -320 260 -320 {dash=4}
L 3 260 -320 260 250 {dash=4}
L 3 260 250 -460 250 {dash=4}
L 3 -460 250 -460 -320 {dash=4}
T {Stage 1: pMOS Preamp (2-Stack -> Stays in Saturation Down to Vcm=0V)} -440 -308 0 0 0.23 0.23 {}
C {sky130_fd_pr/pfet_01v8.sym} -190 -220 0 0 {name=M0 L=0.2 W=2.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
C {sky130_fd_pr/pfet_01v8.sym} -10 -220 0 1 {name=M0B L=0.2 W=2.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
N -170 -250 -170 -280 {lab=VDD}
N -170 -220 -170 -250 {lab=VDD}
C {lab_pin.sym} -170 -280 0 0 {name=l3 sig_type=std_logic lab=VDD}
N -30 -250 -30 -280 {lab=VDD}
N -30 -220 -30 -250 {lab=VDD}
C {lab_pin.sym} -30 -280 0 0 {name=l4 sig_type=std_logic lab=VDD}
C {ipin.sym} -350 -220 0 0 {name=p5 lab=CLKB}
N -350 -220 -210 -220 {lab=CLKB}
N 10 -220 70 -220 {lab=CLKB}
C {lab_pin.sym} 70 -220 0 1 {name=l6 sig_type=std_logic lab=CLKB}
C {sky130_fd_pr/pfet3_01v8.sym} -260 -70 0 0 {name=M1 L=0.45 W=15.0 body=VDD nf=6 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
C {sky130_fd_pr/pfet3_01v8.sym} 60 -70 0 1 {name=M2 L=0.45 W=15.0 body=VDD nf=6 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
N -170 -190 -170 -140 {lab=TAIL}
N -30 -190 -30 -140 {lab=TAIL}
N -240 -140 40 -140 {lab=TAIL}
N -240 -140 -240 -100 {lab=TAIL}
N 40 -140 40 -100 {lab=TAIL}
C {lab_wire.sym} -100 -140 0 0 {name=l7 sig_type=std_logic lab=TAIL}
C {ipin.sym} -430 -70 0 0 {name=p8 lab=INP}
N -430 -70 -280 -70 {lab=INP}
C {ipin.sym} 220 -70 0 1 {name=p9 lab=INN}
N 80 -70 220 -70 {lab=INN}
C {sky130_fd_pr/nfet_01v8.sym} -260 140 0 0 {name=MR1 L=0.15 W=1.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
C {sky130_fd_pr/nfet_01v8.sym} 60 140 0 1 {name=MR2 L=0.15 W=1.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
C {lab_pin.sym} -280 140 0 0 {name=l10 sig_type=std_logic lab=CLKB}
C {lab_pin.sym} 80 140 0 1 {name=l11 sig_type=std_logic lab=CLKB}
N -240 140 -240 170 {lab=VSS}
N -240 170 -240 200 {lab=VSS}
C {lab_pin.sym} -240 200 0 0 {name=l12 sig_type=std_logic lab=VSS}
N 40 140 40 170 {lab=VSS}
N 40 170 40 200 {lab=VSS}
C {lab_pin.sym} 40 200 0 0 {name=l13 sig_type=std_logic lab=VSS}
N -240 -40 -240 110 {lab=FN}
N -240 40 -140 40 {lab=FN}
C {lab_wire.sym} -190 40 0 0 {name=l14 sig_type=std_logic lab=FN}
N 40 -40 40 110 {lab=FP}
N 40 10 150 10 {lab=FP}
C {lab_wire.sym} 95 10 0 0 {name=l15 sig_type=std_logic lab=FP}
L 3 320 -320 1180 -320 {dash=4}
L 3 1180 -320 1180 320 {dash=4}
L 3 1180 320 320 320 {dash=4}
L 3 320 320 320 -320 {dash=4}
T {Stage 2: Self-Resetting Miyahara Latch (Trips at Vthn ~ 0.45V, Isolates Kickback)} 340 -308 0 0 0.23 0.23 {}
C {sky130_fd_pr/pfet_01v8.sym} 420 -180 0 0 {name=MP1 L=0.2 W=2.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
C {sky130_fd_pr/pfet_01v8.sym} 1060 -180 0 1 {name=MP2 L=0.2 W=2.5 nf=1 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
C {lab_pin.sym} 400 -180 0 0 {name=l16 sig_type=std_logic lab=FP}
C {lab_pin.sym} 1080 -180 0 1 {name=l17 sig_type=std_logic lab=FN}
C {sky130_fd_pr/pfet_01v8.sym} 600 -180 0 1 {name=MP3 L=0.3 W=4.0 nf=2 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
C {sky130_fd_pr/pfet_01v8.sym} 880 -180 0 0 {name=MP4 L=0.3 W=4.0 nf=2 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=pfet_01v8 spiceprefix=X}
N 440 -180 440 -210 {lab=VDD}
N 440 -210 440 -245 {lab=VDD}
C {lab_pin.sym} 440 -245 0 0 {name=l18 sig_type=std_logic lab=VDD}
N 580 -180 580 -210 {lab=VDD}
N 580 -210 580 -245 {lab=VDD}
C {lab_pin.sym} 580 -245 0 0 {name=l19 sig_type=std_logic lab=VDD}
N 900 -180 900 -210 {lab=VDD}
N 900 -210 900 -245 {lab=VDD}
C {lab_pin.sym} 900 -245 0 0 {name=l20 sig_type=std_logic lab=VDD}
N 1040 -180 1040 -210 {lab=VDD}
N 1040 -210 1040 -245 {lab=VDD}
C {lab_pin.sym} 1040 -245 0 0 {name=l21 sig_type=std_logic lab=VDD}
C {sky130_fd_pr/nfet3_01v8.sym} 600 20 0 1 {name=MN3 L=0.3 W=4.0 body=VSS nf=2 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
C {sky130_fd_pr/nfet3_01v8.sym} 880 20 0 0 {name=MN4 L=0.3 W=4.0 body=VSS nf=2 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
C {sky130_fd_pr/nfet_01v8.sym} 560 200 0 0 {name=MN1 L=0.3 W=4.0 nf=2 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
C {sky130_fd_pr/nfet_01v8.sym} 920 200 0 1 {name=MN2 L=0.3 W=4.0 nf=2 mult=1 ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')" pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')" as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')" ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')" nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')" sa=0 sb=0 sd=0 model=nfet_01v8 spiceprefix=X}
C {lab_pin.sym} 540 200 0 0 {name=l22 sig_type=std_logic lab=FP}
C {lab_pin.sym} 940 200 0 1 {name=l23 sig_type=std_logic lab=FN}
N 580 50 580 170 {lab=YN}
C {lab_wire.sym} 580 110 0 0 {name=l24 sig_type=std_logic lab=YN}
N 900 50 900 170 {lab=YP}
C {lab_wire.sym} 900 110 0 0 {name=l25 sig_type=std_logic lab=YP}
N 580 200 580 230 {lab=VSS}
N 580 230 580 265 {lab=VSS}
C {lab_pin.sym} 580 265 0 0 {name=l26 sig_type=std_logic lab=VSS}
N 900 200 900 230 {lab=VSS}
N 900 230 900 265 {lab=VSS}
C {lab_pin.sym} 900 265 0 0 {name=l27 sig_type=std_logic lab=VSS}
N 440 -150 440 -120 {lab=OUTPB}
N 440 -120 580 -120 {lab=OUTPB}
N 580 -150 580 -10 {lab=OUTPB}
N 580 -60 820 -60 {lab=OUTPB}
N 820 -180 820 20 {lab=OUTPB}
N 820 -180 860 -180 {lab=OUTPB}
N 820 20 860 20 {lab=OUTPB}
N 820 -60 1240 -60 {lab=OUTPB}
C {opin.sym} 1240 -60 0 0 {name=p28 lab=OUTPB}
N 1040 -150 1040 -120 {lab=OUTNB}
N 900 -120 1040 -120 {lab=OUTNB}
N 900 -150 900 -10 {lab=OUTNB}
N 660 -100 900 -100 {lab=OUTNB}
N 660 -180 660 20 {lab=OUTNB}
N 620 -180 660 -180 {lab=OUTNB}
N 620 20 660 20 {lab=OUTNB}
N 900 -100 1240 -100 {lab=OUTNB}
C {opin.sym} 1240 -100 0 0 {name=p29 lab=OUTNB}

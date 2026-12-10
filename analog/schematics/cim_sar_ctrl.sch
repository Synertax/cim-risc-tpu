v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
T {cim_sar_ctrl  (Race-Free Async 4-Bit SAR Controller + Non-Overlapping PRE Gen)} -360 -290 0 0 0.56 0.56 {}
T {Non-overlapping PRE_SW/PREB | Symmetric 2x dlygate4sd3_1 | VALID_D setup fix | Glitch-free Q3..Q0 outputs.} -360 -245 0 0 0.25 0.25 {}
C {iopin.sym} -360 -180 0 0 {name=p1 lab=VDD}
C {iopin.sym} -360 -150 0 0 {name=p2 lab=VSS}
L 3 -340 -110 1240 -110 {dash=4}
L 3 1240 -110 1240 50 {dash=4}
L 3 1240 50 -340 50 {dash=4}
L 3 -340 50 -340 -110 {dash=4}
T {A0. Shared Non-Overlapping Precharge Generator (Slew-Independent Break-Before-Make)} -320 -98 0 0 0.24 0.24 {}
C {ipin.sym} -320 -30 0 0 {name=p3 lab=PRE}
N -320 -30 -240 -30 {lab=PRE}
C {sky130_stdcells/buf_8.sym} -200 -30 0 0 {name=XBUF_PRE VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -160 -30 -60 -30 {lab=PRE_SW}
C {lab_wire.sym} -110 -30 0 0 {name=l4 sig_type=std_logic lab=PRE_SW}
N -60 -30 -60 -70 {lab=PRE_SW}
N -60 -70 1220 -70 {lab=PRE_SW}
C {opin.sym} 1220 -70 0 0 {name=p5 lab=PRE_SW}
N -60 -30 0 -30 {lab=PRE_SW}
C {sky130_stdcells/buf_2.sym} 40 -30 0 0 {name=XDLY_PRE VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 80 -30 200 -30 {lab=PRE_DLY}
C {lab_wire.sym} 140 -30 0 0 {name=l6 sig_type=std_logic lab=PRE_DLY}
C {lab_pin.sym} 200 10 0 0 {name=l7 sig_type=std_logic lab=PRE_SW}
C {sky130_stdcells/nor2_8.sym} 260 -10 0 0 {name=XNOR_PREB VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 320 -10 1220 -10 {lab=PREB}
C {lab_wire.sym} 500 -10 0 0 {name=l8 sig_type=std_logic lab=PREB}
C {opin.sym} 1220 -10 0 0 {name=p9 lab=PREB}
L 3 -340 80 1240 80 {dash=4}
L 3 1240 80 1240 430 {dash=4}
L 3 1240 430 -340 430 {dash=4}
L 3 -340 430 -340 80 {dash=4}
T {A1. Glitch-Free Interleaved Parallel-Resettable Delay (sd3 -> RST1 -> sd2) & 1-Stage NOR2_8 VALIDB} -320 92 0 0 0.24 0.24 {}
C {lab_pin.sym} -100 150 0 0 {name=l10 sig_type=std_logic lab=PREB}
C {lab_pin.sym} -240 220 0 0 {name=l11 sig_type=std_logic lab=EOC}
C {sky130_stdcells/inv_1.sym} -200 220 0 0 {name=XINV_EOC VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -160 220 -100 220 {lab=EOCB}
C {lab_wire.sym} -130 220 0 0 {name=l12 sig_type=std_logic lab=EOCB}
N -100 150 -60 150 {lab=PREB}
N -100 220 -100 190 {lab=EOCB}
N -100 190 -60 190 {lab=EOCB}
C {sky130_stdcells/and2_4.sym} 0 170 0 0 {name=XAND_RUN VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 60 170 180 170 {lab=RUN}
C {lab_wire.sym} 110 170 0 0 {name=l13 sig_type=std_logic lab=RUN}
C {lab_pin.sym} 180 210 0 0 {name=l14 sig_type=std_logic lab=VALIDB}
C {sky130_stdcells/and2_4.sym} 240 190 0 0 {name=XAND_DLY VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 300 190 380 190 {lab=DLY0}
C {lab_wire.sym} 340 190 0 0 {name=l15 sig_type=std_logic lab=DLY0}
C {sky130_stdcells/dlygate4sd3_1.sym} 420 190 0 0 {name=XDLY1 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 460 190 520 190 {lab=DLY1_RAW}
N 520 190 520 170 {lab=DLY1_RAW}
N 520 170 560 170 {lab=DLY1_RAW}
C {lab_pin.sym} 560 210 0 0 {name=l16 sig_type=std_logic lab=DLY0}
C {sky130_stdcells/and2_4.sym} 620 190 0 0 {name=XAND_RST1 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 680 190 740 190 {lab=DLY1}
C {sky130_stdcells/dlygate4sd2_1.sym} 780 190 0 0 {name=XDLY2 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 820 190 920 190 {lab=DLY_OUT}
N 920 190 920 210 {lab=DLY_OUT}
N 920 210 960 210 {lab=DLY_OUT}
C {lab_wire.sym} 870 190 0 0 {name=l17 sig_type=std_logic lab=DLY_OUT}
C {lab_pin.sym} 960 130 0 0 {name=l18 sig_type=std_logic lab=RUN}
C {lab_pin.sym} 960 170 0 0 {name=l19 sig_type=std_logic lab=DLY0}
C {sky130_stdcells/nand3_4.sym} 1020 170 0 0 {name=XNAND_CLKB VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 1080 170 1220 170 {lab=CLKB}
C {opin.sym} 1220 170 0 0 {name=p20 lab=CLKB}
C {ipin.sym} -320 300 0 0 {name=p21 lab=OUTPB}
N -320 300 -180 300 {lab=OUTPB}
C {sky130_stdcells/inv_2.sym} -140 300 0 0 {name=XINV_OP VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -100 300 120 300 {lab=OUTP_BUF}
C {lab_wire.sym} 0 300 0 0 {name=l22 sig_type=std_logic lab=OUTP_BUF}
C {ipin.sym} -320 380 0 0 {name=p23 lab=OUTNB}
N -320 380 -180 380 {lab=OUTNB}
C {sky130_stdcells/inv_2.sym} -140 380 0 0 {name=XINV_ON VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -100 380 160 380 {lab=OUTN_BUF}
C {lab_wire.sym} 0 380 0 0 {name=l24 sig_type=std_logic lab=OUTN_BUF}
C {sky130_stdcells/dfrtp_1.sym} 250 380 0 0 {name=XFF_DUM VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
C {lab_pin.sym} 160 360 0 0 {name=l25 sig_type=std_logic lab=VSS}
C {lab_pin.sym} 160 400 0 0 {name=l26 sig_type=std_logic lab=VSS}
C {lab_pin.sym} 480 320 0 0 {name=l27 sig_type=std_logic lab=OUTP_BUF}
C {lab_pin.sym} 480 360 0 0 {name=l28 sig_type=std_logic lab=OUTN_BUF}
C {sky130_stdcells/nor2_8.sym} 540 340 0 0 {name=XNOR_VALB VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 600 340 780 340 {lab=VALIDB}
C {lab_wire.sym} 675 340 0 0 {name=l29 sig_type=std_logic lab=VALIDB}
C {sky130_stdcells/inv_4.sym} 820 340 0 0 {name=XINV_VAL VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 860 340 1020 340 {lab=VALID}
C {lab_wire.sym} 940 340 0 0 {name=l30 sig_type=std_logic lab=VALID}
L 3 -340 460 1240 460 {dash=4}
L 3 1240 460 1240 660 {dash=4}
L 3 1240 660 -340 660 {dash=4}
L 3 -340 660 -340 460 {dash=4}
T {B. One-Hot Trial Sequencer (Clocked on VALIDB Rising Edge; Fast 4x S3/S2 Drivers)} -320 472 0 0 0.24 0.24 {}
N -310 510 850 510 {lab=VALIDB}
C {lab_pin.sym} -310 510 0 0 {name=l31 sig_type=std_logic lab=VALIDB}
N -310 620 850 620 {lab=PREB}
C {lab_pin.sym} -310 620 0 0 {name=l32 sig_type=std_logic lab=PREB}
C {sky130_stdcells/dfstp_4.sym} -180 570 0 0 {name=XFF_S3 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -270 510 -270 550 {lab=VALIDB}
N -270 620 -270 590 {lab=PREB}
C {lab_pin.sym} -270 570 0 0 {name=l33 sig_type=std_logic lab=VSS}
C {sky130_stdcells/dfrtp_4.sym} 100 570 0 0 {name=XFF_S2 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 10 510 10 550 {lab=VALIDB}
N 10 620 10 590 {lab=PREB}
N -90 550 -45 550 {lab=S3}
C {lab_wire.sym} -68 550 0 0 {name=l34 sig_type=std_logic lab=S3}
N -45 550 -45 570 {lab=S3}
N -45 570 10 570 {lab=S3}
C {sky130_stdcells/dfrtp_1.sym} 380 570 0 0 {name=XFF_S1 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 290 510 290 550 {lab=VALIDB}
N 290 620 290 590 {lab=PREB}
N 190 550 235 550 {lab=S2}
C {lab_wire.sym} 212 550 0 0 {name=l35 sig_type=std_logic lab=S2}
N 235 550 235 570 {lab=S2}
N 235 570 290 570 {lab=S2}
C {sky130_stdcells/dfrtp_1.sym} 660 570 0 0 {name=XFF_S0 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 570 510 570 550 {lab=VALIDB}
N 570 620 570 590 {lab=PREB}
N 470 550 515 550 {lab=S1}
C {lab_wire.sym} 492 550 0 0 {name=l36 sig_type=std_logic lab=S1}
N 515 550 515 570 {lab=S1}
N 515 570 570 570 {lab=S1}
C {sky130_stdcells/dfrtp_1.sym} 940 570 0 0 {name=XFF_EOC VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 850 510 850 550 {lab=VALIDB}
N 850 620 850 590 {lab=PREB}
N 750 550 795 550 {lab=S0}
C {lab_wire.sym} 772 550 0 0 {name=l37 sig_type=std_logic lab=S0}
N 795 550 795 570 {lab=S0}
N 795 570 850 570 {lab=S0}
N 1030 550 1220 550 {lab=EOC}
C {opin.sym} 1220 550 0 0 {name=p38 lab=EOC}
L 3 -340 700 1240 700 {dash=4}
L 3 1240 700 1240 1280 {dash=4}
L 3 1240 1280 -340 1280 {dash=4}
L 3 -340 1280 -340 700 {dash=4}
T {C. Capture Flops (CLK = Si & VALID, D = OUTP_BUF -> Glitch-Free Q3..Q0) + Fast DAC OR (or2_4/2)} -320 712 0 0 0.24 0.24 {}
C {lab_pin.sym} -260 760 0 0 {name=l39 sig_type=std_logic lab=S3}
N -260 760 -220 760 {lab=S3}
C {lab_pin.sym} -260 800 0 0 {name=l40 sig_type=std_logic lab=VALID}
N -260 800 -220 800 {lab=VALID}
C {sky130_stdcells/and2_1.sym} -160 780 0 0 {name=XCLK_Q3 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -100 780 30 780 {lab=CLK_Q3}
C {lab_wire.sym} -40 780 0 0 {name=l41 sig_type=std_logic lab=CLK_Q3}
C {lab_pin.sym} 30 800 0 0 {name=l42 sig_type=std_logic lab=OUTP_BUF}
C {lab_pin.sym} 30 820 0 0 {name=l43 sig_type=std_logic lab=PREB}
C {sky130_stdcells/dfrtp_1.sym} 120 800 0 0 {name=XFF_Q3 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 210 780 360 780 {lab=Q3}
C {lab_wire.sym} 290 780 0 0 {name=l44 sig_type=std_logic lab=Q3}
N 310 780 310 750 {lab=Q3}
N 310 750 1220 750 {lab=Q3}
C {opin.sym} 1220 750 0 0 {name=p45 lab=Q3}
C {lab_pin.sym} 360 820 0 0 {name=l46 sig_type=std_logic lab=S3}
C {lab_pin.sym} 360 860 0 0 {name=l47 sig_type=std_logic lab=PREB}
C {sky130_stdcells/o21ai_4.sym} 440 820 0 0 {name=XO21_DAC3 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 520 820 1220 820 {lab=DAC3}
C {opin.sym} 1220 820 0 0 {name=p48 lab=DAC3}
C {lab_pin.sym} -260 885 0 0 {name=l49 sig_type=std_logic lab=S2}
N -260 885 -220 885 {lab=S2}
C {lab_pin.sym} -260 925 0 0 {name=l50 sig_type=std_logic lab=VALID}
N -260 925 -220 925 {lab=VALID}
C {sky130_stdcells/and2_1.sym} -160 905 0 0 {name=XCLK_Q2 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -100 905 30 905 {lab=CLK_Q2}
C {lab_wire.sym} -40 905 0 0 {name=l51 sig_type=std_logic lab=CLK_Q2}
C {lab_pin.sym} 30 925 0 0 {name=l52 sig_type=std_logic lab=OUTP_BUF}
C {lab_pin.sym} 30 945 0 0 {name=l53 sig_type=std_logic lab=PREB}
C {sky130_stdcells/dfrtp_1.sym} 120 925 0 0 {name=XFF_Q2 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 210 905 360 905 {lab=Q2}
C {lab_wire.sym} 290 905 0 0 {name=l54 sig_type=std_logic lab=Q2}
N 310 905 310 875 {lab=Q2}
N 310 875 1220 875 {lab=Q2}
C {opin.sym} 1220 875 0 0 {name=p55 lab=Q2}
C {lab_pin.sym} 360 945 0 0 {name=l56 sig_type=std_logic lab=S2}
C {lab_pin.sym} 360 985 0 0 {name=l57 sig_type=std_logic lab=PREB}
C {sky130_stdcells/o21ai_4.sym} 440 945 0 0 {name=XO21_DAC2 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 520 945 1220 945 {lab=DAC2}
C {opin.sym} 1220 945 0 0 {name=p58 lab=DAC2}
C {lab_pin.sym} -260 1010 0 0 {name=l59 sig_type=std_logic lab=S1}
N -260 1010 -220 1010 {lab=S1}
C {lab_pin.sym} -260 1050 0 0 {name=l60 sig_type=std_logic lab=VALID}
N -260 1050 -220 1050 {lab=VALID}
C {sky130_stdcells/and2_1.sym} -160 1030 0 0 {name=XCLK_Q1 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -100 1030 30 1030 {lab=CLK_Q1}
C {lab_wire.sym} -40 1030 0 0 {name=l61 sig_type=std_logic lab=CLK_Q1}
C {lab_pin.sym} 30 1050 0 0 {name=l62 sig_type=std_logic lab=OUTP_BUF}
C {lab_pin.sym} 30 1070 0 0 {name=l63 sig_type=std_logic lab=PREB}
C {sky130_stdcells/dfrtp_1.sym} 120 1050 0 0 {name=XFF_Q1 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 210 1030 360 1030 {lab=Q1}
C {lab_wire.sym} 290 1030 0 0 {name=l64 sig_type=std_logic lab=Q1}
N 310 1030 310 1000 {lab=Q1}
N 310 1000 1220 1000 {lab=Q1}
C {opin.sym} 1220 1000 0 0 {name=p65 lab=Q1}
C {lab_pin.sym} 360 1070 0 0 {name=l66 sig_type=std_logic lab=S1}
C {lab_pin.sym} 360 1110 0 0 {name=l67 sig_type=std_logic lab=PREB}
C {sky130_stdcells/o21ai_2.sym} 440 1070 0 0 {name=XO21_DAC1 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 520 1070 1220 1070 {lab=DAC1}
C {opin.sym} 1220 1070 0 0 {name=p68 lab=DAC1}
C {lab_pin.sym} -260 1135 0 0 {name=l69 sig_type=std_logic lab=S0}
N -260 1135 -220 1135 {lab=S0}
C {lab_pin.sym} -260 1175 0 0 {name=l70 sig_type=std_logic lab=VALID}
N -260 1175 -220 1175 {lab=VALID}
C {sky130_stdcells/and2_1.sym} -160 1155 0 0 {name=XCLK_Q0 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N -100 1155 30 1155 {lab=CLK_Q0}
C {lab_wire.sym} -40 1155 0 0 {name=l71 sig_type=std_logic lab=CLK_Q0}
C {lab_pin.sym} 30 1175 0 0 {name=l72 sig_type=std_logic lab=OUTP_BUF}
C {lab_pin.sym} 30 1195 0 0 {name=l73 sig_type=std_logic lab=PREB}
C {sky130_stdcells/dfrtp_1.sym} 120 1175 0 0 {name=XFF_Q0 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 210 1155 360 1155 {lab=Q0}
C {lab_wire.sym} 290 1155 0 0 {name=l74 sig_type=std_logic lab=Q0}
N 310 1155 310 1125 {lab=Q0}
N 310 1125 1220 1125 {lab=Q0}
C {opin.sym} 1220 1125 0 0 {name=p75 lab=Q0}
C {lab_pin.sym} 360 1195 0 0 {name=l76 sig_type=std_logic lab=S0}
C {lab_pin.sym} 360 1235 0 0 {name=l77 sig_type=std_logic lab=PREB}
C {sky130_stdcells/o21ai_2.sym} 440 1195 0 0 {name=XO21_DAC0 VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 520 1195 1220 1195 {lab=DAC0}
C {opin.sym} 1220 1195 0 0 {name=p78 lab=DAC0}

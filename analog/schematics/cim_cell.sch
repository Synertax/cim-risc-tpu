v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
T {cim_cell  (1-bit Charge-Domain CIM Bitcell, 8x Cu)} -260 -240 0 0 0.55 0.55 {}
T {DRV = ACT & W & PREB drives bottom plate c0 of 8x unit VPP cap (6.27 fF).} -260 -195 0 0 0.25 0.25 {}
T {Layout note: c0 (li1+m1+m2) on low-Z DRV; c1 (m1+m2) on summing bus CBL; b=VSS.} -260 -170 0 0 0.25 0.25 {}
C {iopin.sym} -260 -110 0 0 {name=p1 lab=VDD}
C {iopin.sym} -260 -80 0 0 {name=p2 lab=VSS}
C {ipin.sym} -160 -40 0 0 {name=p3 lab=ACT}
C {ipin.sym} -160 0 0 0 {name=p4 lab=W}
C {ipin.sym} -160 40 0 0 {name=p5 lab=PREB}
N -160 -40 -60 -40 {lab=ACT}
N -160 0 -60 0 {lab=W}
N -160 40 -60 40 {lab=PREB}
C {sky130_stdcells/and3_1.sym} 0 0 0 0 {name=XAND VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__ }
N 60 0 150 0 {lab=DRV}
C {lab_wire.sym} 100 0 0 0 {name=l6 sig_type=std_logic lab=DRV}
C {sky130_fd_pr/vpp_cap.sym} 180 0 3 0 {name=CC model=cap_vpp_01p8x01p8_m1m2_noshield mult=8 spiceprefix=X}
N 190 20 190 60 {lab=VSS}
C {lab_pin.sym} 190 60 0 0 {name=l7 sig_type=std_logic lab=VSS}
N 210 0 310 0 {lab=CBL}
C {iopin.sym} 310 0 0 0 {name=p8 lab=CBL}

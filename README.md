# CIM-RISC TPU: a mixed-signal compute-in-memory AI chip in SkyWater 130 nm

A small AI accelerator designed from **transistors and RTL all the way to signed-off GDS** with open-source tools. A custom RISC-V CPU drives a **16 × 16 analog compute-in-memory (CIM) array** where multiply-adds happen as electrical charge on capacitors instead of in digital logic. The chip runs a 2-layer neural network end to end and matches the FP32 reference on all 16 test samples, verified on the final post-layout netlist.

<p align="center">
  <img src="docs/img/layout/chip_full_gds.png" width="600" alt="Full-chip GDS, 2.6 mm × 2.6 mm"><br>
  <sub><b>Final GDS, 2.6 mm × 2.6 mm.</b> Analog CIM banks along the top edge · SRAMs on the right · CPU and SFU on the left · DMA along the bottom.</sub>
</p>

> **Status:** full-chip physical signoff complete – DRC/LVS clean, timing closed at slow and fast corners, IR/EM clean, post-route gate-level simulation passing. **Not fabricated:** every number here is from simulation or static analysis.
>
> **The branch `next-version` is ahead of this layout.** Its RTL no longer has the four analog banks. Instead it has a 128 × 128 in-memory block that stores the weights itself (124 × 16 INT8 per product), next to the exact 16 × 16 array, and a CPU with multiply, divide and interrupts. The block and the CPU have their own layouts, the chip as a whole does not yet. This page, the design documents 1 to 5 and the spec sheet describe the v3 chip. The [ISA and memory map](docs/isa.md) describes the new RTL.

---

## Start here

| If you want to… | Read |
|---|---|
| Understand **why** it works (the physics and math) | [1 · Theory of operation](docs/01_theory.md) |
| Follow **how** it was built, step by step, with commands | [2 · Design flow](docs/02_design_flow.md) |
| See the **schematics**, explained block by block | [3 · Schematics](docs/03_schematics.md) |
| See the **layout**, from full chip down to the capacitors | [4 · Layout](docs/04_layout.md) |
| Compare **expected vs. actual** results | [5 · Results](docs/05_results.md) |
| Look up a number | [**Spec sheet**](docs/SPEC_SHEET.md) |
| Program it | [ISA and memory map](docs/isa.md) |

---

## At a glance

| | |
|---|---|
| **Process** | SkyWater SKY130A (130 nm), 1.8 V |
| **Die** | 2.6 mm × 2.6 mm = 6.76 mm² |
| **Clock** | 35.7 MHz signed off (28 ns) · 37.4 MHz max at the slow corner |
| **Speed** | dense INT8 16 × 16 product: 194 cycles analog, 10 cycles exact digital · 66.9 k / 116.8 k inferences/s on the demo network |
| **CPU** | RV32I, 5-stage pipeline, + 7 custom CIM instructions (next version, RTL only so far: RV32IM, interrupts, timer, C programs, see [isa.md](docs/isa.md)) |
| **In-memory block** | next version, not in the chip layout yet: 128 × 128 cells that store the weights and compute with them, 124 × 16 INT8 product every 32 cycles, 4.4 GOPS peak ([isa.md](docs/isa.md#4-the-in-memory-block)) |
| **AI engine** | 16 × 16 charge-domain analog CIM, 4 custom analog macros, 4-bit SAR ADC per column |
| **Precision** | INT8 × INT8 (also INT4 mixes), **bit-exact** vs. digital |
| **Analog efficiency** | **4.38 TOPS/W** (1-bit ops, slow corner, post-layout SPICE) |
| **NN accuracy** | **16/16** top-1 agreement with FP32 on the post-route netlist |
| **Signoff** | 0 DRC · LVS match · 0 timing violations · 0 EM violations |

## How it works in 30 seconds

<p align="center"><img src="docs/img/cim_operation.svg" width="860" alt="How one CIM column computes"></p>

1. Each memory cell is an AND gate driving a small capacitor. When both its weight bit and its activation bit are 1, it pushes charge onto a shared wire.
2. The voltage on that wire is proportional to **how many** cells fired: a 16-input 1-bit dot product in one analog step.
3. A 4-bit ADC built from the **same capacitors** reads the count exactly.
4. INT8 numbers are processed one bit-plane at a time (64 planes) and recombined digitally, so the final result is exact.
5. **Weight-flip storage** inverts any weight column with more than 8 ones, so the analog count never exceeds 8 and stays in the comparator's accurate range.

Full explanation: [Theory](docs/01_theory.md).

## Schematic → layout → result

| Schematic (xschem) | Layout (GDS) |
|---|---|
| <img src="docs/img/schematics/cim_col_adc.png" alt="Column schematic"> | <img src="docs/img/layout/cim_col_adc_layout.png" alt="Column layout"> |
| One CIM column: 16-row capacitor array, comparator, SAR logic, CDAC | The same column in silicon: cap arrays (top), comparator (middle), SAR logic (bottom) |

| Expected vs. actual: ADC codes | Comparator offset vs. budget |
|---|---|
| <img src="docs/img/results/adc_codes.png" alt="ADC codes"> | <img src="docs/img/results/comparator_mc.png" alt="Comparator MC"> |

## Headline results – expected vs. actual

| Check | Expected | Actual |
|---|---|---|
| ADC code = k, all corners, schematic + post-layout | 100 % | ✅ 100 % (48/48 bank, 336/336 Monte Carlo) |
| Comparator offset margin to ½ LSB | ≥ 5 σ | ✅ 5.6 – 6.9 σ |
| Dense INT8 16×16 MVM, analog | ≈ 192 cycles | ✅ 194 cycles |
| Zero-skip speed-up | > 1× | ✅ 3.88× |
| NN top-1 vs FP32 | 16/16 | ✅ 16/16 |
| Setup / hold slack @ 28 ns | ≥ 0 | ✅ +1.283 ns / +0.131 ns |
| IR drop (digital), every unit busy | < 5 % | ✅ 1.20 % |
| 2× coupling on *every* net | info | ⚠️ −2.7 ns (open item) |

All 18 checks, with sources and explanations of every difference: [Results](docs/05_results.md). This is the v3 chip; [what changed since v2](docs/05_results.md#59-what-changed-since-v2).

## Repository layout

```
docs/                 Theory, flow, schematics, layout, results, spec sheet, ISA
  img/schematics/     xschem exports of every analog cell
  img/layout/         GDS renders: full chip, analog bay, bank, column, caps, comparator, macros
  img/results/        Expected-vs-actual charts (generated by tools/plot_results.py)
rtl/                  SystemVerilog: CPU, CIM controller, analog wrapper, DMA, SFU, SoC top
tb/                   Directed SoC testbenches (Icarus Verilog)
sw/                   C start-up code, linker script, CIM library and test programs (next version)
dv/                   cocotb random-ISA test, SymbiYosys formal proof of the hazard unit
programs/             Assembly programs (pipeline/CIM test, full TPU test, NN inference)
tools/                Assembler, NN training + golden model, result extraction and plotting
sim/                  Assembled program images and NN golden/RTL outputs
analog/
  schematics/         xschem .sch/.sym + schematic generator
  layout_gen/         Python GDS generators (cap arrays, comparator, SAR, top)
  netlist/            Simulation, LVS and testbench netlists
  sim/                ngspice decks + logs: corners, post-layout PEX, Monte Carlo, bank
  bank/               4-column bank generator and simulation
  macro/              cim_col_adc and cim_bank_16x4: GDS, LEF, 3-corner .lib, Verilog models; cim_bit_macro: GDS, LEF, 4-corner .lib, Verilog model; openram_repaired: the two SRAMs with a repaired read path (next version)
  run_*.py            One-command analog simulation / PEX / Monte-Carlo runners
physical/
  macros/             LibreLane configs for CPU, DMA, SFU + final LEFs and metrics
  full_chip/pnr/      OpenROAD full-chip scripts, stages 00–04, signoff gate script, SDC
  full_chip/abstracts LEF/.lib abstracts of the analog macros used at chip level
  post_layout_dv/     Gate-level sim, LEC and STA runners
results/              Key logs: signoff gates, STA, GLS, NN, IR/EM, DRC/LVS, analog CSVs
```

Large generated data (OpenROAD databases, SPEF/SDF, full GDS ≈ 270 MB) is not committed; see [Layout → Getting the full GDS](docs/04_layout.md#getting-the-full-gds).

## Quick start

```bash
# 1. RTL simulation of the SoC running CIM instructions
python3 tools/asm.py programs/test_pipeline_and_cim.s -o sim/prog.hex
iverilog -g2012 -o sim/cim_soc.vvp -f rtl_files.f tb/tb_cim_soc.sv
vvp sim/cim_soc.vvp            # expect: ALL TESTS PASSED! Cycles=2350

# 2. Regenerate the expected-vs-actual charts from the committed SPICE logs
python3 tools/extract_analog_results.py analog results/analog
python3 tools/plot_results.py results/analog docs/img/results
```

Analog and physical flows need the [IIC-OSIC-TOOLS](https://github.com/iic-jku/IIC-OSIC-TOOLS) container (xschem, ngspice, Magic, KLayout, Netgen, OpenROAD, LibreLane) and the SKY130A PDK – see [Design flow](docs/02_design_flow.md).

## Known limitations

- **Not fabricated**; no pad ring.
- **Small array:** at 16×16 the CPU, SRAMs, DMA and SFU dominate area and power. The analog core reaches 4.4 TOPS/W, but a dense INT8 product at chip level reaches 1.2 GOPS/W on the analog array and 10.6 GOPS/W on the exact digital path. The digital path is also the faster one at this size.
- **Power is simulated, not measured.**
- **OpenRAM timing models** are typical-corner only.
- **Analog energy is about 14 % too low** in the analog tables: the extraction used a Magic version that underestimates coupling. Corrected: about 3.1 TOPS/W at the typical corner, all codes still exact ([details](docs/05_results.md#58-where-actual-differs-from-expected-and-why)).
- **Global 2× crosstalk stress** fails by 2.7 ns (realistic analog-boundary stress passes).

## License

Released under the [Apache License 2.0](LICENSE). The SkyWater SKY130 PDK and the OpenRAM memory models it builds on carry their own open-source licenses.

## Tools

Yosys · OpenROAD (OpenRCX, OpenSTA, PSM) · LibreLane · Magic · KLayout · Netgen · ngspice · xschem · Icarus Verilog · cocotb · SymbiYosys · OpenRAM · Python

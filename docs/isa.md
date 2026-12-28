# 16×16 Charge-Domain CIM-RISC TPU Accelerator

## 1. Architecture Overview
- **Core (`cim_risc_core.sv`):** 5-stage in-order pipelined 32-bit RISC (`IF -> ID -> EX -> MEM -> WB`) with `EX/MEM` & `MEM/WB` forwarding, 1-cycle load-use interlock (`LW` / `CIM.RD`), branch flush in `EX`, and decoupled non-blocking `CIM.MAC` execution.
- **CIM Array (`cim_sram_array.sv`):** `16 × 16` charge-domain SRAM storing signed weights in 8 sub-banks (`1,024` word-gated `dlclkp_4` ICG cells driving resetless `dfxtp` FFs) and 16 `int8` wordline activations, executing bit-serial capacitive charge redistribution across `INT8×INT8`, `INT4×INT4`, `INT8×INT4`, and `INT4×INT8` modes (`ST_PRECHARGE` → `ST_COMPUTE` → `ST_WAIT_ADC` → `ST_LATCH`). An exact digital product keeps `cim_busy` high for 10 cycles with `INT8` activations and 6 with `INT4`. On the analog bank the bit-planes overlap and take 3 cycles each, so a product takes 194 cycles at `INT8×INT8`, 98 with one `INT4` operand and 50 at `INT4×INT4`. Zero-skip removes the 3 cycles of every plane it skips: empty activation planes cost nothing, and an empty weight plane costs at most one cycle.
- **2D Strided DMA & Ping-Pong Scratchpads (`tpu_dma_2d.sv`):** Transfers 2D strided tiles between `EXT_MEM`, `SPAD0`, `SPAD1`, `DMEM`, and streams weights concurrently into any inactive CIM weight sub-bank (`0x3000_0b00`, `b != active_bank`, paused during `quiet_eval_en` analog integration windows), while writes to `active_bank` or activation buffer (`0x3000_1000`) stall cleanly until `!cim_busy`.
- **Extended Vector SFU (`tpu_sfu.sv`):** Hardware engine for `GELU`, `SiLU`, `RES_ADD`, 3-pass numerically stable `Softmax` (256-entry `exp(-x)` LUT + exact Q0.15 normalization), 3-pass `LayerNorm` (64-bit variance + integer square root), and `REQUANT_I8`.
- **16-Column `SAR_ADC10` Mixed-Signal Wrapper (`sar_adc10_col_bank.sv`):** Models per-column asynchronous `EOC` handshakes (`5/6/8/10`-bit SAR), Weight-Flip-Store (WFS) half-rail `[0..8]` unipolar 5-bit pMOS-only readout (bit-exact under an ideal ADC; analog mismatch/truncation scales with bit-plane weight), mismatch injection, and per-column `SAR_CAL_OFF` / `SAR_CAL_GAIN` trims. Software should configure `SAR CTRL` only while `cim_busy == 0` (after `cim.sync`).

## 2. Custom CIM Instructions (`OP_CIM = 7'b0001011`)

| Instruction | Format | `funct3` | Description |
|---|---|---|---|
| `cim.cfg rd, rs1, imm` | I | `000` | Writes `cim_cfg = rs1 \| imm[11:0]` (`[4:0]` shift, `[5]` unsigned_act, `[7:6]` adc_mode `00`=exact, `01`=10-bit SAR, `10`=8-bit SAR, `[8]` bit-plane zero-skip enable, `[10:9]` `prec_mode`: `00`=INT8×INT8, `01`=INT4×INT4, `10`=INT8×INT4, `11`=INT4×INT8); returns previous `cim_cfg` in `rd`. |
| `cim.ldw rs1, rs2, grp[, bank]` | S | `001` | Loads 4 packed `int8` weights from `rs2` into `W[bank][rs1[3:0]][4*grp +: 4]` (`imm[4:2]=bank 0..7`, `imm[1:0]=grp 0..3`). |
| `cim.lda rs1, rs2, imm` | S | `010` | Loads 4 packed `int8` activations from `rs2` into `act_buf[4*(rs1+imm)[1:0] +: 4]`. |
| `cim.mac [accum[, bank]]` | I | `011` | Starts non-blocking 16×16 charge-domain MAC on local weight sub-bank `bank` (`imm[3:1]`, 0..7); `imm[0]` (`accum=0` clears `acc`, `1` accumulates). |
| `cim.rd rd, rs1, imm` | I | `100` | Reads `acc[(rs1+imm)[3:0]]` (stalls automatically if `cim_busy==1`). If `imm[5]==1`, shifts by `cim_cfg[4:0]` and clamps to `[-128, 127]`. |
| `cim.act.<fn> rd, rs1[, rs2]` | R | `101` | 1-cycle `EX`-stage op (`relu`, `relu_clamp`, `clamp_i8`, `requant_i8`, `pack4`); runs at 1 CPI even while `cim_busy==1`. |
| `cim.sync` | I | `110` | Pipeline barrier waiting until `cim_busy == 0`. |

## 3. SoC Memory & MMIO Map

| Base Address | Block | Key Offsets |
|---|---|---|
| `0x0000_0000` | `DMEM` (4 KB) | Local scalar/stack SRAM |
| `0x1000_0000` | `EXT_MEM` (16 KB) | Backing external memory model. On the chip top (`cim_soc_top_pnr`) the last 4 KB, `0x1000_3000`–`0x1000_3FFF`, holds the boot image: it is copied into IMEM at reset, before the CPU starts |
| `0x2000_0000` | `SPAD0` (1 KB) | Ping-pong scratchpad bank 0 |
| `0x2000_1000` | `SPAD1` (1 KB) | Ping-pong scratchpad bank 1 |
| `0x3000_0000` | CIM Direct Stream | `0x3000_0brg` = Weight sub-bank `b` (`dst[10:8]`, 0..7), row `r` (`dst[7:4]`), group `g` (`dst[3:2]`) (concurrently accepted for inactive sub-banks `b != active_bank` outside `quiet_eval_en` analog integration windows; active-bank weight writes stall while `cim_busy`); `0x3000_100g` = Activation group `g` (accepted while `!cim_busy`) |
| `0x2100_0000` | Packed view of the scratchpads (write only, DMA and SFU) | `0x2100_0000 + (shift << 16) + 4*i` = byte `i` of `SPAD0`, `+0x1000` = `SPAD1`. Writing a word stores `clamp(word >>> shift, -128, 127)` in that byte and leaves the others alone |
| `0x3000_2000` | CIM result window (read only, DMA and SFU port A) | `+4*c` = `acc[c] >>> shift` for column `c`, 32 bits, not saturated. The shift is `cim_cfg[4:0]` at the start of the product. A read waits while a product is running |
| `0x3100_0000` | In-memory block, weights (write only, DMA) | `+16*i + o` = weight of input `i` (0..123) and output `o` (0..15), whole rows of four words in order. See section 4 |
| `0x3100_1000` | In-memory block, activations (write only, DMA) | `+i` = activation of input `i`, whole words |
| `0x3100_2000` | In-memory block, results (read only, DMA and SFU port A) | `+4*o` = `result[o] >>> shift`, 32 bits. A read waits for a product that is running |
| `0x4000_0000` | `tpu_dma_2d` | `+0x00` SRC, `+0x04` DST, `+0x08` `{rows, row_words}`, `+0x0C` SRC_STRIDE, `+0x10` DST_STRIDE, `+0x14` CTRL/STAT, `+0x18` BANK_SWAP |
| `0x4000_0100` | `tpu_sfu` | `+0x00` SRC_A, `+0x04` SRC_B, `+0x08` DST, `+0x0C` LEN, `+0x10` PARAM, `+0x14` CTRL (`{op[2:0],start}`) / STAT (`{refused,done,busy}`), `+0x18` STAT0, `+0x1C` STAT1 |
| `0x4000_0200` | `sar_adc10_col_bank` / `cim_sar_mmio_ctrl` | `+0x00` CTRL (`[0]` en, `[1]` cal, `[2]` mism, `[3]` bitsliced_1b, `[7:4]` lat, `[11:8]` adc_bits `5/6/8/10`, `[12]` wfs_enable, `[13]` reads 0, `[14]` `quiet_eval_en`), `+0x04` EOC_STAT, `+0x40..7C` `CAL_OFF[c]`, `+0x80..BC` `CAL_GAIN[c]`, `+0xC0..FC` `CODE[c]` |
| `0x4000_0300` | Physical CIM Status | Read: `[15:0]` `phys_timeout_sticky`, `[16]` `phys_cim_busy`, `[17]` `USE_PHYS_CIM_BANK`, `[18]` `adc_mode_err` (chip top only); Write: W1C clear `phys_timeout_sticky` mask (`wdata[15:0]`) and `adc_mode_err` (`wdata[18]`) |
| `0x4000_0400` | `cpu_timer` | See section 5 |
| `0x4000_0500` | `cim_bit_ctrl`, in-memory block | See section 4 |

Byte and halfword loads and stores work on `DMEM`, `SPAD0`, `SPAD1` and `EXT_MEM`. The control registers at `0x4000_xxxx` accept `sw` only.

**Moving results without the CPU.** The result window and the packed view let the SFU and the DMA fetch, add, rescale and store the results of a product by themselves. Neither has a register to set: the shift of the window is the one in `cim_cfg`, the shift of the packed view is part of its address. A typical layer:

1. `cim.mac` starts the product.
2. SFU `RES_ADD` with A = `0x3000_2000`, B = bias, destination = a scratchpad. It can be started right away, without `cim.sync`, because the first read waits for the product.
3. The DMA loads the next activations meanwhile. It also waits for the product.
4. When both are done, `cim.mac` can start the next product, while SFU `GELU` writes to the packed view. Its bytes are ready to be used as activations.

Start the next product only after the transfer has finished, or it reads the new results. The window uses the shift that `cim_cfg` had when the product started, so `cim.cfg` can already set the shift of the next product. `cim.rd` still works at any time and goes before the window. `programs/nn_infer.s` shows the whole loop.

**Speed.** The DMA moves one word per cycle, and `GELU`, `SILU`, `RES_ADD` and `REQUANT_I8` finish one value per cycle, plus a few cycles to start. Both read ahead of what they write, by up to 4 words (DMA) or 6 values (SFU). So a transfer or operation must not read a word that it wrote itself a moment before, for example to repeat a value with a destination one word after the source. Source and destination may be the same address.

**What the hardware refuses.**

- Softmax into the packed view, because it has to read its intermediate values back. Nothing is written, and the SFU sets `STAT[2]` together with `done`. Write to a plain scratchpad address, then pack with `REQUANT_I8` or a DMA transfer. SFU operations 6 and 7 do not exist and are refused in the same way. The next start clears the bit.
- DMA writes to `0x3000_2000` and above. The transfer ends normally, but nothing is written.
- `sb` and `sh` to a control register. The register keeps its value.

**ADC modes on the chip.** The chip top (`cim_soc_top_pnr`) has one ADC mode: the analog bank, with `CTRL` bits `[0]`, `[3]` and `[12]` all set, for example `0x1519`. The 6-, 8- and 10-bit modes, the 5-bit mode without weight flipping, and the registers at `+0x40` and above exist only in the simulation model (`sar_adc10_col_bank`, used by `cim_soc_top`). If software selects one of those modes on the chip, `CTRL[0]` stays 0, products run on the exact digital path, and `adc_mode_err` is set until software writes 1 to it.

**Quiet mode.** With `CTRL[14]` set, the CPU, DMA, SFU and SRAM clocks stop for two of the three cycles of every analog bit-plane, so only one digital clock edge in three reaches them while an analog product runs.

## 4. The In-Memory Block

A second array of 128 × 128 cells keeps the weights in the same cells that compute with them, and adds up the charge of 128 rows at once. One product is `result[o] = sum of x[i] * w[i][o]` over 124 inputs and 16 outputs, all INT8, so 1,984 multiply-adds.

| | In-memory block | 16 × 16 array, exact digital path |
|---|---|---|
| Size of a product | 124 × 16 | 16 × 16 |
| Cycles, one product | 46 | 10 |
| Cycles, back to back | 32 | 10 |
| Peak at 35.7 MHz | 4.4 GOPS | 1.8 GOPS |
| Result | exact as long as no ADC is off by one | always exact |

It pays off for wide layers. The demo network has 16 inputs per layer and stays faster on the 16 × 16 array: 160 cycles per sample against 441 in C.

**State: RTL and a behavioural model.** The layout of the block and its files for the chip flow exist (`analog/macro/cim_bit_macro`), but the chip layout does not contain it yet.

**Registers at `0x4000_0500`.** Writes other than a start are ignored while the block is busy.

| Offset | Name | Meaning |
|---|---|---|
| `+0x00` write | start | `[0]` start, `[1]` add to the last result, `[2]` more products follow (no result and no interrupt yet), `[3]` CAL, `[6:4]` weight bit for CAL, `[12:8]` shift of the results |
| `+0x00` read | status | `[0]` busy, `[1]` a start waits for the product before it, `[2]` result not read yet, `[3]` a result or a start was lost, `[4]` an ADC did not finish in time |
| `+0x04` write | clear | Clears status bits 2 to 4 |
| `+0x10`–`+0x1C` | FLIP | One bit per column (8 × output + weight bit): the column is stored inverted |
| `+0x20`–`+0x3C` | TRIM | Two trim bits per column, `+0x20` ¼ count, `+0x30` ½ count. Write only |
| `+0x40`–`+0x7C` | OFFSET | One word per output, 4 bits per weight bit, −8 to 7 counts |
| `+0x80`–`+0xBC` | RESULT | Results, not shifted. Read only, valid while the block is idle |

**Rules for software.** `sw/lib/imc.c` follows all of them.

1. *Calibrate once after power-up.* Every column has its own ADC with its own offset. `imc_calibrate()` stores known weights, applies known activations and sets TRIM and OFFSET.
2. *Set FLIP before loading the weights.* The ADC reads counts up to 69, so a column with more than 62 ones has to be stored inverted. The block inverts the data itself and corrects the results.
3. *Load whole rows, all of them at once.* A row takes 5 cycles, the array 640. While weights are loaded no product starts, and the other way round.
4. *Rows 124 to 127 store ones whatever is written*, but they have to be written once.
5. *Activations not written since the last start count as 0.* So a small layer only writes its own inputs, and several layers can share the array.
6. *Write the next activations while a product runs.* There are two buffers, which change places at a start. One more start can wait. A third one is lost and sets status bit 3.

The block also sets the CIM interrupt (`mip[16]`) when a result is ready.

## 5. The CPU: RV32IM with Interrupts

The CPU runs RV32I plus multiply and divide (`M`) and the control register instructions (`Zicsr`). `mul`, `mulh`, `mulhu` and `mulhsu` take 4 cycles in EX, `div`, `divu`, `rem` and `remu` 35. `fence` does nothing, because memory accesses are never reordered.

| Register | Address | Meaning |
|---|---|---|
| `mstatus` | `0x300` | `[3]` MIE: interrupts on, `[7]` MPIE: MIE before the trap |
| `mie`, `mip` | `0x304`, `0x344` | Enabled and pending interrupts: `[7]` timer, `[16]` CIM product done, `[17]` DMA done, `[18]` SFU done |
| `mtvec` | `0x305` | Address of the trap handler. **0 after reset: a trap halts the CPU.** This is what `halt` (`ecall`) does |
| `mscratch`, `mepc`, `mcause` | `0x340`–`0x342` | As in the RISC-V specification. Causes: 2 unknown instruction, 3 `ebreak`, 11 `ecall`, `0x8000_0000` + bit number for interrupts |
| `mcycle(h)`, `minstret(h)` | `0xB00`, `0xB02`, `0xB80`, `0xB82` | Counters, also readable as `cycle` and `instret` (`0xC00`…) |

- The timer interrupt stays pending as long as the timer is at or past its compare value. The other three are events: hardware sets the bit when the block finishes, and software clears it by writing `mip`.
- `wfi` stops the pipeline until an interrupt enabled in `mie` is pending, even if `mstatus` has interrupts switched off. To sleep until a block is done, switch interrupts off in `mstatus`, check the busy bit, sleep, and switch them on again. With interrupts on, a handler could clear the event between the check and `wfi`, and the CPU would not wake up. `dma_wait()` and `sfu_wait()` in `sw/lib/cim.h` do this.
- Timer at `0x4000_0400`: `+0x00` time and `+0x04` its upper half, counting clock cycles; `+0x08` and `+0x0C` the 64-bit compare value, all ones after reset.
- Not built: traps for unaligned accesses, `mtval`, vectored interrupts, an interrupt pin. Unknown control registers read 0.

## 6. Programs in C

`sw/build.sh <name> <files>` compiles for the chip with the RISC-V compiler of the `iic-osic-tools` container. `sw/lib` holds the start-up code, the linker script and `cim.h`, the library for the CIM array, the in-memory block, the DMA, the SFU, the timer and the interrupts. `sw/run_tests.sh` builds five programs and runs them on the SoC model and on the chip top, which copies them from the external memory first.

```c
#include "cim.h"
cim_load_weights(0, w);                     // int8_t w[16][16], [input][output]
cim_matvec(out, x, 16, 0, bias, 5);         // out[c] = (sum of x[i] * w[i][c] >> 5) + bias[c]

imc_calibrate();                            // in-memory block, once after power-up
imc_load_weights(w2, 124);                  // int8_t w2[124][16]
imc_matvec(out, x2, 0, 124, bias, 5);
```

| What | Where | Room |
|---|---|---|
| Program | IMEM, copied from `0x1000_3000` at reset | 4 KB |
| Constants and start values | EXT_MEM, from `0x1000_0000` | 12 KB with `EXT_BSS` buffers |
| Variables and stack | DMEM | 4 KB |

- `main()` returns its result to address 0 of DMEM; the testbench expects 0.
- 64-bit division pulls in library routines of 1.4 KB each and takes about 650 cycles. Avoid it where you can.
- The demo network in C needs 160 cycles per sample, against 122 in assembly (`programs/nn_infer.s`).

## 7. Build & Simulate the Testbenches (`iverilog -g2012`)
```bash
python3 tools/asm.py programs/test_pipeline_and_cim.s -o sim/prog.hex
python3 tools/asm.py programs/test_tpu_full.s -o sim/prog_tpu.hex

iverilog -g2012 -o sim/cim_soc.vvp -f rtl_files.f tb/tb_cim_soc.sv && vvp sim/cim_soc.vvp
iverilog -g2012 -o sim/tpu_soc.vvp -f rtl_files.f tb/tb_tpu_soc.sv && vvp sim/tpu_soc.vvp

# The chip top, booted and checked through its pins
iverilog -g2012 -o sim/chip_top.vvp -f rtl_files.f physical/full_chip/pnr/cim_sar_mmio_ctrl.sv   physical/full_chip/pnr/cim_soc_top_pnr.sv tb/tb_cim_soc_top_pnr.sv && vvp sim/chip_top.vvp

# The in-memory block and its controller
iverilog -g2012 -o sim/bit_ctrl.vvp rtl/cim_bit_ctrl.sv analog/macro/cim_bit_macro/verilog/cim_bit_macro.v tb/tb_cim_bit_ctrl.sv && vvp sim/bit_ctrl.vvp
```
`rtl_files.f` (repo root) lists the RTL, OpenRAM models and analog macro behavioural models in compile order.

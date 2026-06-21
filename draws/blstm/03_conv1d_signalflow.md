# 03 — Conv1D layer datapath, signal-flow style (`conv1d_layer`)

**File:** `03_conv1d_signalflow.drawio`
**Source RTL:** `conv1d_layer.sv`

## What this diagram shows

The sliding-window MAC datapath of the output convolution layer, drawn as a
classic FIR-filter tap structure — a delay line of `z⁻¹` registers feeding a
chain of multiplier/adder pairs, exactly like the comb-stage structure in
your CIC reference image.

## Notation used

| Symbol | Meaning |
|---|---|
| Square labeled `z-1` | A delay tap (one position in the 21-wide sliding window) |
| Circle with `x` | Multiplier (input sample × weight) |
| Circle with `+` | Adder in the summing chain, or the bias adder |
| Square labeled `z-1 acc` | The accumulator register `acc[f]` |

## How the RTL's nested loop maps onto this picture

The Verilog computes one output value as a triple-nested accumulation:

```
for k_cnt in 0 .. KERNEL-1        (21 taps)
  for c_cnt in 0 .. IN_CH-1       (70 channels)
    acc[f] += seq_in[(pos+k_cnt)*IN_CH + c_cnt] * w_rom[k_cnt*IN_CH*OUT_F + c_cnt*OUT_F + f]
```

This diagram unrolls the **outer (`k_cnt`) loop spatially** — drawing one
delay tap and one multiplier per kernel position (`m0` through `m20`, with
`...` standing in for taps 2–19) — while the **inner (`c_cnt`) loop is
folded into the accumulator**: the `acc` register sums across all 70
channels *and* all 21 taps before being read out. The "70 channels × 21
taps = 1470 MACs" note on the diagram captures this folding explicitly,
since the picture only draws 21 multiplier symbols but each one is reused 70
times per output position in the real hardware.

## Walking the diagram left to right

1. **Tap delay line** (`n_z0` → `n_z1` → `...` → `n_z20`): represents the
   21-sample window into `seq_in` (really `bl2_buf`) needed to compute one
   output position `pos`.
2. **Per-tap multiply** (`n_m0`, `n_m1`, ..., `n_m20`): each tap value is
   multiplied by its corresponding weight `w_rom[k_cnt, c_cnt, f]`.
3. **Summing chain** (`n_add0` → `n_add1` → `n_add2`): partial products are
   summed together.
4. **Accumulator** (`n_accz`): holds the running sum across the full
   k_cnt/c_cnt double loop. The dashed feedback arrow (`acc feedback`) shows
   this register feeding back into the last adder — this is the literal
   `acc[f] <= acc[f] + ...` accumulation in the RTL, state `S_MAC`.
5. **Rescale** (`shift 14`): arithmetic right-shift by 14 to undo the Q1.14
   fixed-point multiplication growth.
6. **Bias add** (`n_badd` + `n_brom`): adds `b_rom[f]`.
7. **Saturate** (`n_sat`): clamps to a signed 16-bit range (`sat16`).
8. **Output** (`n_out`): `out_data[f]`, latched with `out_valid` pulsed for
   exactly one cycle (state `S_OUTPUT`).

## What happens after one output position is done

The RTL's `S_NEXT` state increments `pos` and re-enters `S_MAC` for the next
output position (the window slides by one sample), repeating until
`pos = SEQ_OUT - 1 = 60`. This loop isn't drawn as a physical arrow in the
diagram (it would have to cross the whole datapath); it's noted in the
caption at the bottom of the diagram instead — the convolution this diagram
draws is *one slide position* of a window that runs 61 times total.

## Cross-reference to RTL states

| Diagram element | RTL state (`conv1d_layer.state`) |
|---|---|
| Tap multiply + accumulate | `S_MAC` |
| Shift + bias add + saturate | `S_BIAS` |
| `out_valid` pulse | `S_OUTPUT` |
| `pos` increment, loop or exit | `S_NEXT` |
| `done` pulse | `S_DONE` |

## Output sizing

`SEQ_OUT = SEQ_IN - KERNEL + 1 = 81 - 21 + 1 = 61` — this is "valid"
(non-padded) convolution, matching the simulation assertion in
`bilstm_cnn_top` that checks for exactly 61 output samples per sequence.

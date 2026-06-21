# 03 — Per-neuron MAC pipeline, signal-flow style (shared shape: layer1/2/3_compute)

**File:** `03_neq_neuron_mac_signalflow.drawio`
**Source RTL:** the `generate ... for (i = 0; i < N; i++) begin : L*_MAC` block
inside `layer1_compute.sv`, `layer2_compute.sv`, and `layer3_compute.sv`

## What this diagram shows

The single per-neuron datapath that's instantiated **N times in parallel**
(32 times in layer 1 and 2, 2 times in layer 3) to form one dense layer.
All three layers share the exact same pipeline shape; they differ only in
how many multiply lanes run per cycle and how many ROM-fetch ticks it takes
to read every weight a neuron needs.

## Notation used — true signal-flow semantics throughout

Unlike diagrams 01 and 04, every circle in this diagram is a real arithmetic
operation and every square is a real register — no notational
substitutions here, same as the LSTM cell diagram from the BiLSTM project.

| Symbol | Meaning |
|---|---|
| Circle with `x` | Multiplier (one weight × one input) |
| Circle with `+` | Adder |
| Square labeled `z-1` | A clocked register |
| Rounded box | A ROM macro or a named functional block (mux, shift, saturate) |

## How the layer parameters change the picture

| Layer | Inputs per neuron | Mult lanes per tick | Fetch ticks | Fire tick | Weight ROM banks | Activation |
|---|---|---|---|---|---|---|
| `layer1_compute` | 10 (5×I, 5×Q) | 3 | tick 2–4 (3 ticks) | 7 | 1 (`L1_W_ROM_MACRO`) | ReLU |
| `layer2_compute` | 32 | 6 | tick 2–7 (6 ticks) | 9 | 2 (`L2A`/`L2B_W_ROM_MACRO`) | ReLU |
| `layer3_compute` | 32 | 6 | tick 2–7 (6 ticks) | 9 | 2 (`L3A`/`L3B_W_ROM_MACRO`) | **linear** (no ReLU) |

The diagram draws 2 multiply lanes explicitly (`n_m1`, `n_m2`) with a `...`
placeholder for the rest, since layer 1 has 3 lanes and layers 2/3 have 6 —
drawing all 6 would just repeat the same shape three more times.

## Walking the pipeline left to right

1. **ROM address generation** (`n_addr`): each neuron `i` computes its own
   weight address as `(i * N_FETCH) + (tick - 1)`, where `N_FETCH` is 4 for
   layer 1 and 6 for layers 2/3. This is why layer 1's weight ROM is
   addressed 0–127 (32 neurons × 4 slots, even though only 3 are used per
   neuron — the 4th slot pads the per-neuron stride) while layer 2/3 use
   6-wide strides per neuron per bank.

2. **ROM read** (`n_rom`, `n_biasrom`): the weight ROM macro and bias ROM
   macro are both **black-box** modules (see `rom_macros.sv`) — at the
   netlist level these are unresolved black boxes that the ASIC backend
   substitutes with real foundry SRAM/ROM macros. Read latency is exactly
   1 cycle: address at tick T, data valid at tick T+1.

3. **Input mux** (`n_inmux`): selects which of the latched inputs
   (`win_I/Q` for layer 1, `l1_out`/`l2_out` for layers 2/3) feed the
   multipliers this tick, based on the current tick value.

4. **Multiply stage** (`n_m1`, `n_m2`, ...): each lane computes
   `input × weight`, registered into `p*_reg` the same cycle (`n_p1`,
   `n_p2`).

5. **Adder tree, stage 1** (`n_add1` → `n_sum1`): pairs of products are
   summed and registered. Layer 1 sums 2 of its 3 products this way (the
   3rd, `p3_reg`, is carried forward via a separate delay register,
   `p3_delay_reg`, to stay aligned). Layers 2/3 use 3 adders to reduce 6
   products down to 3 partial sums (`sum1/sum2/sum3_reg`).

6. **Accumulator** (`n_accadd` + `n_accz`): all partial sums across every
   fetch tick are accumulated into one running total per neuron, starting
   from `tick >= 4` (the 2-cycle pipeline delay between fetch and
   accumulate is intentional — it gives the multiply and adder-tree stages
   time to settle before the accumulator starts consuming their output).

7. **Rescale** (`>>14`): undoes the Q1.14 fixed-point growth from
   multiplication.

8. **Bias add** (`n_badd`): adds the neuron's bias value from the bias ROM.

9. **Activation** (`n_relu`): ReLU clamps negative values to zero — present
   in layers 1 and 2, **absent** in layer 3, since the final I/Q output
   needs to be able to go negative.

10. **Saturate** (`n_sat`): clamps the final value to the signed 16-bit
    range `[-32768, 32767]` before truncating to 16 bits.

11. **Output register** (`n_out`): `l*_out[i]` is written only on the
    layer's final tick (7 for layer 1, 9 for layers 2/3), at the same moment
    the layer's `valid_out` pulses — see diagram 04 for the controller that
    drives this.

## Why this is genuinely parallel hardware, not time-multiplexed

This whole pipeline (ROM address logic through output register) is wrapped
in a Verilog `generate` loop and instantiated once per neuron — 32 separate,
independent copies for layer 1 and layer 2, 2 separate copies for layer 3.
Every neuron computes simultaneously; the "ticks" in this design are purely
about *streaming weights in from ROM over several cycles* (since 10 or 32
weights can't all be read from a narrow ROM port in one cycle), not about
sharing one neuron's hardware across many logical neurons the way
`lstm_cell_flat` shared one MAC unit across 140 gates in the BiLSTM project.

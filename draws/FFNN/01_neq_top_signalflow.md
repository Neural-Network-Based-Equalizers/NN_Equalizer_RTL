# 01 — Top-level signal flow (`neural_eq_top`)

**File:** `01_neq_top_signalflow.drawio`
**Source RTL:** `neural_eq_top.sv`

## What this diagram shows

The complete dataflow of the neural equalizer ASIC, from raw I/Q samples in
to equalized I/Q samples out. Unlike the BiLSTM project, this design has
**no central FSM** — it's a straight feedforward pipeline of four stages
connected by simple ready/valid-style handshakes.

## Notation used

| Symbol | Meaning |
|---|---|
| Square box | A module instance (a synthesizable RTL block) |
| Arrow | Direction of dataflow, labeled with the actual signal names that cross the boundary |

This diagram doesn't need the circle/adder vocabulary that diagrams 02-04
use, because at the top level there's no arithmetic happening directly —
just module-to-module data and valid signals.

## Stage-by-stage walkthrough

1. **`input_window_ctrl`** — maintains a 5-tap sliding window of the last 5
   I/Q sample pairs (`win_I[0:4]`, `win_Q[0:4]`), pulsing `v_win` once per
   new valid sample (after the window first fills). See diagram 02 for
   internal detail.

2. **`layer1_compute`** — 32 neurons computed **in parallel**, each
   consuming all 10 window values (5×I + 5×Q) over a 3-cycle ROM-fetch
   pipeline, firing all 32 outputs together after a fixed 7-tick latency.
   ReLU activation. See diagram 03 for the per-neuron MAC structure and
   diagram 04 for the tick sequencing.

3. **`layer2_compute`** — 32 neurons in parallel, each consuming all 32
   layer-1 outputs over a 6-cycle ROM-fetch pipeline (dual weight ROM
   banks A/B read simultaneously), firing after a 9-tick latency. ReLU.

4. **`layer3_compute`** — only 2 neurons (the final I and Q outputs), same
   6-cycle dual-bank structure as layer 2, 9-tick latency, but **linear**
   activation (no ReLU) since these are the equalizer's final output
   values, not hidden activations.

## Why there's no shared FSM

Each layer module owns its own local `busy`/`tick` register pair and reacts
only to its own `valid_in`. The moment one layer's `valid_out` pulses, the
next layer's `valid_in` goes high on the same wire — this is enough to chain
all four stages together with zero coordination logic at the top level.
Contrast this with `bilstm_cnn_top`, which needed a 13-state FSM because its
LSTM layers were *time-multiplexed* (one physical cell reused 4 times); here
every neuron in every layer has dedicated hardware, so there's nothing to
schedule.

## Latency and throughput

| Stage | Per-sample latency |
|---|---|
| `input_window_ctrl` | 1 cycle (shift) |
| `layer1_compute` | 7 cycles |
| `layer2_compute` | 9 cycles |
| `layer3_compute` | 9 cycles |

Because each layer is internally pipelined and can accept a new `valid_in`
on the very cycle it fires (the `tick == FINAL_TICK && valid_in` branch
visible in all three layer modules clears the accumulator for the next
sample immediately), the design can, in principle, accept a new input sample
every cycle and have results emerge continuously — true streaming
throughput, at the cost of the fixed end-to-end latency shown above for any
single sample.

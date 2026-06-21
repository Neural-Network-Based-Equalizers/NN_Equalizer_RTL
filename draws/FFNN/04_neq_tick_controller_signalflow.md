# 04 — Per-layer tick/busy controller, signal-flow style

**File:** `04_neq_tick_controller_signalflow.drawio`
**Source RTL:** the `always_ff` block at the top of `layer1_compute.sv`,
`layer2_compute.sv`, and `layer3_compute.sv` (each layer has its own
independent copy of this controller)

## What this diagram shows

The small state machine that sequences each layer's ROM-fetch pipeline and
decides when to assert `valid_out`. This is **not** a single shared
controller — every layer module (`layer1_compute`, `layer2_compute`,
`layer3_compute`) instantiates its own private copy, parameterized only by
how many ticks its pipeline needs.

## Notation used

| Symbol | Meaning |
|---|---|
| Circle | One controller state |
| Solid arrow | Transition that always fires (or fires on the labeled condition) |
| Dashed arrow | A repeat/self-loop condition |

> **Caveat (same as the BiLSTM FSM diagram):** circles here represent
> controller states, not arithmetic operations — a deliberate notational
> reuse for visual consistency with the MAC-pipeline diagrams, not a literal
> signal-flow adder.

## State-by-state reference

| State | What happens | RTL condition |
|---|---|---|
| `IDLE` (`busy=0`) | Layer is idle, waiting for a new input | — |
| `tick=1`, latch inputs | On `valid_in && !busy`: sets `busy<=1`, `tick<=1`, latches the current inputs into `*_latched_in[]` | `valid_in && !busy` |
| `tick=2 .. FINAL_TICK-1`, pipeline fill | Each cycle: presents the next weight-ROM address, lets multiplies/adds/accumulate propagate through the pipeline registers | `tick++` every cycle while busy |
| `tick = FINAL_TICK`, fire | Final accumulate + bias + activation + saturate all complete combinationally and are registered into the output array; `valid_out` pulses for exactly one cycle | `tick == FINAL_TICK` |

`FINAL_TICK` is **7** for `layer1_compute` and **9** for both
`layer2_compute` and `layer3_compute` — the only structural difference
between the three controllers.

## Back-to-back sample handling

The two arrows leaving the `fire` state capture the two real possibilities
in the RTL:

- **No new sample waiting** (solid arrow back to `IDLE`): the layer goes
  idle and waits for the next `valid_in`.
- **A new sample is already waiting** (dashed arrow straight to `tick=1`):
  if `valid_in` is already asserted on the very cycle the layer fires, the
  RTL's accumulator-clear logic (`l*_busy && l*_tick == FINAL_TICK &&
  valid_in`) lets the pipeline restart immediately with zero idle cycles in
  between — this is what makes the whole `neural_eq_top` pipeline capable
  of sustained back-to-back throughput rather than stalling between every
  sample.

## Why there's no single shared FSM across all three layers

Each of `layer1_compute`, `layer2_compute`, and `layer3_compute` is a
self-contained module with its own `busy`/`tick` register pair and reacts
only to its own local `valid_in` input. There's no top-level state machine
in `neural_eq_top.sv` coordinating *which* layer should be active — instead,
each layer's `valid_out` directly drives the next layer's `valid_in`, and
because every layer is internally pipelined (able to accept new work the
instant it finishes the previous sample), the three independent controllers
naturally stay in lock-step without needing to talk to each other.

This is the central architectural difference from `bilstm_cnn_top` in the
BiLSTM project: there, one physical LSTM cell had to be *time-shared* four
ways, which required a 13-state top-level FSM to track which of the four
passes was active and where in the 81-step sweep it was. Here, every neuron
in every layer has dedicated hardware, so each layer only ever needs to
track its own short, fixed-length ROM-fetch pipeline.

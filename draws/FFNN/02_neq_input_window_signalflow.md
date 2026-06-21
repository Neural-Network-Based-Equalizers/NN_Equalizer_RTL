# 02 — Input window control, signal-flow style (`input_window_ctrl`)

**File:** `02_neq_input_window_signalflow.drawio`
**Source RTL:** `input_window_ctrl.sv`

## What this diagram shows

The 5-tap sliding shift register that buffers incoming I/Q samples for
`layer1_compute`, plus the silence-detection/flush logic that drains the
window when input stops arriving — a real-world concern that doesn't show
up in a textbook FIR diagram but matters for an actual ASIC equalizer that
has to handle gaps in the input stream.

## Notation used

| Symbol | Meaning |
|---|---|
| Square labeled `z-1` | One tap of the shift register (one `win_I[k]` / `win_Q[k]` storage element) |
| Circle with `x` | A gating/multiplexing decision (not literal multiplication — see note) |
| Arrow | Direction of dataflow |

> **Note:** the `valid_out gate` circle is drawn with an `x` symbol for
> visual consistency with the other diagrams, but in the RTL it's actually
> a combinational condition (`fill_cnt`, `flushing_active` controlling when
> `valid_out` is asserted), not a multiplier.

## The shift register (top of diagram)

Only the I channel is drawn (Q is bit-for-bit identical, parallel
hardware). On every cycle where `valid_in` is high:

```
win_I[0] <= win_I[1]
win_I[1] <= win_I[2]
win_I[2] <= win_I[3]
win_I[3] <= win_I[4]
win_I[4] <= in_I        // newest sample enters here
```

This is a textbook FIR-style tap delay line — the diagram draws it as 5
`z⁻¹` boxes chained right-to-left so the newest sample (`win_I[4]`) is on the
right and the oldest (`win_I[0]`) is on the left, matching the order
`layer1_compute` expects when it reads `win_I[0..4]`.

## Fill counter and the "ramp-up" valid pulse

`fill_cnt` counts the first 3 incoming samples. Because the window is 5 taps
wide but `layer1_compute` only needs a valid window starting from the 3rd
sample onward (it always reads `win_I[0:4]`, which is meaningful once at
least 3 real samples plus the 2 `INIT_VAL`-filled slots have shifted
through), `valid_out` pulses for the first time at `fill_cnt == 2` (the 3rd
sample) and then once per sample thereafter.

## Silence detection and flush (bottom of diagram)

If `valid_in` stays low for `TIMEOUT_CYCLES` (50) consecutive cycles while
the window already has at least 3 real samples in it (`fill_cnt >= 3`), the
module assumes the input stream has gone idle and enters `flushing_active`.
It then pushes `INIT_VAL` (`-9830`, a fixed dummy fill value) through the
window using **two flush pulses spaced 8 cycles apart**. That 8-cycle
spacing isn't arbitrary — the RTL comment notes it matches the minimum
period needed to drain `layer1_compute`'s 7-tick synchronous-ROM pipeline,
so each flush sample gets a full, uninterrupted pass through the downstream
pipeline rather than colliding with a previous one still in flight.

## Why this matters for the rest of the pipeline

Every value that reaches `layer1_compute` — whether a real I/Q sample or a
flush `INIT_VAL` — looks identical from layer 1's point of view; it just
sees `win_I[0:4]`, `win_Q[0:4]`, and a `valid_out` pulse. This is what lets
`input_window_ctrl` handle the "stream has paused" case entirely on its own,
without `layer1_compute`, `layer2_compute`, or `layer3_compute` needing any
awareness of silence/flush logic at all.

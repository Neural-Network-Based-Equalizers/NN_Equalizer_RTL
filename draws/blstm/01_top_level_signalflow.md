# 01 — Top-level signal flow (`bilstm_cnn_top`)

**File:** `01_top_level_signalflow.drawio`
**Source RTL:** `bilstm_cnn_top.sv`

## What this diagram shows

The full dataflow of the BiLSTM + Conv1D equalizer, from raw I/Q samples in to
equalized I/Q samples out. It captures the four major processing stages and
the three large memory buffers that connect them.

## Notation used

This diagram reuses the circle/square vocabulary from classic DSP signal-flow
diagrams (the same style as a CIC filter or FIR structure):

| Symbol | Meaning here |
|---|---|
| Square box labeled `z⁻¹ × N` | A register array / buffer of `N` storage elements (not a single delay — see note below) |
| Rounded rectangle | A macro functional unit (an entire RTL module instance, e.g. one LSTM pass or the conv layer) |
| Circle with `+` | A **concatenation** point, not arithmetic addition (see caveat below) |
| Arrow | Direction of dataflow |

> **Important caveat:** the `+` circles in this diagram (`cat1`, `cat2`) do
> **not** represent arithmetic addition. In strict signal-flow notation a
> circle is always an adder. Here they stand in for the RTL's bit
> concatenation of the forward and backward hidden-state vectors into one
> wider buffer (`bl1_buf`, `bl2_buf`). This is a deliberate notational
> compromise to keep the diagram visually consistent with the other three —
> if this diagram is reused in a formal report, caption it accordingly.

## Stage-by-stage walkthrough

1. **Input buffer (`in_buf`)** — 162 entries (81 timesteps × I/Q), filled one
   sample per cycle while `valid_in` is asserted. `in_ready` goes high once
   all 81 timesteps have been captured.

2. **Layer 1 BiLSTM (`l1f`, `l1b`)** — a single physical `lstm_cell_flat`
   instance (`INPUT_SIZE=2`, `HIDDEN_SIZE=35`) is reused twice:
   - **Forward pass**: `t_idx` sweeps 0→80, `is_bwd=0`, weight ROM offset 0.
   - **Backward pass**: `t_idx` sweeps 80→0, `is_bwd=1`, weight ROM offset
     applied via `l1_off_w/rw/b`.
   Both passes write into separate result arrays (`l1f_h`, `l1b_h`); the
   hardware itself is identical between the two boxes drawn here.

3. **Concatenation (`cat1` → `bl1_buf`)** — for each timestep, the 35-wide
   forward hidden state and 35-wide backward hidden state are concatenated
   into a 70-wide feature vector, stored across 81 timesteps → 5670 total
   16-bit words.

4. **Layer 2 BiLSTM (`l2f`, `l2b`)** — same reuse pattern as layer 1, but with
   `INPUT_SIZE=70` (since it consumes `bl1_buf` instead of raw I/Q) and its
   own independent weight set (`L2_W`, `L2_RW`, `L2_b`).

5. **Concatenation (`cat2` → `bl2_buf`)** — same structure as step 3, producing
   the final 70-wide-per-timestep feature buffer that feeds the output layer.

6. **Conv1D layer (`conv`)** — a 21-tap, 70-channel-in/2-channel-out
   convolution over `bl2_buf`, producing 61 valid output positions
   (`SEQ_IN − KERNEL + 1`).

7. **Output** — `out_I`, `out_Q` stream out one pair per `out_valid` pulse;
   `seq_done` marks the end of the full 81-sample sequence.

## What drives the sequencing

None of the transitions in this diagram are free-running — every stage
boundary is gated by the control FSM in `bilstm_cnn_top` (signal `mst`,
states 0–12). See `04_fsm_signalflow.drawio` / its companion `.md` for the
exact state-by-state schedule, including the `t_idx` loop conditions that
drive the forward/backward sweep in each LSTM layer.

## Key architectural takeaway

There is **no parallel hardware** for the four LSTM passes — one physical
`lstm_cell_flat` is time-multiplexed four times (L1 fwd, L1 bwd, L2 fwd, L2
bwd), distinguished only by `is_bwd` and the weight ROM offset signals
(`off_w`, `off_rw`, `off_b`). This is a deliberate area/latency tradeoff:
roughly 4× the latency of a fully unrolled design, in exchange for needing
only one LSTM cell's worth of multiplier/adder/LUT hardware instead of four.

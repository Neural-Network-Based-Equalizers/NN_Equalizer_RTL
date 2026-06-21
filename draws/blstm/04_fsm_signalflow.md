# 04 — Top-level control FSM, signal-flow style (`bilstm_cnn_top.mst`)

**File:** `04_fsm_signalflow.drawio`
**Source RTL:** the `mst`/`t_idx`/`is_bwd` state register and `case` block in
`bilstm_cnn_top.sv`

## What this diagram shows

The 13-state controller (`mst`, states `0`–`12`) that sequences the entire
pipeline — every transition in diagrams 01, 02, and 03 is ultimately gated by
this state machine. It is drawn with the same circle-and-arrow vocabulary as
the rest of the set, but here the circles represent **FSM states**, not
arithmetic operations.

## Notation used

| Symbol | Meaning |
|---|---|
| Circle | One value of `mst` (state) |
| Solid arrow | Unconditional or single-condition transition |
| Dashed arrow | A self-loop / repeat-until condition (the `t_idx` sweep) |
| Arrow label | The condition that must hold for that transition to fire |

> **Caveat (same as diagram 01):** circles in strict signal-flow notation
> mean "adder." Here they mean "FSM state." This is a deliberate notational
> reuse for visual consistency across the four diagrams, not a claim that
> state transitions are arithmetic. Caption accordingly if used in a formal
> report.

## State-by-state reference

| State | Name in RTL | What happens | Exit condition |
|---|---|---|---|
| `0` | IDLE | Waits for the input buffer to fill | `in_ready` → state `1` |
| `1` | L1 start (fwd) | Pulses `l1_start`, `is_bwd=0` | always → state `2` |
| `2` | L1 wait, `t_idx++` | Waits for `l1_done`; stores `l1f_h[t_idx]` | `t_idx<80` → loop to `1`; `t_idx=80` → state `3` (sets `is_bwd=1`) |
| `3` | L1 start (bwd) | Pulses `l1_start` again, same physical cell | always → state `4` |
| `4` | L1 wait, `t_idx--` | Waits for `l1_done`; stores `l1b_h[t_idx]` | `t_idx>0` → loop to `3`; `t_idx=0` → state `5` |
| `5` | Concat → `bl1_buf` | Merges `l1f_h`/`l1b_h` into 70-wide buffer, `t_idx` 0→80 | `t_idx=80` → state `6` (sets `is_bwd=0`) |
| `6` | L2 start (fwd) | Pulses `l2_start`, `is_bwd=0` | always → state `7` |
| `7` | L2 wait, `t_idx++` | Waits for `l2_done`; stores `l2f_h[t_idx]` | `t_idx<80` → loop to `6`; `t_idx=80` → state `8` (sets `is_bwd=1`) |
| `8` | L2 start (bwd) | Pulses `l2_start` again | always → state `9` |
| `9` | L2 wait, `t_idx--` | Waits for `l2_done`; stores `l2b_h[t_idx]` | `t_idx>0` → loop to `8`; `t_idx=0` → state `10` |
| `10` | Concat → `bl2_buf` | Merges `l2f_h`/`l2b_h`, `t_idx` 0→80; triggers conv `start` at `t_idx=80` | `t_idx=80` → state `11` |
| `11` | Conv stream | Latches `out_I`/`out_Q` whenever `conv_v` fires; asserts `out_valid` | `conv_d` → state `12` |
| `12` | Done | Pulses `seq_done` for one cycle | always → state `0` |

## The two loop shapes you'll notice

Every LSTM layer pass (states `1↔2` and `3↔4` for layer 1, `6↔7` and `8↔9`
for layer 2) follows the same two-state pattern:
- **"start" state**: pulses the cell's `start` signal for one cycle.
- **"wait" state**: holds until `done`, then either re-enters "start" with
  `t_idx` advanced, or falls through once the full 81-step sweep finishes.

This is why the diagram has a repeating dashed self-loop on `2→1`, `4→3`,
`7→6`, and `9→8` — these are the four 81-cycle (approximately) sweeps that
dominate the total latency of the design.

## Two ways out of state 11

1. **Normal completion**: `conv_d` (the conv1d layer's `done` pulse) takes
   the FSM to state `12`, which pulses `seq_done` and returns to `0`.
2. **External reset mid-sequence**: `seq_start` (dashed arrow, drawn on the
   right side of the diagram) can interrupt processing from state `11`
   (or, per the RTL, from any state) and force the FSM back to state `0`,
   resetting `in_cnt` and `in_ready` so a new sequence can begin. This is
   the same priority-reset behavior visible in the RTL's `always` block,
   where `seq_start` is checked before the `processing` flag.

## Why this matters for the rest of the design

Every `t_idx` boundary condition in this table (`t_idx<80`, `t_idx=80`,
`t_idx>0`, `t_idx=0`) is what drives the forward/backward sweep direction
shown abstractly in diagram 01's "Forward pass" / "Backward pass" boxes, and
what gates exactly when `l1_start`/`l1_clear`/`l2_start`/`l2_clear` pulse in
the RTL (`assign l1_start = (mst==1 || mst==3); assign l1_clear = (mst==1 &&
t_idx==0) || (mst==3 && t_idx==80);` and the analogous lines for layer 2).

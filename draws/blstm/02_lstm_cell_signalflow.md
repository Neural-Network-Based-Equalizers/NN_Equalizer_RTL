# 02 — LSTM cell datapath, signal-flow style (`lstm_cell_flat`)

**File:** `02_lstm_cell_signalflow.drawio`
**Source RTL:** `lstm_cell_flat` module inside `bilstm_cnn_top.sv`
(functionally identical to the standalone `lstm_cell.sv`)

## What this diagram shows

The true arithmetic datapath inside one LSTM cell, drawn with strict
signal-flow notation — every circle here **is** a real multiplier or adder,
every square **is** a real register, matching the convention of your CIC
reference image exactly (unlike diagram 01, nothing here is a notational
stand-in).

## Notation used

| Symbol | Meaning |
|---|---|
| Circle with `x` | Multiplier |
| Circle with `+` | Adder |
| Square labeled `z⁻¹` | A clocked register (one cycle of state) |
| Rounded box labeled `LUT` | A 512-entry lookup table ROM (sigmoid or tanh) |

## Section 1 — gate pre-activation (top half of diagram)

This section computes one gate's pre-activation value `z_val[g]` for
`g ∈ {i, f, g, o}`. The RTL does this serially over two passes:

1. **Input-weight MAC** (state `S_MAC_W` / `1`): `x_data × w_rom[k,g]`,
   accumulated over `k = 0 .. INPUT_SIZE-1`.
2. **Recurrent-weight MAC** (state `S_MAC_RW` / `2`): `h_reg[k] × rw_rom[k,g]`,
   accumulated over `k = 0 .. HIDDEN_SIZE-1`, added into the *same*
   accumulator as step 1.

Both passes share one accumulator register (`acc[g]`, 48-bit) — drawn as a
single adder circle feeding back through its own `z⁻¹`. This matches exactly
how an integrator stage works in a CIC filter; the only difference is the
multiplier input switches source partway through the accumulation.

After both MAC passes finish:
```
z_val[g] = (acc[g] >> 14) + b_rom[g]
```
the `>>14` box implements the Q1.14 fixed-point rescale, and the final adder
applies the bias.

`z_val` then splits per-unit into the four gate pre-activations `z_i, z_f,
z_g, z_o` (one set per hidden unit, processed serially over `u_cnt = 0..34`).

## Section 2 — activation lookup

Each `z_*` value is **clamped and scaled** by `get_lut_idx()` (not drawn as a
separate box here — folded into the LUT block) and used to index a 512-entry
ROM:
- `z_i, z_f, z_o` → **sigmoid** LUT → gates `g_i, g_f, g_o`
- `z_g` → **tanh** LUT → gate `g_g`

This is the key area-saving design decision in this RTL: rather than
synthesizing a CORDIC or polynomial approximator for the nonlinearities, both
activation functions are pre-computed offline and stored as ROM content —
the hardware cost is just an address computation and a memory read.

## Section 3 — cell and hidden state update (bottom half)

```
c_new = sat16( (g_f * c_prev >> 14) + (g_i * g_g >> 14) )
h_new = sat16( g_o * tanh(c_new) >> 14 )
```

- `g_f * c_prev` (forget gate times previous cell state) and `g_i * g_g`
  (input gate times candidate state) are each computed by their own
  multiplier circle, right-shifted by 14, then summed by `add_c`.
- The sum is saturated to 16 bits (`sat16`) to produce `c_new`, which is
  written back into the `c_reg` register (`z⁻¹`) — this is the recurrent
  feedback loop, shown as a dashed line back to `c_prev`.
- `c_new` is also fed through a second tanh LUT lookup, multiplied by the
  output gate `g_o`, shifted, and saturated to produce `h_new`, which is
  written into `h_reg`.

## Why the accumulator and state registers are drawn as `z⁻¹`

Both `acc[g]` and `c_reg`/`h_reg` are literally implemented in the RTL as
`reg` arrays updated on `posedge clk` — functionally indistinguishable from
the `z⁻¹` delay element in a textbook signal-flow diagram. Drawing them this
way makes the serial, time-multiplexed nature of this design visually
obvious: this is one hardware MAC unit reused 4 (gates) × 35 (hidden units)
× 2 (weight matrices) times per LSTM step, not a parallel array of 140
multipliers.

## Cross-reference to RTL states

| Diagram stage | RTL state (`lstm_cell_flat.state`) |
|---|---|
| Input-weight MAC | `S_MAC_W` (`1`) |
| Recurrent-weight MAC | `S_MAC_RW` (`2`) |
| Bias add → `z_val` | `S_BIAS` (`3`) |
| Per-unit gate load (`r_zi`, `r_zf`, ...) | `S_ACT_LOAD` (`4`) |
| `c_new`, `h_new` computed and stored | `S_ACT_EXEC` (`5`) |
| `done` pulse | `S_DONE` (`6`) |

"""
=============================================================================
  NN EQUALIZER — FULL BIT-WIDTH ANALYSIS SCRIPT
  Covers every signal in the 3-layer RTL datapath.
  Architecture: Input(10) → Dense32/ReLU → Dense32/ReLU → Dense2/Linear
  Fixed-Point Format: Q1.14  (1 sign bit, 1 integer bit, 14 fractional bits)
=============================================================================
"""

import tensorflow as tf
import numpy as np
import os

# ─────────────────────────────────────────────────────────────────────────────
# 1.  LOAD MODEL
# ─────────────────────────────────────────────────────────────────────────────
model = tf.keras.models.load_model('my_equalizer_model.keras')

# Extract weights and biases for all 3 dense layers
layers_data = []
for layer in model.layers:
    w = layer.get_weights()
    if len(w) == 2:                       # (weight_matrix, bias_vector)
        layers_data.append({'name': layer.name,
                            'W': w[0],    # shape (N_IN, N_OUT)
                            'b': w[1]})   # shape (N_OUT,)

assert len(layers_data) == 3, f"Expected 3 dense layers, found {len(layers_data)}"

# ─────────────────────────────────────────────────────────────────────────────
# 2.  FIXED-POINT PARAMETERS
# ─────────────────────────────────────────────────────────────────────────────
FRAC_BITS    = 14        # Q1.14 fractional bits (weights, inputs, outputs)
SCALE_FACTOR = 5.0       # Input scaling factor (from notebook)

# Inputs arrive already divided by SCALE_FACTOR → range [-1, +1] (Q1.14)
MAX_INPUT_VAL = 1.0      # after /5 normalisation

# ─────────────────────────────────────────────────────────────────────────────
# 3.  HELPER FUNCTIONS
# ─────────────────────────────────────────────────────────────────────────────
def signed_bits_needed(max_abs_val):
    """Minimum signed bits to represent ±max_abs_val (integer perspective)."""
    if max_abs_val <= 0:
        return 1
    return int(np.ceil(np.log2(max_abs_val + 1))) + 1   # +1 for sign bit

def fixed_point_bits(max_abs_val, frac_bits):
    """Total fixed-point bits = integer-bits + fractional bits."""
    int_bits = signed_bits_needed(max_abs_val)
    return int_bits + frac_bits

def to_fixed(val, frac_bits):
    """Convert float to Q-format integer (for reference/range display)."""
    return int(round(val * (2 ** frac_bits)))

# ─────────────────────────────────────────────────────────────────────────────
# 4.  ITERATE THROUGH EACH LAYER AND EVERY SIGNAL
# ─────────────────────────────────────────────────────────────────────────────
lines = []

def hdr(s):
    lines.append(s)

def row(label, max_abs, comment=''):
    int_b   = signed_bits_needed(max_abs)
    frac_b  = FRAC_BITS
    total_b = int_b + frac_b
    q_fmt   = f"Q{int_b-1}.{frac_b}"   # Qm.n where m = int bits minus sign
    lines.append(f"  {label:<38s}  max_abs={max_abs:>12.4f}  "
                 f"int_bits={int_b:>2d}  frac={frac_b:>2d}  "
                 f"total={total_b:>3d}b  fmt={q_fmt:<9s}  {comment}")

hdr("=" * 100)
hdr("  NN EQUALIZER — FULL FIXED-POINT BIT-WIDTH ANALYSIS")
hdr("  Architecture : Input(10) → Dense32/ReLU → Dense32/ReLU → Dense2/Linear")
hdr(f"  Q Format     : Q1.{FRAC_BITS}  (16-bit words for weights/inputs/outputs)")
hdr(f"  Input scale  : ÷{SCALE_FACTOR}  → normalised range [-1.0, +1.0]")
hdr("=" * 100)

# ── GLOBAL: input bus ────────────────────────────────────────────────────────
hdr("\n── GLOBAL INPUT BUS ─────────────────────────────────────────────────────")
row("input[i]  (after ÷5 scale)", MAX_INPUT_VAL, "→ fits in 16-bit Q1.14")

# ── PER-LAYER ANALYSIS ───────────────────────────────────────────────────────
layer_cfg = [
    dict(n_in=10, n_out=32, act='ReLU',   input_max=MAX_INPUT_VAL),
    dict(n_in=32, n_out=32, act='ReLU',   input_max=None),   # filled in loop
    dict(n_in=32, n_out=2,  act='Linear', input_max=None),
]

prev_neuron_out_max = MAX_INPUT_VAL   # tracks max value flowing between layers

for li, ld in enumerate(layers_data):
    layer_name  = ld['name']
    W           = ld['W']              # (N_IN, N_OUT)
    b           = ld['b']              # (N_OUT,)
    cfg         = layer_cfg[li]
    N_IN        = cfg['n_in']
    N_OUT       = cfg['n_out']
    act         = cfg['act']
    input_max   = prev_neuron_out_max  # output of previous layer

    w_abs_max = float(np.max(np.abs(W)))
    b_abs_max = float(np.max(np.abs(b)))

    # ── Worst-case accumulator before shift (MAC loop over N_IN terms) ──────
    # Each term  = input[i] × weight[i]
    # max product  = input_max × w_abs_max
    # After N_IN additions + no overflow guard
    max_product      = input_max * w_abs_max            # single multiply
    max_acc_pre_bias = N_IN * max_product               # MAC loop worst case

    # Accumulator stores N_IN accumulated 32-bit products (Q2.28)
    # The product of two Q1.14 numbers is Q2.28 (32-bit)
    # After accumulating N_IN products the integer growth is log2(N_IN) bits
    acc_growth_bits  = int(np.ceil(np.log2(N_IN)))     # extra guard bits

    # Post-MAC-loop arithmetic right-shift by FRAC_BITS (>>> 14)
    max_acc_shifted  = max_acc_pre_bias                 # magnitude unchanged after >>14
                                                         # (shift rescales int part)

    # Bias addition (bias is in Q1.14, already matches shifted scale)
    max_after_bias   = max_acc_shifted + b_abs_max

    # ReLU clips negatives → max_abs is same as max_after_bias for positive side
    if act == 'ReLU':
        max_activation_out = max_after_bias              # negatives become 0
    else:
        max_activation_out = max_after_bias              # linear pass-through

    # Saturate to 16-bit signed → clamp to [-32768, 32767] Q1.14
    max_sat_out = min(max_activation_out, 32767 / (2**FRAC_BITS))
    # In practice saturation = 1.99993896484375 (max of Q1.14)
    sat_limit   = 32767.0 / (2**FRAC_BITS)

    # ── Report ────────────────────────────────────────────────────────────────
    hdr(f"\n{'─'*100}")
    hdr(f"  LAYER {li+1} — {layer_name.upper()}   [{N_IN} inputs → {N_OUT} neurons, {act}]")
    hdr(f"{'─'*100}")

    hdr("\n  [A] STORAGE — ROM / Register Banks")
    row(f"input[i]  (from prev layer / input bus)", input_max,
        "16-bit Q1.14 register bank")
    row(f"weight[j] (Weight ROM)",                  w_abs_max,
        "16-bit Q1.14 ROM word")
    row(f"bias[n]   (Bias ROM)",                    b_abs_max,
        "16-bit Q1.14 ROM word")

    hdr("\n  [B] DATAPATH — Per-cycle MAC signals")
    row("a  [input MUX output]",         input_max,    "16-bit signed input")
    row("b  [Weight ROM output]",         w_abs_max,   "16-bit signed weight")
    row("product  = a × b  (32-bit)",    max_product,
        f"32-bit Q2.28 (two Q1.14 multiplied)")

    hdr("\n  [C] ACCUMULATOR (CRITICAL PATH)")
    hdr(f"     Accumulates {N_IN} products, each Q2.28 (32-bit)")
    hdr(f"     Guard bits needed for N_IN={N_IN}: {acc_growth_bits} extra bits "
        f"({N_IN} terms → log2({N_IN})={acc_growth_bits:.1f})")

    # True accumulator width calculation
    product_int_bits = 2             # Q2.28 has 2 integer bits (1 sign + 1 mag)
    acc_int_bits     = product_int_bits + acc_growth_bits
    acc_total_bits   = acc_int_bits + (2 * FRAC_BITS)   # 2×14 = 28 frac bits
    acc_total_bits_actual = 32 + acc_growth_bits          # 32-bit product + guards

    hdr(f"     → Minimum accumulator width = {acc_total_bits_actual} bits")
    hdr(f"       (32-bit product + {acc_growth_bits} guard bits)")
    hdr(f"     → C++ uses 64-bit long long  (conservative, safe)")
    row("acc_reg  (during MAC loop)",  max_acc_pre_bias,
        f"**ACCUMULATOR** = {acc_total_bits_actual}b min / 64b (C++ match)")

    hdr("\n  [D] POST-MAC PIPELINE STAGES")
    row("shifted = acc >>> 14  (rescaled)", max_acc_shifted,
        "Q2.28 → Q2.14 (same magnitude, fewer bits stored)")
    row("biased  = shifted + bias",          max_after_bias,
        "max grows by b_abs_max")

    if act == 'ReLU':
        hdr(f"\n  [E] ACTIVATION: ReLU   (negatives → 0)")
        row("relu_out",   max_activation_out, "range [0, max_after_bias]")
    else:
        hdr(f"\n  [E] ACTIVATION: Linear (pass-through)")
        row("linear_out", max_activation_out, f"range [-{max_after_bias:.4f}, +{max_after_bias:.4f}]")

    hdr(f"\n  [F] SATURATION → 16-bit output (Q1.14, range [{-sat_limit:.6f}, +{sat_limit:.6f}])")
    if max_activation_out > sat_limit:
        hdr(f"     ⚠  SATURATION WILL OCCUR: max_before_sat={max_activation_out:.4f} "
            f"> sat_limit={sat_limit:.6f}")
        hdr(f"     → This is EXPECTED and SAFE: saturation clamps extreme values.")
    else:
        hdr(f"     ✓  No saturation: max_before_sat={max_activation_out:.6f} "
            f"≤ sat_limit={sat_limit:.6f}")
    row("neuron_out  [15:0]",  min(max_activation_out, sat_limit),
        "16-bit Q1.14 → stored in output register bank")

    # Update for next layer
    prev_neuron_out_max = min(max_activation_out, sat_limit)

# ─────────────────────────────────────────────────────────────────────────────
# 5.  FINAL SUMMARY TABLE
# ─────────────────────────────────────────────────────────────────────────────
hdr(f"\n{'='*100}")
hdr("  FINAL RTL BIT-WIDTH SUMMARY TABLE")
hdr(f"{'='*100}")
hdr(f"  {'Signal':<40s}  {'Width':>7s}  {'Format':<10s}  Notes")
hdr(f"  {'-'*40}  {'-'*7}  {'-'*10}  {'-'*36}")

summary_rows = [
    ("input[i]  (input bus / pipeline regs)",  "16-bit",  "Q1.14",  "signed, ÷5 normalised"),
    ("weight[j] (Weight ROM words)",            "16-bit",  "Q1.14",  "signed"),
    ("bias[n]   (Bias ROM words)",              "16-bit",  "Q1.14",  "signed"),
    ("a  [input MUX output]",                  "16-bit",  "Q1.14",  ""),
    ("b  [Weight ROM output]",                 "16-bit",  "Q1.14",  ""),
    ("product   = a × b",                      "32-bit",  "Q2.28",  "two 16-bit Q1.14 multiplied"),
    ("ext_prod  (sign-extended product)",       "64-bit",  "Q2.28",  "sign-extended for C++ compat"),
    ("acc_reg   Layer 1 (N_IN=10)",            "37-bit",  "Qx.28",  "32+ceil(log2(10))=32+4=36→37b min; C++=64b"),
    ("acc_reg   Layer 2 (N_IN=32)",            "37-bit",  "Qx.28",  "32+ceil(log2(32))=32+5=37b min; C++=64b"),
    ("acc_reg   Layer 3 (N_IN=32)",            "37-bit",  "Qx.28",  "32+ceil(log2(32))=32+5=37b min; C++=64b"),
    ("shifted   (acc >>> 14)",                  "64-bit",  "Q2.14",  "from 64b acc, shift rescales"),
    ("biased    (shifted + bias)",              "64-bit",  "Q2.14",  "safe: extra int headroom"),
    ("relu_out / linear_out",                   "64-bit",  "Q2.14",  "before saturation"),
    ("neuron_out [15:0]  (saturated out)",      "16-bit",  "Q1.14",  "clamped to [-32768,+32767]"),
    ("output register bank  (L1,L2)",           "32×16b",  "Q1.14",  "512 bits total per layer"),
    ("output register bank  (L3)",              " 2×16b",  "Q1.14",  "I_out, Q_out"),
]

for name, width, fmt, note in summary_rows:
    hdr(f"  {name:<40s}  {width:>7s}  {fmt:<10s}  {note}")

hdr(f"\n{'='*100}")
hdr("  KEY CONCLUSIONS")
hdr(f"{'='*100}")
hdr("  1. ACCUMULATOR:  Minimum = 37-bit (worst-case Layer 2/3, N_IN=32)")
hdr("                  C++ golden uses 64-bit (long long) → RTL uses 64-bit for bit-true match")
hdr("  2. ALL STORAGE:  Weight ROM / Bias ROM / Register Banks = 16-bit Q1.14")
hdr("  3. MULTIPLIER:   16×16 = 32-bit product (standard DSP48 in FPGAs)")
hdr("  4. SATURATION:   Required at L1 and L2 outputs (values can exceed Q1.14 range)")
hdr("  5. BIAS:         Added AFTER the >>14 shift (matches C++ golden reference order)")
hdr("  6. L3 ReLU:      DISABLED (linear output layer — use_relu tied LOW)")
hdr(f"{'='*100}\n")

# ─────────────────────────────────────────────────────────────────────────────
# 6.  WRITE OUTPUT
# ─────────────────────────────────────────────────────────────────────────────
output_path = 'bit_width_analysis.txt'
with open(output_path, 'w', encoding='utf-8') as f:
    f.write('\n'.join(lines))

print(f"[DONE] Bit-width analysis written to: {os.path.abspath(output_path)}")

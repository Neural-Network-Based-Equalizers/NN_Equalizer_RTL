"""
generate_nn_targets.py
======================
Runs exact Q1.14 fixed-point neural network inference mirroring the RTL,
then computes accuracy and BER by comparing to target_voltages_hex.txt.

The target voltages are QAM symbols: {-3, -1, +1, +3}
The RTL output is Q1.14 (decode to voltage = Q1.14_signed / 16384 * 5.0)
Decision rule: round decoded voltage to nearest QAM symbol in {-3, -1, +1, +3}

Weight address in dense_layer.sv: neuron_idx * N_IN + input_idx
This means the weight file is stored as W[neuron_idx][input_idx] order.
"""

import os
import struct
import math

BASE = "d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL"

# ─────────────────────────────────────────────────────────────────
# Helper functions
# ─────────────────────────────────────────────────────────────────

def hex_to_signed16(h):
    """Convert 4-char hex string to signed 16-bit integer."""
    v = int(h, 16)
    if v >= 0x8000:
        v -= 0x10000
    return v

def to_unsigned16(v):
    """Clip and mask to 16-bit unsigned (two's complement)."""
    return int(v) & 0xFFFF

def saturate_to_16bit(v):
    """Saturate 64-bit value to signed 16-bit range [-32768, +32767]."""
    if v > 32767:
        return 32767
    if v < -32768:
        return -32768
    return int(v)

def fixed_point_mac(inputs_q14, weights_q14, n_in, n_out, use_relu, biases_q14):
    """
    Exact Q1.14 fixed-point MAC computation matching RTL dense_layer.sv:
    - Weight address: neuron_idx * N_IN + input_idx  (weights[neuron][input])
    - acc = sum( input[i] * weight[n*N_IN+i] ) for i in 0..N_IN-1
    - shifted = acc >> 14
    - biased = shifted + bias
    - if use_relu and biased < 0: biased = 0
    - output = saturate(biased, -32768, 32767)
    """
    outputs = []
    for n in range(n_out):
        acc = 0  # 64-bit accumulator
        for i in range(n_in):
            a = inputs_q14[i]
            b = weights_q14[n * n_in + i]
            # 16b × 16b → 32b Q2.28, sign-extend to 64b
            product = int(a) * int(b)  # Python handles arbitrary precision
            acc += product

        # Post-processing
        shifted = acc >> 14  # arithmetic right shift (Python >> is arithmetic for negative)
        biased = shifted + int(biases_q14[n])

        # ReLU
        if use_relu and biased < 0:
            biased = 0

        # Saturate to 16-bit
        result = saturate_to_16bit(biased)
        outputs.append(result)

    return outputs

def load_hex_weights(path):
    """Load weights from hex file, one per line."""
    weights = []
    with open(path, 'r') as f:
        for line in f:
            h = line.strip()
            if h:
                weights.append(hex_to_signed16(h))
    return weights

def decode_q14_to_voltage(q14_val):
    """Convert Q1.14 integer to actual voltage (scale back *5)."""
    return (q14_val / 16384.0) * 5.0

def qam_decision(v, constellation=(-3, -1, 1, 3)):
    """Hard decision: find nearest QAM symbol."""
    return min(constellation, key=lambda c: abs(v - c))

# ─────────────────────────────────────────────────────────────────
# Load weights
# ─────────────────────────────────────────────────────────────────

print("Loading weights...")
L1_W = load_hex_weights(f"{BASE}/data/weights/L1_W_hex.txt")  # 320 weights
L1_b = load_hex_weights(f"{BASE}/data/weights/L1_b_hex.txt")  # 32 biases
L2_W = load_hex_weights(f"{BASE}/data/weights/L2_W_hex.txt")  # 1024 weights
L2_b = load_hex_weights(f"{BASE}/data/weights/L2_b_hex.txt")  # 32 biases
L3_W = load_hex_weights(f"{BASE}/data/weights/L3_W_hex.txt")  # 64 weights
L3_b = load_hex_weights(f"{BASE}/data/weights/L3_b_hex.txt")  # 2 biases

print(f"L1 weights: {len(L1_W)}, L1 biases: {len(L1_b)}")
print(f"L2 weights: {len(L2_W)}, L2 biases: {len(L2_b)}")
print(f"L3 weights: {len(L3_W)}, L3 biases: {len(L3_b)}")

# ─────────────────────────────────────────────────────────────────
# Load input symbols
# ─────────────────────────────────────────────────────────────────

print("Loading inputs...")
input_symbols = []  # list of (re, im) as Q1.14 signed ints
with open(f"{BASE}/data/stimuli/input_symbols_hex.txt", 'r') as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 2:
            re = hex_to_signed16(parts[0])
            im = hex_to_signed16(parts[1])
            input_symbols.append((re, im))

print(f"Loaded {len(input_symbols)} input symbols")

# ─────────────────────────────────────────────────────────────────
# Load target voltages
# ─────────────────────────────────────────────────────────────────

print("Loading targets...")
targets = []  # list of (i_target, q_target) as raw signed ints (-3,-1,+1,+3)
with open(f"{BASE}/data/stimuli/target_voltages_hex.txt", 'r') as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 2:
            i_t = hex_to_signed16(parts[0])
            q_t = hex_to_signed16(parts[1])
            targets.append((i_t, q_t))

print(f"Loaded {len(targets)} target voltage pairs")

# ─────────────────────────────────────────────────────────────────
# Input scaler: divide by 5 using RTL method
# input_scaler.sv: mul_result = input * 3277; scaled = mul_result[29:14]
# ─────────────────────────────────────────────────────────────────

SCALE_FACTOR = 3277  # floor(16384/5)

def scale_input(val_q14):
    """Apply RTL pre-scaler ÷5: multiply by 3277, take bits [29:14]."""
    mul = int(val_q14) * SCALE_FACTOR  # 32-bit signed result
    # Take bits [29:14] = shift right by 14, take lower 16 bits
    shifted = mul >> 14
    # Mask to 16 bits (two's complement)
    result = shifted & 0xFFFF
    if result >= 0x8000:
        result -= 0x10000
    return result

# ─────────────────────────────────────────────────────────────────
# Run inference on all 10000 symbols using sliding window
# ─────────────────────────────────────────────────────────────────

# Sliding window of 5 I+Q samples (10 values total)
# Window order: [re0, im0, re1, im1, ..., re4, im4]
# (oldest to newest, matching shift register behavior)

print("\nRunning fixed-point inference...")

predictions = []  # list of (i_pred_q14, q_pred_q14) for every 5th sample
output_count = 0
error_count = 0  # symbol errors
bit_error_count = 0
total_symbols_compared = 0
total_bits_compared = 0

# Preview comparison for first 10 outputs
print("\n=== First 10 Inference Results (vs C++ reference cpp_outputs.txt) ===")
print(f"{'#':>5} | {'Pred I':>8} {'Pred Q':>8} | {'Target I':>8} {'Target Q':>8} | {'Dec I':>5} {'Dec Q':>5} | {'Match':>6}")
print("-" * 80)

window = [(0, 0)] * 5  # Initialize window with zeros (matches RTL reset)

# From testbench: every 5th symbol, compare output to target
# Input count goes 1..10000, compare happens when input_count % 5 == 0
# This means compare after symbols 5, 10, 15, ..., 10000
# Total comparisons: 10000 / 5 = 2000

target_idx = 0
output_results = []  # Store all (pred_i_q14, pred_q_q14, tgt_i, tgt_q)

for sym_idx in range(len(input_symbols)):
    re, im = input_symbols[sym_idx]

    # Update sliding window (shift in new symbol)
    window = window[1:] + [(re, im)]

    # Apply input scaler to all 10 values
    scaled = []
    for r, i in window:
        scaled.append(scale_input(r))
        scaled.append(scale_input(i))
    # scaled[0..9] are the 10 layer1 inputs

    # Every 5th symbol, run inference (matches testbench comparison condition)
    if (sym_idx + 1) % 5 == 0:
        # Layer 1: 10 → 32, ReLU
        l1_out = fixed_point_mac(scaled, L1_W, n_in=10, n_out=32,
                                  use_relu=True, biases_q14=L1_b)

        # Layer 2: 32 → 32, ReLU
        l2_out = fixed_point_mac(l1_out, L2_W, n_in=32, n_out=32,
                                  use_relu=True, biases_q14=L2_b)

        # Layer 3: 32 → 2, Linear
        l3_out = fixed_point_mac(l2_out, L3_W, n_in=32, n_out=2,
                                  use_relu=False, biases_q14=L3_b)

        pred_i_q14 = l3_out[0]
        pred_q_q14 = l3_out[1]

        # Decode prediction to voltage
        pred_i_v = decode_q14_to_voltage(pred_i_q14)
        pred_q_v = decode_q14_to_voltage(pred_q_q14)

        # Hard decision: nearest QAM symbol
        dec_i = qam_decision(pred_i_v)
        dec_q = qam_decision(pred_q_v)

        # Get target (true transmitted symbol)
        if target_idx < len(targets):
            tgt_i, tgt_q = targets[target_idx]
        else:
            tgt_i, tgt_q = 0, 0

        output_results.append((pred_i_q14, pred_q_q14, tgt_i, tgt_q, dec_i, dec_q))

        # Compare decision to target
        match_i = (dec_i == tgt_i)
        match_q = (dec_q == tgt_q)
        symbol_correct = match_i and match_q
        total_symbols_compared += 1

        if not symbol_correct:
            error_count += 1

        # BER calculation: each I or Q uses 2 bits for 4-QAM
        # Gray code: -3→00, -1→01, +1→11, +3→10
        GRAY = {-3: 0b00, -1: 0b01, 1: 0b11, 3: 0b10}
        bits_tgt_i = GRAY.get(tgt_i, 0)
        bits_tgt_q = GRAY.get(tgt_q, 0)
        bits_dec_i = GRAY.get(dec_i, 0)
        bits_dec_q = GRAY.get(dec_q, 0)

        def count_bits(a, b, nbits=2):
            xor = a ^ b
            return bin(xor).count('1')

        bit_errors = count_bits(bits_tgt_i, bits_dec_i) + count_bits(bits_tgt_q, bits_dec_q)
        bit_error_count += bit_errors
        total_bits_compared += 4  # 2 bits per (I, Q)

        # Print first 10 results
        if target_idx < 10:
            match_str = "✓" if symbol_correct else "✗"
            print(f"{target_idx+1:>5} | {pred_i_q14:>8} {pred_q_q14:>8} | "
                  f"{tgt_i:>8} {tgt_q:>8} | "
                  f"{dec_i:>5} {dec_q:>5} | {match_str:>6}")

        target_idx += 1

# ─────────────────────────────────────────────────────────────────
# Print Accuracy and BER Results
# ─────────────────────────────────────────────────────────────────

print("\n" + "=" * 60)
print("  NEURAL NETWORK EQUALIZER — FIXED-POINT INFERENCE RESULTS")
print("=" * 60)
print(f"  Total symbols compared:  {total_symbols_compared}")
print(f"  Correct symbols:         {total_symbols_compared - error_count}")
print(f"  Symbol errors:           {error_count}")
print(f"  Symbol Accuracy:         {100.0*(total_symbols_compared-error_count)/total_symbols_compared:.2f}%")
print(f"  Symbol Error Rate (SER): {error_count/total_symbols_compared:.6f}")
print()
print(f"  Total bits compared:     {total_bits_compared}")
print(f"  Bit errors:              {bit_error_count}")
print(f"  Bit Error Rate (BER):    {bit_error_count/total_bits_compared:.6f}")
print("=" * 60)

# ─────────────────────────────────────────────────────────────────
# Also compare against cpp_outputs.txt (golden reference)
# ─────────────────────────────────────────────────────────────────

print("\n=== Comparison to C++ Golden Reference ===")
cpp_results = []
cpp_path = f"{BASE}/data/stimuli/cpp_outputs.txt"
try:
    with open(cpp_path, 'r') as f:
        for line in f:
            parts = line.strip().split()
            if len(parts) >= 2:
                cpp_results.append((int(parts[0]), int(parts[1])))
    
    mismatch_count = 0
    total_cpp = min(len(cpp_results), len(output_results))
    
    print(f"Comparing first {total_cpp} outputs vs C++ golden...")
    for i in range(min(10, total_cpp)):
        py_i, py_q = output_results[i][0], output_results[i][1]
        cpp_i, cpp_q = cpp_results[i]
        match = "✓" if (py_i == cpp_i and py_q == cpp_q) else "✗"
        print(f"  [{i+1:>4}] Python: ({py_i:>8}, {py_q:>8}) | C++: ({cpp_i:>8}, {cpp_q:>8}) {match}")
    
    for i in range(total_cpp):
        py_i, py_q = output_results[i][0], output_results[i][1]
        cpp_i, cpp_q = cpp_results[i]
        if py_i != cpp_i or py_q != cpp_q:
            mismatch_count += 1
    
    print(f"\n  C++ match accuracy: {100.0*(total_cpp-mismatch_count)/total_cpp:.2f}%")
    print(f"  Mismatches vs C++ golden: {mismatch_count}/{total_cpp}")
    
except FileNotFoundError:
    print("  cpp_outputs.txt not found, skipping C++ comparison.")

print("\nDone.")

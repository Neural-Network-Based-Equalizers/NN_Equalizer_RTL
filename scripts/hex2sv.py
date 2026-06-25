#!/usr/bin/env python3
# =============================================================================
# File        : hex2sv.py
# Project     : Neural Network Equalizer — ASIC Synthesized Logic ROM
# Author      : Hazem Yasser Mahmoud Mohamed
# Description : Reads all ROM .hex files from hex_files/ and generates
#               rtl/rom_data_pkg.sv — a SystemVerilog package containing
#               per-neuron packed localparam arrays and flat bias localparams.
#
#               Output package is consumed by all three compute layers to
#               supply ROM_DATA parameters to MINI_W_ROM_4x48, MINI_W_ROM_6x48,
#               and MINI_b_ROM_1x16 instances.
#
# Usage       : python3 scripts/hex2sv.py   (run from project root)
#               Invoked automatically by the Makefile 'genrom' target.
# =============================================================================

import os
import sys

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT_DIR   = os.path.dirname(SCRIPT_DIR)
HEX_DIR    = os.path.join(ROOT_DIR, "hex_files")
OUT_FILE   = os.path.join(ROOT_DIR, "rtl", "rom_data_pkg.sv")

# ---------------------------------------------------------------------------
# ROM inventory
# (key, filename, expected_line_count, data_width_bits, n_neurons, words_per_neuron)
# ---------------------------------------------------------------------------
ROM_SPECS = [
    # Weight ROMs
    ("L1_W",  "L1_W.hex",  128, 48, 32, 4),   # 32 neurons × 4 words × 48-bit
    ("L2A_W", "L2A_W.hex", 192, 48, 32, 6),   # 32 neurons × 6 words × 48-bit
    ("L2B_W", "L2B_W.hex", 192, 48, 32, 6),
    ("L3A_W", "L3A_W.hex",  12, 48,  2, 6),   #  2 neurons × 6 words × 48-bit
    ("L3B_W", "L3B_W.hex",  12, 48,  2, 6),
    # Bias ROMs
    ("L1_b",  "L1_b.hex",   32, 16, 32, 1),   # 32 neurons × 1 word × 16-bit
    ("L2_b",  "L2_b.hex",   32, 16, 32, 1),
    ("L3_b",  "L3_b.hex",    2, 16,  2, 1),   #  2 neurons × 1 word × 16-bit
]

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def read_hex_file(filename, expected_lines):
    """Read a hex file, strip whitespace/comments, validate line count."""
    path = os.path.join(HEX_DIR, filename)
    if not os.path.exists(path):
        print(f"ERROR: {path} not found. Run 'make prep' first.", file=sys.stderr)
        sys.exit(1)
    with open(path) as f:
        lines = [l.strip().upper() for l in f if l.strip() and not l.strip().startswith("//")]
    if len(lines) != expected_lines:
        print(f"ERROR: {filename}: expected {expected_lines} lines, got {len(lines)}",
              file=sys.stderr)
        sys.exit(1)
    return lines


def neuron_flat_sv(name, lines, n_neurons, words_per_neuron, width_bits):
    """
    Emit a FLAT packed localparam vector holding all neurons' weight data.
    Neuron 0 occupies the MSB region; neuron (n_neurons-1) occupies the LSB.

    Total width = n_neurons * words_per_neuron * width_bits bits.

    Access neuron n's MINI_ROM data (words_per_neuron * width_bits wide):
      name_FLAT[ (words_per_neuron*width_bits) * (n_neurons-1-n)
                +: (words_per_neuron*width_bits) ]

    This flat approach is compatible with all iverilog versions.
    """
    elem_bits  = words_per_neuron * width_bits
    total_bits = n_neurons * elem_bits
    elem_digits = elem_bits // 4

    # Build one big hex string: neuron 0 first (MSB), neuron N-1 last (LSB)
    all_hex = ""
    for n in range(n_neurons):
        word_strs = lines[n * words_per_neuron : (n + 1) * words_per_neuron]
        hex_val   = ''.join(word_strs)
        assert len(hex_val) == elem_digits, \
            f"{name} neuron {n} hex length mismatch: {len(hex_val)} vs {elem_digits}"
        all_hex += hex_val

    out = []
    out.append(f"    // {name}: {n_neurons} neurons × {words_per_neuron} words × {width_bits}-bit  (FLAT vector)")
    out.append(f"    //   Neuron n data: {name}_FLAT[{elem_bits}*({n_neurons}-1-n) +: {elem_bits}]")
    out.append(f"    //   Within each neuron slice: word 0 at MSB, word {words_per_neuron-1} at LSB")
    out.append(f"    localparam logic [{total_bits-1}:0] {name}_FLAT =")
    out.append(f"        {total_bits}'h{all_hex};")
    return '\n'.join(out)


def bias_flat_sv(name, lines, n_neurons, width_bits):
    """
    Emit a flat packed localparam for bias data.
    Neuron 0 occupies the MSB slice: [total-1 : total-width_bits].
    Access neuron i: name_DATA[width_bits*(n_neurons-1-i) +: width_bits]
    """
    total_bits = n_neurons * width_bits
    hex_val    = ''.join(lines)
    out = []
    out.append(f"    // {name}: {n_neurons} entries × {width_bits}-bit  (neuron 0 at MSB)")
    out.append(f"    //   Access neuron i: {name}_DATA[{width_bits}*(({n_neurons}-1)-i) +: {width_bits}]")
    out.append(f"    localparam logic [{total_bits-1}:0] {name}_DATA = {total_bits}'h{hex_val};")
    return '\n'.join(out)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    print("=== hex2sv.py : Generating rtl/rom_data_pkg.sv ===")

    # Load all hex files
    raw = {}
    for name, fname, n_lines, width, n_neurons, words in ROM_SPECS:
        raw[name] = read_hex_file(fname, n_lines)
        print(f"  Loaded {fname:20s}  ({n_lines} lines)")

    # Emit package
    with open(OUT_FILE, 'w') as f:
        f.write("// =========================================================================\n")
        f.write("// File        : rom_data_pkg.sv\n")
        f.write("// Project     : Neural Network Equalizer — ASIC Synthesized Logic ROM\n")
        f.write("// AUTO-GENERATED by scripts/hex2sv.py — DO NOT EDIT MANUALLY\n")
        f.write("// Re-generate with: python3 scripts/hex2sv.py\n")
        f.write("// =========================================================================\n")
        f.write("`timescale 1ns / 1ps\n\n")
        f.write("package rom_data_pkg;\n\n")

        # ---- Per-neuron weight flat vectors ----
        for name, fname, n_lines, width, n_neurons, words in ROM_SPECS:
            if width == 48:   # weight ROM
                f.write(neuron_flat_sv(name, raw[name], n_neurons, words, width))
                f.write("\n\n")

        # ---- Flat bias arrays ----
        for name, fname, n_lines, width, n_neurons, words in ROM_SPECS:
            if width == 16:   # bias ROM
                f.write(bias_flat_sv(name, raw[name], n_neurons, width))
                f.write("\n\n")

        f.write("endpackage : rom_data_pkg\n")

    print(f"  => Written: {OUT_FILE}")
    print("=== Done ===")


if __name__ == "__main__":
    main()

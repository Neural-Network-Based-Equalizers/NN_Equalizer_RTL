"""
compare_outputs.py
==================
Reads RTL simulation output from a simulation log file, decodes the
Q1.14 fixed-point outputs to voltage using the nearest-QAM decision rule,
then compares to the ground-truth target_voltages_hex.txt to compute
Symbol Accuracy and Bit Error Rate (BER).

Usage:
    python compare_outputs.py [sim_log_path]

    sim_log_path : path to the simulation log (default: build/sim_out_19.txt)
                   The log must contain lines like:
                       RTL_OUT: I=xxxx Q=xxxx

The target_voltages_hex.txt contains true transmitted QAM symbols:
    FFFD = -3 (two's complement 16-bit)
    FFFF = -1
    0001 = +1
    0003 = +3

The RTL output is in Q1.14 format. Decode to voltage: value * 5 / 16384
Then apply hard decision: nearest symbol in {-3, -1, +1, +3}
"""

import sys
import os
import re
import matplotlib
matplotlib.use('Agg')          # headless backend — no GUI window needed
import matplotlib.pyplot as plt
import numpy as np

# ─── Paths ────────────────────────────────────────────────────────────────────
BASE = "d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL"
TARGET_FILE = f"{BASE}/data/stimuli/target_voltages_hex.txt"
DEFAULT_SIM_LOG = f"{BASE}/build/sim_out_19.txt"
OUT_IMAGE = f"{BASE}/build/accuracy_constellation.png"
OUT_REPORT = f"{BASE}/build/accuracy_report.txt"

# QAM constellation: {-3, -1, +1, +3}
CONSTELLATION = (-3.0, -1.0, 1.0, 3.0)

# Gray code mapping for BER (2 bits per dimension)
GRAY = {-3: 0b00, -1: 0b01, 1: 0b11, 3: 0b10}

# ─── Helpers ──────────────────────────────────────────────────────────────────

def hex_to_signed16(h):
    """4-digit hex string → signed 16-bit integer."""
    v = int(h, 16)
    if v >= 0x8000:
        v -= 0x10000
    return v

def q14_to_voltage(q14):
    """Convert Q1.14 integer to estimated voltage (* 5 / 16384)."""
    return q14 * 5.0 / 16384.0

def qam_decision(v):
    """Hard decision: find nearest symbol in {-3, -1, +1, +3}."""
    return min(CONSTELLATION, key=lambda c: abs(v - c))

def gray_bits(sym):
    """Return 2-bit Gray code for a QAM symbol."""
    return GRAY.get(int(round(sym)), 0)

def count_bit_errors(a, b, nbits=2):
    """Count differing bits between Gray codes of two symbols."""
    return bin(gray_bits(a) ^ gray_bits(b)).count('1')

# ─── Load targets ─────────────────────────────────────────────────────────────

def load_targets(path):
    targets = []
    with open(path, 'r') as f:
        for line in f:
            parts = line.strip().split()
            if len(parts) >= 2:
                i_t = hex_to_signed16(parts[0])
                q_t = hex_to_signed16(parts[1])
                targets.append((i_t, q_t))
    return targets

# ─── Load RTL outputs from simulation log ─────────────────────────────────────

def load_rtl_outputs(sim_log_path, encoding='utf-16-le'):
    """Parse 'RTL_OUT: I=xxxx Q=xxxx' lines from simulation log."""
    rtl = []
    pattern = re.compile(r'RTL_OUT:\s*I=([0-9a-fA-F]+)\s*Q=([0-9a-fA-F]+)', re.IGNORECASE)
    
    for enc in [encoding, 'utf-8', 'latin-1']:
        try:
            with open(sim_log_path, 'r', encoding=enc, errors='ignore') as f:
                for line in f:
                    m = pattern.search(line)
                    if m:
                        i_val = hex_to_signed16(m.group(1).zfill(4))
                        q_val = hex_to_signed16(m.group(2).zfill(4))
                        rtl.append((i_val, q_val))
            if rtl:
                print(f"  Loaded {len(rtl)} RTL outputs from '{sim_log_path}' (encoding: {enc})")
                return rtl
        except (UnicodeDecodeError, FileNotFoundError):
            continue

    print(f"  ERROR: Could not read '{sim_log_path}'")
    return []

# ─── Main comparison ──────────────────────────────────────────────────────────

def compare(sim_log_path, targets):
    rtl_outputs = load_rtl_outputs(sim_log_path)
    if not rtl_outputs:
        return None

    n = min(len(rtl_outputs), len(targets))
    print(f"  Comparing {n} samples (RTL={len(rtl_outputs)}, targets={len(targets)})")

    sym_correct = 0
    sym_errors = 0
    bit_errors = 0
    total_bits = 0

    rtl_i_v = []
    rtl_q_v = []
    tgt_i_v = []
    tgt_q_v = []
    dec_i_v = []
    dec_q_v = []

    for k in range(n):
        rtl_i, rtl_q = rtl_outputs[k]
        tgt_i, tgt_q = targets[k]

        # Decode RTL Q1.14 → voltage
        pred_i_v = q14_to_voltage(rtl_i)
        pred_q_v = q14_to_voltage(rtl_q)

        # Nearest-QAM decision
        dec_i = qam_decision(pred_i_v)
        dec_q = qam_decision(pred_q_v)

        # Compare to target (already in raw {-3,-1,+1,+3})
        correct = (dec_i == tgt_i) and (dec_q == tgt_q)
        if correct:
            sym_correct += 1
        else:
            sym_errors += 1

        # BER
        bit_errors += count_bit_errors(dec_i, tgt_i) + count_bit_errors(dec_q, tgt_q)
        total_bits += 4   # 2 bits per I, 2 bits per Q

        rtl_i_v.append(pred_i_v)
        rtl_q_v.append(pred_q_v)
        tgt_i_v.append(float(tgt_i))
        tgt_q_v.append(float(tgt_q))
        dec_i_v.append(dec_i)
        dec_q_v.append(dec_q)

    sym_accuracy = 100.0 * sym_correct / n
    ser = sym_errors / n
    ber = bit_errors / total_bits
    
    return {
        'n': n,
        'sym_correct': sym_correct,
        'sym_errors': sym_errors,
        'sym_accuracy': sym_accuracy,
        'ser': ser,
        'bit_errors': bit_errors,
        'total_bits': total_bits,
        'ber': ber,
        'rtl_i_v': rtl_i_v,
        'rtl_q_v': rtl_q_v,
        'tgt_i_v': tgt_i_v,
        'tgt_q_v': tgt_q_v,
        'dec_i_v': dec_i_v,
        'dec_q_v': dec_q_v,
    }

# ─── Print report ─────────────────────────────────────────────────────────────

def print_report(r, sim_log_path, out_path=None):
    lines = [
        "=" * 62,
        "  NN EQUALIZER RTL — ACCURACY & BER REPORT",
        "=" * 62,
        f"  Simulation log  : {sim_log_path}",
        f"  Target file     : {TARGET_FILE}",
        f"  Samples compared: {r['n']}",
        "",
        f"  Correct symbols : {r['sym_correct']} / {r['n']}",
        f"  Symbol Accuracy : {r['sym_accuracy']:.2f}%",
        f"  Symbol Error Rate (SER) : {r['ser']:.6f}",
        "",
        f"  Bit errors      : {r['bit_errors']} / {r['total_bits']}",
        f"  Bit Error Rate (BER)    : {r['ber']:.6f}",
        "=" * 62,
        "",
        "  Per-symbol breakdown (first 20):",
        f"  {'#':>4} | {'RTL I':>6} {'RTL Q':>6} | {'TGT I':>5} {'TGT Q':>5} | {'DEC I':>5} {'DEC Q':>5} | OK?",
        "  " + "-" * 58,
    ]

    for k in range(min(20, r['n'])):
        iraw = r['rtl_i_v'][k] / 5.0 * 16384
        qraw = r['rtl_q_v'][k] / 5.0 * 16384
        ok   = "✓" if (r['dec_i_v'][k] == r['tgt_i_v'][k] and 
                        r['dec_q_v'][k] == r['tgt_q_v'][k]) else "✗"
        lines.append(
            f"  {k+1:>4} | {int(iraw):>6} {int(qraw):>6} | "
            f"{int(r['tgt_i_v'][k]):>5} {int(r['tgt_q_v'][k]):>5} | "
            f"{int(r['dec_i_v'][k]):>5} {int(r['dec_q_v'][k]):>5} | {ok}"
        )

    report = "\n".join(lines)
    print(report)

    if out_path:
        with open(out_path, 'w', encoding='utf-8') as f:
            f.write(report + "\n")
        print(f"\n  Report saved to: {out_path}")

# ─── Plot constellation ───────────────────────────────────────────────────────

def plot_constellation(r, out_path):
    fig, axes = plt.subplots(1, 3, figsize=(18, 6))
    fig.suptitle(f'NN Equalizer RTL — Accuracy: {r["sym_accuracy"]:.2f}%  |  BER: {r["ber"]:.4f}',
                 fontsize=14, fontweight='bold')

    # ── 1. Constellation ──────────────────────────────────────────────────────
    ax = axes[0]
    ax.scatter(r['tgt_i_v'], r['tgt_q_v'],
               c='steelblue', alpha=0.15, s=100, label='Target', marker='o')
    ax.scatter(r['rtl_i_v'], r['rtl_q_v'],
               c='#00CC44', alpha=0.6, s=6, label='RTL Output (decoded)')
    ax.set_title(f'Constellation Diagram\n({r["n"]} samples)')
    ax.set_xlabel('I (voltage)')
    ax.set_ylabel('Q (voltage)')
    ax.set_xlim(-5, 5)
    ax.set_ylim(-5, 5)
    ax.axhline(0, color='gray', linewidth=0.5)
    ax.axvline(0, color='gray', linewidth=0.5)
    for c in CONSTELLATION:
        ax.axhline(c, color='lightgray', linewidth=0.3, linestyle='--')
        ax.axvline(c, color='lightgray', linewidth=0.3, linestyle='--')
    ax.grid(True, alpha=0.3)
    ax.legend(fontsize=9)

    # ── 2. Error locations ────────────────────────────────────────────────────
    ax = axes[1]
    err_i = [r['rtl_i_v'][k] for k in range(r['n'])
             if r['dec_i_v'][k] != r['tgt_i_v'][k] or r['dec_q_v'][k] != r['tgt_q_v'][k]]
    err_q = [r['rtl_q_v'][k] for k in range(r['n'])
             if r['dec_i_v'][k] != r['tgt_i_v'][k] or r['dec_q_v'][k] != r['tgt_q_v'][k]]
    ok_i  = [r['rtl_i_v'][k] for k in range(r['n'])
             if r['dec_i_v'][k] == r['tgt_i_v'][k] and r['dec_q_v'][k] == r['tgt_q_v'][k]]
    ok_q  = [r['rtl_q_v'][k] for k in range(r['n'])
             if r['dec_i_v'][k] == r['tgt_i_v'][k] and r['dec_q_v'][k] == r['tgt_q_v'][k]]

    if ok_i:
        ax.scatter(ok_i, ok_q, c='#00AA44', s=5, alpha=0.5, label=f'Correct ({len(ok_i)})')
    if err_i:
        ax.scatter(err_i, err_q, c='red', s=12, alpha=0.8, marker='x',
                   label=f'Error ({len(err_i)})', zorder=5)
    ax.set_title(f'Error Map\n(Red = Decision Errors, Total={r["sym_errors"]})')
    ax.set_xlabel('I (voltage)')
    ax.set_ylabel('Q (voltage)')
    ax.set_xlim(-5, 5)
    ax.set_ylim(-5, 5)
    ax.axhline(0, color='gray', linewidth=0.5)
    ax.axvline(0, color='gray', linewidth=0.5)
    ax.axhline(0, color='black', linewidth=1)  # decision boundary
    ax.axvline(0, color='black', linewidth=1)
    ax.axhline(-2, color='black', linewidth=1)
    ax.axhline(2, color='black', linewidth=1)
    ax.axvline(-2, color='black', linewidth=1)
    ax.axvline(2, color='black', linewidth=1)
    ax.grid(True, alpha=0.3)
    ax.legend(fontsize=9)

    # ── 3. BER per Symbol Position ────────────────────────────────────────────
    ax = axes[2]
    labels = ['-3', '-1', '+1', '+3']
    sym_vals = [-3, -1, 1, 3]
    i_errs = [sum(1 for k in range(r['n']) 
                  if int(r['tgt_i_v'][k]) == sym and r['dec_i_v'][k] != sym) 
              for sym in sym_vals]
    i_tots = [sum(1 for k in range(r['n']) if int(r['tgt_i_v'][k]) == sym) for sym in sym_vals]
    i_rates = [e/t if t > 0 else 0 for e, t in zip(i_errs, i_tots)]

    q_errs = [sum(1 for k in range(r['n']) 
                  if int(r['tgt_q_v'][k]) == sym and r['dec_q_v'][k] != sym) 
              for sym in sym_vals]
    q_tots = [sum(1 for k in range(r['n']) if int(r['tgt_q_v'][k]) == sym) for sym in sym_vals]
    q_rates = [e/t if t > 0 else 0 for e, t in zip(q_errs, q_tots)]

    x = np.arange(len(labels))
    w = 0.35
    bars_i = ax.bar(x - w/2, i_rates, w, label='I channel', color='steelblue', alpha=0.8)
    bars_q = ax.bar(x + w/2, q_rates, w, label='Q channel', color='coral', alpha=0.8)
    ax.set_xticks(x)
    ax.set_xticklabels(labels)
    ax.set_ylabel('Error Rate')
    ax.set_xlabel('Target Symbol')
    ax.set_title('Per-Symbol Error Rate\n(I and Q channels)')
    ax.legend(fontsize=9)
    ax.grid(True, axis='y', alpha=0.3)
    ax.set_ylim(0, max(max(i_rates + q_rates, default=0) * 1.2, 0.1))

    plt.tight_layout()
    plt.savefig(out_path, dpi=150, bbox_inches='tight')
    print(f"\n  Constellation plot saved to: {out_path}")

# ─── Entry point ──────────────────────────────────────────────────────────────

if __name__ == '__main__':
    sim_log = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_SIM_LOG

    print(f"\nNN Equalizer RTL — Accuracy & BER Analysis")
    print(f"{'─'*50}")
    
    if not os.path.isfile(sim_log):
        # Try to find the latest sim_out file
        build_dir = f"{BASE}/build"
        candidates = sorted([
            f for f in os.listdir(build_dir)
            if f.startswith('sim_out') and f.endswith('.txt') and 'utf8' not in f
        ])
        if candidates:
            sim_log = os.path.join(build_dir, candidates[-1])
            print(f"  Auto-selected latest sim log: {sim_log}")
        else:
            print(f"  ERROR: No simulation log found. Run your RTL simulation first.")
            sys.exit(1)

    print(f"  Loading targets...")
    targets = load_targets(TARGET_FILE)
    print(f"  Loaded {len(targets)} target QAM symbols")

    print(f"  Loading RTL simulation output from: {sim_log}")
    results = compare(sim_log, targets)

    if results is None:
        print("  ERROR: No RTL_OUT lines found in simulation log.")
        print("  Make sure your testbench has: $display(\"RTL_OUT: I=%0h Q=%0h\", i_out, q_out);")
        sys.exit(1)

    print_report(results, sim_log, OUT_REPORT)

    try:
        plot_constellation(results, OUT_IMAGE)
    except Exception as e:
        print(f"  (Plot skipped: {e})")

    print("\nDone.")

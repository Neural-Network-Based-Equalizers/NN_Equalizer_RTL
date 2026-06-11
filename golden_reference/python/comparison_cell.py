# =============================================================================
#   Section 12 -- Python vs C++ vs RTL vs Target  .  Full Comparison
#
#   All four sources are loaded from the sim_data files so that every
#   comparison uses the same sample ordering (stimuli order = target_voltages.txt).
#
#   Files used:
#     target_voltages.txt   -- ground-truth constellation points  (Q1.14)
#     expected_outputs.txt  -- Python model output                (Q1.14)
#     output_integers.txt   -- C++ fixed-point simulator output   (Q1.14)
#     rtl_bilstm_output.txt -- RTL simulator output               (Q1.14)
#
#   Prerequisites already in the notebook session:
#     X_test, INPUT_LEN, MAX_VAL, OUTPUT_LEN
#   (model / y_test are NOT needed -- Python output comes from file)
# =============================================================================
import os
import numpy as np
import matplotlib.pyplot as plt

# ── Configuration ─────────────────────────────────────────────────────────────
FRAC_BITS       = 14
SCALE_Q         = 1 << FRAC_BITS          # 16384  -- Q1.14 scale
MAX_VAL         = 5.0
OUTPUT_LEN      = 61
INPUT_LEN       = 81
BITS_PER_SYMBOL = 4                        # 16-QAM

# ── Resolve project root (same strategy as compare_all_outputs.py) ─────────────
# Walk upward from CWD until we find the folder that contains sim_data/.
# This works regardless of where Jupyter was launched from.
_search = os.path.abspath(os.getcwd())
while True:
    if os.path.isdir(os.path.join(_search, 'sim_data')):
        PROJECT_ROOT = _search
        break
    _parent = os.path.dirname(_search)
    if _parent == _search:          # reached filesystem root without finding sim_data
        raise RuntimeError("Cannot locate project root (no sim_data/ folder found). "
                           "Make sure you launched Jupyter from inside the project.")
    _search = _parent

SIM_DIR = os.path.join(PROJECT_ROOT, 'sim_data', 'weights_bilstm')
print(f"Project root : {PROJECT_ROOT}")
print(f"sim_data dir : {SIM_DIR}")

TARGET_FILE      = os.path.join(SIM_DIR, 'target_voltages.txt')
PY_EXPECTED_FILE = os.path.join(SIM_DIR, 'expected_outputs.txt')
CPP_OUT_FILE     = os.path.join(SIM_DIR, 'output_integers.txt')
RTL_OUT_FILE     = os.path.join(SIM_DIR, 'rtl_bilstm_output.txt')

COL = {
    'cpp':    '#e07b39',
    'py':     '#3a86ff',
    'target': '#2ec4b6',
    'rx':     '#e63946',
    'rtl':    '#8b5cf6',
}

# ── load_iq_flat: same loader used by compare_all_outputs.py ──────────────────
def load_iq_flat(file_path, scale=True):
    """
    Reads a text file of "I Q" integer pairs (Q1.14).
    Returns float32 array [N, 2].
    If scale=True  ->  value / SCALE_Q * MAX_VAL  (physical units).
    Returns None if file is missing or empty.
    """
    if not os.path.isfile(file_path):
        return None
    with open(file_path, 'rb') as fh:
        content = fh.read().replace(b'\x00', b'').decode('utf-8', errors='ignore')
    rows = []
    for line in content.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            try:
                rows.append([float(parts[0]), float(parts[1])])
            except ValueError:
                continue
    if not rows:
        return None
    data = np.array(rows, dtype=np.float32)
    if scale:
        data = data / SCALE_Q * MAX_VAL
    return data

# ── Metric helpers ─────────────────────────────────────────────────────────────
QAM16_LEVELS = np.array([-3, -1, 1, 3], dtype=np.float32)

def nearest_qam16_idx(v):
    return np.argmin(np.abs(v[:, None] - QAM16_LEVELS[None, :]), axis=1)

def compute_ser(pred_I, pred_Q, true_I, true_Q):
    err = (nearest_qam16_idx(pred_I) != nearest_qam16_idx(true_I)) | \
          (nearest_qam16_idx(pred_Q) != nearest_qam16_idx(true_Q))
    return float(err.mean()), int(err.sum())

def compute_ber(pred_I, pred_Q, true_I, true_Q):
    """Vectorised Gray-coded BER for 16-QAM."""
    GRAY = np.array([0b00, 0b01, 0b11, 0b10], dtype=np.uint8)  # index -> gray code
    p_idx_I = nearest_qam16_idx(pred_I);  p_idx_Q = nearest_qam16_idx(pred_Q)
    t_idx_I = nearest_qam16_idx(true_I);  t_idx_Q = nearest_qam16_idx(true_Q)
    p_gray_I = GRAY[p_idx_I];  p_gray_Q = GRAY[p_idx_Q]
    t_gray_I = GRAY[t_idx_I];  t_gray_Q = GRAY[t_idx_Q]
    bit_errors = 0
    for b in range(2):
        bit_errors += int(np.sum(((p_gray_I >> b) & 1) != ((t_gray_I >> b) & 1)))
        bit_errors += int(np.sum(((p_gray_Q >> b) & 1) != ((t_gray_Q >> b) & 1)))
    total_bits = len(pred_I) * BITS_PER_SYMBOL
    return bit_errors / total_bits, bit_errors

def compute_mse(pred_I, pred_Q, true_I, true_Q):
    return float(np.mean((pred_I - true_I)**2 + (pred_Q - true_Q)**2))

def evm_percent(pred_I, pred_Q, true_I, true_Q):
    err_pwr = np.mean((pred_I - true_I)**2 + (pred_Q - true_Q)**2)
    ref_pwr = np.mean(true_I**2 + true_Q**2)
    return 100.0 * np.sqrt(err_pwr / ref_pwr)

def metric_row(label, pred_I, pred_Q, ref_I, ref_Q, colour=None):
    ser_v, ser_n = compute_ser(pred_I, pred_Q, ref_I, ref_Q)
    ber_v, ber_n = compute_ber(pred_I, pred_Q, ref_I, ref_Q)
    acc_v        = 1.0 - ser_v
    mse_v        = compute_mse(pred_I, pred_Q, ref_I, ref_Q)
    evm_v        = evm_percent(pred_I, pred_Q, ref_I, ref_Q)
    return dict(label=label, SER=ser_v, SER_n=int(ser_n),
                BER=ber_v, BER_n=int(ber_n),
                Accuracy=acc_v, MSE=mse_v, EVM=evm_v,
                n_sym=len(pred_I), colour=colour)

# =============================================================================
print("=" * 70)
print("  BiLSTM+CNN -- Python vs C++ vs RTL vs Target -- Full Comparison")
print("=" * 70)

# ── 1. LOAD GROUND-TRUTH TARGET (target_voltages.txt) ─────────────────────────
print("\n[1/6]  Loading ground-truth target ...")
tgt_data = load_iq_flat(TARGET_FILE, scale=True)
if tgt_data is None:
    raise FileNotFoundError(f"Target file not found: {TARGET_FILE}")
print(f"       {tgt_data.shape[0]} symbol rows loaded from target_voltages.txt")

# ── 2. LOAD PYTHON MODEL OUTPUT (expected_outputs.txt) ────────────────────────
print(f"\n[2/5]  Loading Python output from '{PY_EXPECTED_FILE}' ...")
py_data = load_iq_flat(PY_EXPECTED_FILE, scale=True)
if py_data is None:
    raise FileNotFoundError(f"Python expected output file not found: {PY_EXPECTED_FILE}")
print(f"       {py_data.shape[0]} rows loaded from expected_outputs.txt")

# Validate: expected_outputs.txt must have same row count as target_voltages.txt
if py_data.shape[0] != tgt_data.shape[0]:
    raise ValueError(
        f"expected_outputs.txt has {py_data.shape[0]} rows but "
        f"target_voltages.txt has {tgt_data.shape[0]} rows.\n"
        f"They do not match -- expected_outputs.txt was generated from a "
        f"different dataset.\n"
        f"Fix: run the 'setup_expected_outputs.py' cell once to regenerate it.")

# ── 3. LOAD C++ SIMULATOR OUTPUT ──────────────────────────────────────────────
print(f"\n[3/5]  Loading C++ output from '{CPP_OUT_FILE}' ...")
CPP_AVAILABLE = os.path.isfile(CPP_OUT_FILE)
cpp_data = load_iq_flat(CPP_OUT_FILE, scale=True) if CPP_AVAILABLE else None
if cpp_data is None:
    print("       [WARNING] File not found -- C++ columns will show N/A.")
else:
    print(f"       {cpp_data.shape[0]} rows loaded.")

# ── 4. LOAD RTL SIMULATOR OUTPUT ──────────────────────────────────────────────
print(f"\n[4/5]  Loading RTL output from '{RTL_OUT_FILE}' ...")
RTL_AVAILABLE = os.path.isfile(RTL_OUT_FILE)
rtl_data = load_iq_flat(RTL_OUT_FILE, scale=True) if RTL_AVAILABLE else None
if rtl_data is None:
    print("       [WARNING] File not found -- RTL columns will show N/A.")
else:
    print(f"       {rtl_data.shape[0]} rows loaded.")

# ── 5. ALIGN ALL ARRAYS TO COMMON LENGTH ──────────────────────────────────────
#   All files share the same ordering (stimuli -> target_voltages.txt).
#   Truncate to the shortest available source.
print("\n[5/5]  Aligning to common length ...")
all_lengths = [tgt_data.shape[0], py_data.shape[0]]
if cpp_data is not None: all_lengths.append(cpp_data.shape[0])
if rtl_data is not None: all_lengths.append(rtl_data.shape[0])
N_common = min(all_lengths)
N_wins   = N_common // OUTPUT_LEN
print(f"       Common: {N_common} symbol rows  ({N_wins} inference windows)")

tgt_IQ = tgt_data[:N_common]
py_IQ  = py_data[:N_common]
cpp_IQ = cpp_data[:N_common] if CPP_AVAILABLE else None
rtl_IQ = rtl_data[:N_common] if RTL_AVAILABLE else None

tgt_I, tgt_Q = tgt_IQ[:, 0], tgt_IQ[:, 1]
py_I,  py_Q  = py_IQ[:,  0], py_IQ[:,  1]
if CPP_AVAILABLE:
    cpp_I, cpp_Q = cpp_IQ[:, 0], cpp_IQ[:, 1]
if RTL_AVAILABLE:
    rtl_I, rtl_Q = rtl_IQ[:, 0], rtl_IQ[:, 1]

# RX baseline (no equaliser) -- centre tap of each input window
N_cmp    = N_wins
rx_I_raw = X_test[:N_cmp, INPUT_LEN // 2, 0] * MAX_VAL
rx_Q_raw = X_test[:N_cmp, INPUT_LEN // 2, 1] * MAX_VAL

# ── 6. METRICS ────────────────────────────────────────────────────────────────
print("\nComputing metrics ...")
rows = []
rows.append(metric_row("RX (no EQ)",
                        rx_I_raw, rx_Q_raw,
                        tgt_I[:len(rx_I_raw)], tgt_Q[:len(rx_Q_raw)],
                        COL['rx']))
rows.append(metric_row("Python Model",      py_I,  py_Q,  tgt_I, tgt_Q, COL['py']))
if CPP_AVAILABLE:
    rows.append(metric_row("C++ Fixed-Point",  cpp_I, cpp_Q, tgt_I, tgt_Q, COL['cpp']))
if RTL_AVAILABLE:
    rows.append(metric_row("RTL",              rtl_I, rtl_Q, tgt_I, tgt_Q, COL['rtl']))

# Delta rows  (implementation vs Python floating-point reference)
if CPP_AVAILABLE:
    rows.append(metric_row("C++ vs Python dQ",  cpp_I, cpp_Q, py_I, py_Q, '#888888'))
if RTL_AVAILABLE:
    rows.append(metric_row("RTL vs Python dQ",  rtl_I, rtl_Q, py_I, py_Q, '#aaaaaa'))
if CPP_AVAILABLE and RTL_AVAILABLE:
    rows.append(metric_row("RTL vs C++ dQ",     rtl_I, rtl_Q, cpp_I, cpp_Q, '#bbbbbb'))

# ── PRINT TABLE ───────────────────────────────────────────────────────────────
HDR = (f"{'Source':<24} {'Symbols':>9} {'SER':>10} {'BER':>10} "
       f"{'Accuracy':>10} {'MSE':>10} {'EVM%':>8}")
SEP = "-" * len(HDR)
print(f"\n{SEP}")
print(HDR)
print(SEP)
for r in rows:
    print(f"  {r['label']:<22} {r['n_sym']:>9,d} "
          f"{r['SER']:>10.5f} {r['BER']:>10.6f} "
          f"{r['Accuracy']:>10.4%} {r['MSE']:>10.5f} {r['EVM']:>8.2f}%")
print(SEP)

# ── DEGRADATION SUMMARY ───────────────────────────────────────────────────────
rx_row = next(r for r in rows if 'no EQ'   in r['label'])
py_row = next(r for r in rows if 'Python'  in r['label'])

if CPP_AVAILABLE:
    cpp_row = next(r for r in rows if r['label'] == 'C++ Fixed-Point')
    dq_cpp  = next(r for r in rows if r['label'] == 'C++ vs Python dQ')
    print(f"\n  Quantisation penalty (C++ - Python):")
    print(f"    dSER = {(cpp_row['SER'] - py_row['SER'])*1e4:+.3f} x 10^-4   "
          f"|   dBER = {(cpp_row['BER'] - py_row['BER'])*1e4:+.3f} x 10^-4")
    print(f"    C++ <-> Python agreement accuracy : {dq_cpp['Accuracy']:.4%}")
    print(f"    C++ <-> Python EVM                : {dq_cpp['EVM']:.3f}%")

if RTL_AVAILABLE:
    rtl_row = next(r for r in rows if r['label'] == 'RTL')
    dq_rtl  = next(r for r in rows if r['label'] == 'RTL vs Python dQ')
    print(f"\n  RTL penalty (RTL - Python):")
    print(f"    dSER = {(rtl_row['SER'] - py_row['SER'])*1e4:+.3f} x 10^-4   "
          f"|   dBER = {(rtl_row['BER'] - py_row['BER'])*1e4:+.3f} x 10^-4")
    print(f"    RTL <-> Python agreement accuracy : {dq_rtl['Accuracy']:.4%}")
    print(f"    RTL <-> Python EVM                : {dq_rtl['EVM']:.3f}%")

if CPP_AVAILABLE and RTL_AVAILABLE:
    dq_rtl_cpp = next(r for r in rows if r['label'] == 'RTL vs C++ dQ')
    print(f"\n  RTL vs C++ Fixed-Point agreement:")
    print(f"    Agreement accuracy : {dq_rtl_cpp['Accuracy']:.4%}")
    print(f"    EVM                : {dq_rtl_cpp['EVM']:.3f}%")

# ── FIGURES ───────────────────────────────────────────────────────────────────
N_PLOT  = min(3000, len(tgt_I))
N_TRACE = min(200,  len(tgt_I))

# Figure 1 -- Constellation diagrams
panels = [("RX Input\n(Distorted)",        rx_I_raw, rx_Q_raw, COL['rx']),
          ("Python Model\n(Equalized)",    py_I,     py_Q,     COL['py'])]
if CPP_AVAILABLE:
    panels.append(("C++ Fixed-Point\n(Equalized)", cpp_I, cpp_Q, COL['cpp']))
if RTL_AVAILABLE:
    panels.append(("RTL\n(Equalized)", rtl_I, rtl_Q, COL['rtl']))
panels.append(("Target\n(Clean TX)", tgt_I, tgt_Q, COL['target']))

fig1, axes = plt.subplots(1, len(panels), figsize=(5 * len(panels), 5))
fig1.suptitle('BiLSTM+CNN Equaliser -- Constellation Comparison',
              fontsize=13, fontweight='bold')

def scatter_panel(ax, I, Q, title, colour, n=N_PLOT):
    ax.scatter(I[:n], Q[:n], s=2, alpha=0.35, c=colour, rasterized=True)
    ax.set_title(title, fontsize=11)
    ax.set_xlim(-5.5, 5.5); ax.set_ylim(-5.5, 5.5)
    ax.set_xlabel('I'); ax.set_ylabel('Q')
    ax.set_aspect('equal'); ax.grid(True, lw=0.4, alpha=0.5)
    for lvl in [-2, 0, 2]:
        ax.axvline(lvl, color='k', lw=0.6, ls='--', alpha=0.4)
        ax.axhline(lvl, color='k', lw=0.6, ls='--', alpha=0.4)

for ax, (title, I, Q, col) in zip(axes, panels):
    scatter_panel(ax, I, Q, title, col)
plt.tight_layout()
plt.savefig('rtl_comparison_constellation.png', dpi=120, bbox_inches='tight')
plt.show()
print("  Saved: rtl_comparison_constellation.png")

# Figure 2 -- Metric bar charts
plot_rows = [r for r in rows if 'dQ' not in r['label']]
labels   = [r['label']    for r in plot_rows]
colours  = [r['colour']   for r in plot_rows]
ser_vals = [r['SER']      for r in plot_rows]
ber_vals = [r['BER']      for r in plot_rows]
acc_vals = [r['Accuracy'] for r in plot_rows]
mse_vals = [r['MSE']      for r in plot_rows]
evm_vals = [r['EVM']      for r in plot_rows]

fig2, axs = plt.subplots(1, 5, figsize=(20, 5))
fig2.suptitle('BiLSTM+CNN -- Performance Metrics (Python vs C++ vs RTL)',
              fontsize=13, fontweight='bold')

def bar_chart(ax, vals, title, ylabel, fmt='.5f', log_scale=False):
    bars = ax.bar(labels, vals, color=colours, edgecolor='white', linewidth=0.8, width=0.5)
    for bar, v in zip(bars, vals):
        ax.text(bar.get_x() + bar.get_width()/2, bar.get_height() * 1.02,
                f'{v:{fmt}}', ha='center', va='bottom', fontsize=7.5)
    ax.set_title(title, fontsize=10)
    ax.set_ylabel(ylabel, fontsize=9)
    ax.tick_params(axis='x', rotation=25, labelsize=8)
    ax.grid(axis='y', alpha=0.4, lw=0.6)
    if log_scale and min(vals) > 0:
        ax.set_yscale('log')
    ax.spines[['top', 'right']].set_visible(False)

bar_chart(axs[0], ser_vals, 'Symbol Error Rate', 'SER',      fmt='.5f', log_scale=True)
bar_chart(axs[1], ber_vals, 'Bit Error Rate',    'BER',      fmt='.6f', log_scale=True)
bar_chart(axs[2], acc_vals, 'Accuracy',          'Accuracy', fmt='.4%')
bar_chart(axs[3], mse_vals, 'MSE',               'MSE',      fmt='.5f', log_scale=True)
bar_chart(axs[4], evm_vals, 'EVM',               'EVM (%)',  fmt='.2f')
plt.tight_layout()
plt.savefig('rtl_comparison_metrics.png', dpi=120, bbox_inches='tight')
plt.show()
print("  Saved: rtl_comparison_metrics.png")

# Figure 3 -- Error vector scatter
ev_panels = [("Python Model",   py_I, py_Q, COL['py'])]
if CPP_AVAILABLE:
    ev_panels.append(("C++ Fixed-Point", cpp_I, cpp_Q, COL['cpp']))
if RTL_AVAILABLE:
    ev_panels.append(("RTL", rtl_I, rtl_Q, COL['rtl']))

fig3, axes3 = plt.subplots(1, len(ev_panels), figsize=(6 * len(ev_panels), 5))
if len(ev_panels) == 1: axes3 = [axes3]
fig3.suptitle('Error Vectors relative to Target', fontsize=13, fontweight='bold')

def error_scatter(ax, pred_I, pred_Q, title, colour):
    err_I = (pred_I - tgt_I)[:N_PLOT]
    err_Q = (pred_Q - tgt_Q)[:N_PLOT]
    ax.scatter(err_I, err_Q, s=2, alpha=0.3, c=colour, rasterized=True)
    ax.axhline(0, color='k', lw=0.8); ax.axvline(0, color='k', lw=0.8)
    rms = np.sqrt(np.mean(err_I**2 + err_Q**2))
    ax.set_title(f'{title}\nRMS error = {rms:.4f}', fontsize=10)
    ax.set_xlabel('dI'); ax.set_ylabel('dQ')
    ax.grid(True, lw=0.4, alpha=0.5); ax.set_aspect('equal')
    ax.spines[['top', 'right']].set_visible(False)

for ax, (title, I, Q, col) in zip(axes3, ev_panels):
    error_scatter(ax, I, Q, title, col)
plt.tight_layout()
plt.savefig('rtl_comparison_error_vectors.png', dpi=120, bbox_inches='tight')
plt.show()
print("  Saved: rtl_comparison_error_vectors.png")

# Figure 4 -- Output traces (first N_TRACE symbols)
t = np.arange(N_TRACE)
fig4, (ax_i, ax_q) = plt.subplots(2, 1, figsize=(14, 6), sharex=True)
fig4.suptitle(f'Output Trace -- First {N_TRACE} Symbols  (Python vs C++ vs RTL vs Target)',
              fontsize=12, fontweight='bold')

ax_i.plot(t, tgt_I[:N_TRACE], color=COL['target'], lw=1.4, label='Target',         alpha=0.9)
ax_i.plot(t, py_I[:N_TRACE],  color=COL['py'],     lw=1.0, label='Python Model',   alpha=0.8, ls='--')
if CPP_AVAILABLE:
    ax_i.plot(t, cpp_I[:N_TRACE], color=COL['cpp'], lw=1.0, label='C++ FxP',       alpha=0.8, ls=':')
if RTL_AVAILABLE:
    ax_i.plot(t, rtl_I[:N_TRACE], color=COL['rtl'], lw=1.0, label='RTL',           alpha=0.8, ls='-.')
ax_i.set_ylabel('I component'); ax_i.legend(fontsize=8); ax_i.grid(True, alpha=0.4)

ax_q.plot(t, tgt_Q[:N_TRACE], color=COL['target'], lw=1.4, label='Target',         alpha=0.9)
ax_q.plot(t, py_Q[:N_TRACE],  color=COL['py'],     lw=1.0, label='Python Model',   alpha=0.8, ls='--')
if CPP_AVAILABLE:
    ax_q.plot(t, cpp_Q[:N_TRACE], color=COL['cpp'], lw=1.0, label='C++ FxP',       alpha=0.8, ls=':')
if RTL_AVAILABLE:
    ax_q.plot(t, rtl_Q[:N_TRACE], color=COL['rtl'], lw=1.0, label='RTL',           alpha=0.8, ls='-.')
ax_q.set_xlabel('Symbol index'); ax_q.set_ylabel('Q component')
ax_q.legend(fontsize=8); ax_q.grid(True, alpha=0.4)
plt.tight_layout()
plt.savefig('rtl_comparison_trace.png', dpi=120, bbox_inches='tight')
plt.show()
print("  Saved: rtl_comparison_trace.png")

# Figure 5 -- Quantisation difference histograms
hist_panels = []
if CPP_AVAILABLE:
    hist_panels.append(('C++ Fixed-Point - Python',  cpp_I - py_I, cpp_Q - py_Q, '#6a4c93'))
if RTL_AVAILABLE:
    hist_panels.append(('RTL - Python',              rtl_I - py_I, rtl_Q - py_Q, '#059669'))
if CPP_AVAILABLE and RTL_AVAILABLE:
    hist_panels.append(('RTL - C++ Fixed-Point',     rtl_I - cpp_I, rtl_Q - cpp_Q, '#d97706'))

if hist_panels:
    fig5, axs5 = plt.subplots(len(hist_panels), 2,
                               figsize=(11, 4 * len(hist_panels)))
    if len(hist_panels) == 1: axs5 = [axs5]
    fig5.suptitle('Quantisation Error Histograms', fontsize=12, fontweight='bold')
    for row_axs, (title, dI, dQ, col) in zip(axs5, hist_panels):
        for ax, delta, comp in [(row_axs[0], dI, 'I'), (row_axs[1], dQ, 'Q')]:
            ax.hist(delta, bins=80, color=col, edgecolor='white', linewidth=0.4)
            ax.axvline(np.mean(delta), color='red', lw=1.5, ls='--',
                       label=f'Mean={np.mean(delta):.4f}')
            ax.axvline(0, color='black', lw=1.0)
            ax.set_title(f'{title}  [{comp}]  std={np.std(delta):.4f}', fontsize=9)
            ax.set_xlabel(f'd{comp}'); ax.set_ylabel('Count')
            ax.legend(fontsize=8); ax.grid(True, alpha=0.4)
            ax.spines[['top', 'right']].set_visible(False)
    plt.tight_layout()
    plt.savefig('rtl_comparison_quant_error.png', dpi=120, bbox_inches='tight')
    plt.show()
    print("  Saved: rtl_comparison_quant_error.png")

# ── FINAL SUMMARY CARD ────────────────────────────────────────────────────────
print("\n" + "=" * 70)
print("  FINAL SUMMARY  --  Python vs C++ vs RTL vs Target")
print("=" * 70)

header = f"  {'':22}  {'RX (no EQ)':>14}  {'Python':>14}"
if CPP_AVAILABLE: header += f"  {'C++ FxP':>14}"
if RTL_AVAILABLE: header += f"  {'RTL':>14}"
print(header)

for metric, key, fmt in [('SER',      'SER',      '>14.5f'),
                          ('BER',      'BER',      '>14.6f'),
                          ('Accuracy', 'Accuracy', '>13.4%'),
                          ('EVM (%)',  'EVM',      '>14.2f')]:
    line = f"  {metric:22}  {rx_row[key]:{fmt}}  {py_row[key]:{fmt}}"
    if CPP_AVAILABLE: line += f"  {cpp_row[key]:{fmt}}"
    if RTL_AVAILABLE: line += f"  {rtl_row[key]:{fmt}}"
    print(line)

print(f"\n  Equalisation gain (Python vs RX):")
print(f"    SER reduction : {rx_row['SER'] / max(py_row['SER'], 1e-9):.1f}x")
print(f"    BER reduction : {rx_row['BER'] / max(py_row['BER'], 1e-9):.1f}x")

if CPP_AVAILABLE:
    print(f"\n  C++ Fixed-Point fidelity vs Python:")
    print(f"    Accuracy match : {dq_cpp['Accuracy']:.4%}")
    print(f"    EVM            : {dq_cpp['EVM']:.3f}%")

if RTL_AVAILABLE:
    print(f"\n  RTL fidelity vs Python:")
    print(f"    Accuracy match : {dq_rtl['Accuracy']:.4%}")
    print(f"    EVM            : {dq_rtl['EVM']:.3f}%")

if CPP_AVAILABLE and RTL_AVAILABLE:
    print(f"\n  RTL vs C++ Fixed-Point:")
    print(f"    Accuracy match : {dq_rtl_cpp['Accuracy']:.4%}")
    print(f"    EVM            : {dq_rtl_cpp['EVM']:.3f}%")

print("=" * 70)

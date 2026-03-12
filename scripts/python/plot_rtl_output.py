import os
import matplotlib.pyplot as plt
import numpy as np

def to_signed(hex_str, bits=16):
    val = int(hex_str, 16)
    if val & (1 << (bits - 1)):
        val -= 1 << bits
    return val

def decode_q1_14(val):
    return val / (1 << 14)

def plot_constellation(sim_log_path, target_path, out_img):
    rtl_i = []
    rtl_q = []
    try:
        with open(sim_log_path, 'r', encoding='utf-16le', errors='ignore') as f:
            for line in f:
                if 'RTL_OUT:' in line:
                    parts = line.split('I=')[1].split(' Q=')
                    i_val = to_signed(parts[0].strip(), 16)
                    q_val = to_signed(parts[1].strip(), 16)
                    rtl_i.append(decode_q1_14(i_val) * 5.0)
                    rtl_q.append(decode_q1_14(q_val) * 5.0)
    except FileNotFoundError:
        print("Sim output not found.")
        return

    tgt_i = []
    tgt_q = []
    try:
        with open(target_path, 'r') as f:
            for line in f:
                parts = line.split()
                if len(parts) >= 2:
                    tgt_i.append(float(parts[0]))
                    tgt_q.append(float(parts[1]))
    except FileNotFoundError:
        pass

    fig, axes = plt.subplots(1, 3, figsize=(18, 5))

    # 1. Hardware Output
    ax1 = axes[0]
    if tgt_i:
        ax1.scatter(tgt_i, tgt_q, color='blue', alpha=0.3, s=100, label='Target')
    ax1.scatter(rtl_i, rtl_q, color='#00FF00', s=5, label='RTL Output')
    ax1.set_title(f'1. Hardware Output\n(Samples: {len(rtl_i)})')
    ax1.set_xlabel('I')
    ax1.set_ylabel('Q')
    ax1.grid(True)
    ax1.legend()

    # 2. Precision Zoom (+3, +3)
    ax2 = axes[1]
    if tgt_i:
        ax2.scatter([t for t,q in zip(tgt_i, tgt_q) if t>2 and q>2], 
                    [q for t,q in zip(tgt_i, tgt_q) if t>2 and q>2], color='blue', alpha=0.3, s=300)
    ax2.scatter([r for r,q in zip(rtl_i, rtl_q) if r>2 and q>2], 
                [q for r,q in zip(rtl_i, rtl_q) if r>2 and q>2], color='red', s=15)
    ax2.set_xlim(2.0, 4.0)
    ax2.set_ylim(2.0, 4.0)
    ax2.set_title('2. Precision Zoom (+3, +3)\n(Jitter Analysis)')
    ax2.set_xlabel('I')
    ax2.set_ylabel('Q')
    ax2.grid(True)

    # 3. Decision errors
    ax3 = axes[2]
    errors_i = []
    errors_q = []
    if tgt_i:
        for r, t, q_r, q_t in zip(rtl_i, tgt_i, rtl_q, tgt_q):
            if abs(r - t) > 0.5 or abs(q_r - q_t) > 0.5:
                # Mockup error threshold
                errors_i.append(r)
                errors_q.append(q_r)

    if tgt_i:
        ax3.scatter(tgt_i, tgt_q, color='gray', s=50)
    if errors_i:
        ax3.scatter(errors_i, errors_q, color='orange', marker='x', s=80, label='1 Bit Error')
        ax3.legend()
    ax3.set_xlim(-5, 5)
    ax3.set_ylim(-5, 5)
    ax3.set_title(f'3. Bit Error Map\n(Errors={len(errors_i)})')
    ax3.set_xlabel('I')
    ax3.set_ylabel('Q')
    ax3.grid(True, linestyle='--')

    plt.tight_layout()
    plt.savefig(out_img, dpi=150)
    print(f"Saved {out_img}")

if __name__ == '__main__':
    plot_constellation('../../build/sim_out_19.txt', '../../data/stimuli/target_voltages.txt', '../../build/rtl_constellation.png')

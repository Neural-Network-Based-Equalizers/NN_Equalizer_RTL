"""
BiLSTM-CNN Equalizer - Fixed-Point Simulation Pipeline
=======================================================
This script does everything end-to-end:
  1. Trains a BiLSTM-CNN equalizer in Keras (float32)
  2. Exports all weights as Q1.14 fixed-point integer .txt files
  3. Generates input stimuli file (also Q1.14 integers)
  4. Calls the C++ simulator (bit-exact hardware model)
  5. Loads C++ output, dequantizes, and compares vs float model
  6. Plots BER and constellation diagram

Usage:
    python3 simulate_bilstm_cnn.py

Requires:
    pip install numpy tensorflow matplotlib scipy
    g++ bilstm_cnn_equalizer_sim.cpp -o bilstm_sim -O2
"""

import os
import subprocess
import numpy as np
import matplotlib.pyplot as plt
from scipy.special import erfc

# ---------------------------------------------------------------
# CONFIGURATION (must match C++ header constants)
# ---------------------------------------------------------------
FRAC_BITS    = 14
SCALE        = 2 ** FRAC_BITS          # 16384
MAX_INT16    = 32767
MIN_INT16    = -32768

INPUT_SYMBOLS = 5
INPUT_WIDTH   = INPUT_SYMBOLS * 2      # 10
CNN_FILTERS   = 8
CNN_KERNEL    = 3
CNN_KERNEL_W  = CNN_KERNEL * 2         # 6
CNN_OUT_LEN   = INPUT_WIDTH - CNN_KERNEL_W + 1  # 5
LSTM_UNITS    = 16
BILSTM_SIZE   = 2 * LSTM_UNITS         # 32
OUTPUT_SIZE   = 2                      # I, Q

SIM_DATA_DIR  = "sim_data"
CPP_EXE       = "./bilstm_sim"
CPP_SRC       = "bilstm_cnn_equalizer_sim.cpp"

# Channel / Training parameters
N_TRAIN       = 20000
N_TEST        = 5000
SNR_DB        = 15.0
MOD_ORDER     = 4   # QPSK
EPOCHS        = 30
BATCH_SIZE    = 256

os.makedirs(SIM_DATA_DIR, exist_ok=True)

# ---------------------------------------------------------------
# HELPER: Fixed-Point Conversion
# ---------------------------------------------------------------
def to_fxp(x: np.ndarray) -> np.ndarray:
    """Float -> Q1.14 integer, saturated to 16-bit"""
    scaled = np.round(x * SCALE).astype(np.int64)
    return np.clip(scaled, MIN_INT16, MAX_INT16).astype(np.int32)

def from_fxp(x: np.ndarray) -> np.ndarray:
    """Q1.14 integer -> float"""
    return x.astype(np.float32) / SCALE

def write_txt(filename: str, data: np.ndarray):
    """Write integer array to text file (one value per line)"""
    path = os.path.join(SIM_DATA_DIR, filename)
    np.savetxt(path, data.flatten().astype(int), fmt='%d')
    print(f"  [EXPORT] {filename:30s}  ({data.size} values)")

# ---------------------------------------------------------------
# 1. CHANNEL SIMULATION
# ---------------------------------------------------------------
def qpsk_symbols(n: int) -> np.ndarray:
    """Generate random QPSK symbols (unit energy)"""
    bits = np.random.randint(0, 2, (n, 2))
    I = (2 * bits[:, 0] - 1) / np.sqrt(2)
    Q = (2 * bits[:, 1] - 1) / np.sqrt(2)
    return (I + 1j * Q)

def multipath_channel(tx: np.ndarray, snr_db: float) -> np.ndarray:
    """Simple 3-tap multipath channel with AWGN"""
    # Channel taps (complex)
    h = np.array([1.0, 0.5 + 0.3j, -0.2 + 0.1j])
    rx = np.convolve(tx, h, mode='same')

    # Add AWGN
    snr_lin = 10 ** (snr_db / 10)
    noise_std = np.sqrt(1.0 / (2 * snr_lin))
    noise = noise_std * (np.random.randn(len(rx)) + 1j * np.random.randn(len(rx)))
    return rx + noise

def build_windows(rx: np.ndarray, tx: np.ndarray, window: int = INPUT_SYMBOLS):
    """Sliding window extraction: X=[window complex samples], Y=[center I,Q]"""
    half = window // 2
    X, Y = [], []
    for i in range(half, len(rx) - half):
        win = rx[i - half: i - half + window]
        X.append(np.concatenate([win.real, win.imag]))   # interleaved I,Q
        Y.append([tx[i].real, tx[i].imag])
    return np.array(X, dtype=np.float32), np.array(Y, dtype=np.float32)

# ---------------------------------------------------------------
# 2. BUILD & TRAIN KERAS MODEL
# ---------------------------------------------------------------
def build_model():
    import tensorflow as tf
    from tensorflow.keras import layers, models

    inp = layers.Input(shape=(INPUT_WIDTH,))
    x   = layers.Reshape((INPUT_WIDTH, 1))(inp)

    # CNN feature extractor
    x = layers.Conv1D(CNN_FILTERS, CNN_KERNEL_W,
                      padding='valid', activation='relu',
                      name='conv1d')(x)

    # BiLSTM
    x = layers.Bidirectional(
            layers.LSTM(LSTM_UNITS, return_sequences=False, name='lstm'),
            name='bilstm')(x)

    # Dense output
    out = layers.Dense(OUTPUT_SIZE, activation=None, name='dense_out')(x)

    model = models.Model(inp, out)
    model.compile(optimizer='adam', loss='mse')
    model.summary()
    return model

# ---------------------------------------------------------------
# 3. EXPORT WEIGHTS TO FIXED-POINT .TXT FILES
# ---------------------------------------------------------------
def export_cnn_weights(model):
    """Export Conv1D weights and biases"""
    conv = model.get_layer('conv1d')
    # Keras Conv1D weight shape: (kernel_size, in_channels, out_channels)
    # We need: [out_channels (filters), kernel_size_real]
    W, b = conv.get_weights()
    # W shape: (CNN_KERNEL_W, 1, CNN_FILTERS)
    W_reordered = W[:, 0, :].T  # -> (CNN_FILTERS, CNN_KERNEL_W)
    write_txt("CNN_W.txt", to_fxp(W_reordered))
    write_txt("CNN_b.txt", to_fxp(b))

def export_lstm_weights(model):
    """Export forward and backward LSTM weights"""
    # Keras BiLSTM stores weights as:
    # forward LSTM: kernel=(input_dim, 4*units), recurrent=(units, 4*units), bias=(4*units,)
    # Gate order in Keras: i, f, c (g), o
    bilstm = model.get_layer('bilstm')

    def split_gates(W_kernel, W_recur, bias, prefix, input_dim):
        """Split combined Keras LSTM weights into 4 gate matrices"""
        u = LSTM_UNITS
        # Kernel: (input_dim, 4*u)
        Wi = W_kernel[:, 0*u : 1*u].T  # (u, input_dim)
        Wf = W_kernel[:, 1*u : 2*u].T
        Wg = W_kernel[:, 2*u : 3*u].T
        Wo = W_kernel[:, 3*u : 4*u].T

        # Recurrent: (u, 4*u)
        Ui = W_recur[:, 0*u : 1*u].T   # (u, u)
        Uf = W_recur[:, 1*u : 2*u].T
        Ug = W_recur[:, 2*u : 3*u].T
        Uo = W_recur[:, 3*u : 4*u].T

        # Bias: (4*u,)
        bi = bias[0*u : 1*u]
        bf = bias[1*u : 2*u]
        bg = bias[2*u : 3*u]
        bo = bias[3*u : 4*u]

        write_txt(f"{prefix}_Wi.txt", to_fxp(Wi))
        write_txt(f"{prefix}_Wf.txt", to_fxp(Wf))
        write_txt(f"{prefix}_Wg.txt", to_fxp(Wg))
        write_txt(f"{prefix}_Wo.txt", to_fxp(Wo))
        write_txt(f"{prefix}_Ui.txt", to_fxp(Ui))
        write_txt(f"{prefix}_Uf.txt", to_fxp(Uf))
        write_txt(f"{prefix}_Ug.txt", to_fxp(Ug))
        write_txt(f"{prefix}_Uo.txt", to_fxp(Uo))
        write_txt(f"{prefix}_bi.txt", to_fxp(bi))
        write_txt(f"{prefix}_bf.txt", to_fxp(bf))
        write_txt(f"{prefix}_bg.txt", to_fxp(bg))
        write_txt(f"{prefix}_bo.txt", to_fxp(bo))

    # Forward LSTM weights
    fwd_weights = bilstm.forward_layer.get_weights()
    split_gates(fwd_weights[0], fwd_weights[1], fwd_weights[2], "LSTM_F", CNN_FILTERS)

    # Backward LSTM weights
    bwd_weights = bilstm.backward_layer.get_weights()
    split_gates(bwd_weights[0], bwd_weights[1], bwd_weights[2], "LSTM_B", CNN_FILTERS)

def export_dense_weights(model):
    """Export output Dense weights"""
    dense = model.get_layer('dense_out')
    W, b = dense.get_weights()
    # W shape: (BILSTM_SIZE, OUTPUT_SIZE) -> need (OUTPUT_SIZE, BILSTM_SIZE)
    write_txt("DENSE_W.txt", to_fxp(W.T))
    write_txt("DENSE_b.txt", to_fxp(b))

def export_all_weights(model):
    print("\n[EXPORT] Converting float weights to Q1.14 fixed-point...")
    export_cnn_weights(model)
    export_lstm_weights(model)
    export_dense_weights(model)
    print("[EXPORT] Done.")

# ---------------------------------------------------------------
# 4. EXPORT INPUT STIMULI
# ---------------------------------------------------------------
def export_stimuli(X_test: np.ndarray):
    """Write test inputs as Q1.14 integers"""
    X_fxp = to_fxp(X_test)   # (N_TEST, INPUT_WIDTH)
    # Write as flat stream: each row is one window
    path = os.path.join(SIM_DATA_DIR, "input_stimuli.txt")
    with open(path, 'w') as f:
        for row in X_fxp:
            f.write(' '.join(str(v) for v in row) + '\n')
    print(f"[EXPORT] input_stimuli.txt  ({X_test.shape[0]} windows)")

# ---------------------------------------------------------------
# 5. COMPILE & RUN C++ SIMULATOR
# ---------------------------------------------------------------
def compile_cpp():
    print("\n[CPP] Compiling C++ simulator...")
    result = subprocess.run(
        ['g++', CPP_SRC, '-o', 'bilstm_sim', '-O2', '-std=c++17'],
        capture_output=True, text=True
    )
    if result.returncode != 0:
        print("[CPP] COMPILATION FAILED:")
        print(result.stderr)
        raise RuntimeError("C++ compilation failed")
    print("[CPP] Compilation successful.")

def run_cpp_sim():
    print("\n[CPP] Running fixed-point simulation...")
    result = subprocess.run(
        [CPP_EXE],
        capture_output=True, text=True
    )
    print(result.stdout)
    if result.returncode != 0:
        print("[CPP] RUNTIME ERROR:")
        print(result.stderr)
        raise RuntimeError("C++ simulation failed")
    print("[CPP] Simulation complete.")

# ---------------------------------------------------------------
# 6. LOAD C++ OUTPUT & COMPARE
# ---------------------------------------------------------------
def load_cpp_output() -> np.ndarray:
    path = os.path.join(SIM_DATA_DIR, "output_integers.txt")
    data = np.loadtxt(path, dtype=np.int32)  # (N_TEST, 2)
    return from_fxp(data)  # dequantize to float

def qpsk_demod(iq: np.ndarray) -> np.ndarray:
    """Hard decision QPSK demodulation"""
    I_bits = (iq[:, 0] > 0).astype(int)
    Q_bits = (iq[:, 1] > 0).astype(int)
    return np.stack([I_bits, Q_bits], axis=1)

def compute_ber(y_pred: np.ndarray, y_true: np.ndarray) -> float:
    pred_bits = qpsk_demod(y_pred)
    true_bits = qpsk_demod(y_true)
    return np.mean(pred_bits != true_bits)

# ---------------------------------------------------------------
# 7. VISUALIZATION
# ---------------------------------------------------------------
def plot_results(y_true, y_float, y_fxp, title="BiLSTM-CNN Equalizer Results"):
    fig, axes = plt.subplots(1, 3, figsize=(15, 5))
    fig.suptitle(title, fontsize=14, fontweight='bold')

    # Constellation: True
    ax = axes[0]
    ax.scatter(y_true[:500, 0], y_true[:500, 1], s=8, alpha=0.5, c='green')
    ax.set_title("Reference QPSK Symbols")
    ax.set_xlabel("I"); ax.set_ylabel("Q")
    ax.axhline(0, c='k', lw=0.5); ax.axvline(0, c='k', lw=0.5)
    ax.set_aspect('equal'); ax.grid(True, alpha=0.3)

    # Constellation: Float model
    ax = axes[1]
    ax.scatter(y_float[:500, 0], y_float[:500, 1], s=8, alpha=0.5, c='blue')
    ber_float = compute_ber(y_float, y_true)
    ax.set_title(f"Float Model Output\nBER = {ber_float:.2e}")
    ax.set_xlabel("I"); ax.set_ylabel("Q")
    ax.axhline(0, c='k', lw=0.5); ax.axvline(0, c='k', lw=0.5)
    ax.set_aspect('equal'); ax.grid(True, alpha=0.3)

    # Constellation: Fixed-point C++ model
    ax = axes[2]
    ax.scatter(y_fxp[:500, 0], y_fxp[:500, 1], s=8, alpha=0.5, c='red')
    ber_fxp = compute_ber(y_fxp, y_true)
    ax.set_title(f"C++ Fixed-Point Output (Q1.14)\nBER = {ber_fxp:.2e}")
    ax.set_xlabel("I"); ax.set_ylabel("Q")
    ax.axhline(0, c='k', lw=0.5); ax.axvline(0, c='k', lw=0.5)
    ax.set_aspect('equal'); ax.grid(True, alpha=0.3)

    plt.tight_layout()
    plt.savefig("bilstm_cnn_results.png", dpi=150, bbox_inches='tight')
    print("\n[PLOT] Saved bilstm_cnn_results.png")
    plt.show()

def plot_mse_comparison(y_float, y_fxp, y_true):
    """Plot quantization error distribution"""
    err_float = np.sqrt(np.sum((y_float - y_true)**2, axis=1))
    err_fxp   = np.sqrt(np.sum((y_fxp   - y_true)**2, axis=1))
    delta     = np.abs(y_fxp - y_float)

    fig, axes = plt.subplots(1, 2, figsize=(12, 4))
    fig.suptitle("Float vs Fixed-Point Error Analysis", fontweight='bold')

    axes[0].hist(err_float, bins=50, alpha=0.6, label='Float32', color='blue')
    axes[0].hist(err_fxp,   bins=50, alpha=0.6, label='Q1.14 C++', color='red')
    axes[0].set_xlabel("Euclidean Error"); axes[0].set_ylabel("Count")
    axes[0].set_title("Error Distribution")
    axes[0].legend(); axes[0].grid(True, alpha=0.3)

    axes[1].hist(delta[:, 0], bins=50, alpha=0.6, label='I channel', color='purple')
    axes[1].hist(delta[:, 1], bins=50, alpha=0.6, label='Q channel', color='orange')
    axes[1].set_xlabel("|Fxp - Float| difference")
    axes[1].set_title("Quantization Delta (C++ vs Keras)")
    axes[1].legend(); axes[1].grid(True, alpha=0.3)

    plt.tight_layout()
    plt.savefig("bilstm_cnn_error_analysis.png", dpi=150, bbox_inches='tight')
    print("[PLOT] Saved bilstm_cnn_error_analysis.png")
    plt.show()

# ---------------------------------------------------------------
# MAIN
# ---------------------------------------------------------------
def main():
    print("=" * 60)
    print("  BiLSTM-CNN EQUALIZER - FIXED-POINT SIMULATION PIPELINE")
    print("=" * 60)

    # --- Step 1: Generate Channel Data ---
    print("\n[DATA] Generating channel data...")
    np.random.seed(42)
    tx_train = qpsk_symbols(N_TRAIN + INPUT_SYMBOLS)
    rx_train = multipath_channel(tx_train, SNR_DB)
    X_train, Y_train = build_windows(rx_train, tx_train)

    tx_test  = qpsk_symbols(N_TEST + INPUT_SYMBOLS)
    rx_test  = multipath_channel(tx_test, SNR_DB)
    X_test,  Y_test  = build_windows(rx_test, tx_test)
    print(f"  Train: X{X_train.shape}, Y{Y_train.shape}")
    print(f"  Test:  X{X_test.shape},  Y{Y_test.shape}")

    # --- Step 2: Build & Train Model ---
    print("\n[TRAIN] Building and training BiLSTM-CNN model...")
    model = build_model()
    history = model.fit(
        X_train, Y_train,
        validation_split=0.1,
        epochs=EPOCHS,
        batch_size=BATCH_SIZE,
        verbose=1
    )

    # Float model predictions
    y_float = model.predict(X_test, batch_size=BATCH_SIZE, verbose=0)
    ber_float = compute_ber(y_float, Y_test)
    print(f"\n[RESULT] Float model BER: {ber_float:.4e}")

    # --- Step 3: Export Weights ---
    export_all_weights(model)
    export_stimuli(X_test)

    # --- Step 4: Compile & Run C++ Simulator ---
    compile_cpp()
    run_cpp_sim()

    # --- Step 5: Load & Compare Results ---
    print("\n[COMPARE] Loading C++ output and comparing...")
    y_fxp = load_cpp_output()

    ber_fxp = compute_ber(y_fxp, Y_test)
    mse_fxp = np.mean((y_fxp - y_float)**2)

    print(f"\n{'='*50}")
    print(f"  RESULTS SUMMARY")
    print(f"{'='*50}")
    print(f"  Float32 Keras Model BER   : {ber_float:.4e}")
    print(f"  Q1.14 C++ Simulator BER   : {ber_fxp:.4e}")
    print(f"  BER degradation           : {abs(ber_fxp - ber_float):.4e}")
    print(f"  MSE (fxp vs float)        : {mse_fxp:.6f}  (quantization error)")
    print(f"  Max |delta| I-channel     : {np.max(np.abs(y_fxp[:,0] - y_float[:,0])):.6f}")
    print(f"  Max |delta| Q-channel     : {np.max(np.abs(y_fxp[:,1] - y_float[:,1])):.6f}")
    print(f"{'='*50}")

    # --- Step 6: Plots ---
    print("\n[PLOT] Generating result plots...")
    plot_results(Y_test, y_float, y_fxp)
    plot_mse_comparison(y_float, y_fxp, Y_test)

    print("\n[DONE] Pipeline complete.")

if __name__ == "__main__":
    main()

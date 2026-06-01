import os
import numpy as np
import tensorflow as tf
from tensorflow.keras.models import Model
from tensorflow.keras.layers import Input, LSTM, Bidirectional, Conv1D
from tensorflow.keras.callbacks import EarlyStopping

np.random.seed(42)
tf.random.set_seed(42)

# --- Parameters ---
INPUT_LEN   = 81
OUTPUT_LEN  = 61
N_FEATURES  = 2
N_H         = 35
N_F         = 2
KERNEL_SIZE = 21

MAX_VAL = 5.0
SYMBOLS_PER_COMBO = 10000

# --- 1. Channel Simulator ---
def simulate_channel(n_sym, snr, cd, gamma):
    points = np.array([-3, -1, 1, 3])
    constellation = np.array([r + 1j*i for r in points for i in points])
    tx = constellation[np.random.randint(0, 16, n_sym)]

    # Chromatic Dispersion (simple 3-tap)
    h = np.array([cd*0.5j, 1.0+0j, cd*0.5j])
    h /= np.sqrt(np.sum(np.abs(h)**2))
    rx = np.convolve(tx, h, mode='same')

    # Kerr Nonlinearity
    rx = rx * np.exp(1j * gamma * np.abs(rx)**2)

    # Phase noise
    phase_noise_strength = 0.0002
    rx = rx * np.exp(1j * np.cumsum(np.random.normal(0, phase_noise_strength, n_sym)))

    # AWGN
    sig_pwr = np.mean(np.abs(tx)**2)
    noise_pwr = sig_pwr / (10**(snr/10.0))
    noise = np.sqrt(noise_pwr/2) * (np.random.randn(n_sym) + 1j*np.random.randn(n_sym))
    rx = rx + noise
    return rx, tx

print("Generating dataset...")
SNR_values   = [25, 30]
CD_values    = [0.1, 0.2]
Gamma_values = [0.02, 0.03]

X_all, y_all = [], []
OFFSET  = (INPUT_LEN - OUTPUT_LEN) // 2

for snr in SNR_values:
    for cd in CD_values:
        for gamma in Gamma_values:
            rx, tx = simulate_channel(SYMBOLS_PER_COMBO, snr, cd, gamma)
            # Use stride=1
            for start in range(0, len(rx) - INPUT_LEN + 1, 20):
                window_rx = rx[start : start + INPUT_LEN]
                window_tx = tx[start : start + INPUT_LEN]
                feat = np.stack([window_rx.real, window_rx.imag], axis=-1)
                center_tx = window_tx[OFFSET : OFFSET + OUTPUT_LEN]
                tgt  = np.stack([center_tx.real, center_tx.imag], axis=-1)
                X_all.append(feat)
                y_all.append(tgt)

X_all = np.array(X_all, dtype=np.float32) / MAX_VAL
y_all = np.array(y_all, dtype=np.float32) / MAX_VAL

from sklearn.model_selection import train_test_split
X_train, X_test, y_train, y_test = train_test_split(X_all, y_all, test_size=0.1, random_state=42)
print(f"Train samples: {len(X_train)}, Test samples: {len(X_test)}")

# --- 2. Build Model ---
print("Building model...")
inputs = Input(shape=(INPUT_LEN, N_FEATURES), name='input_sequence')
x = Bidirectional(LSTM(N_H, return_sequences=True, activation='tanh', recurrent_activation='sigmoid', name='lstm_fwd_1'), merge_mode='concat', name='biLSTM_1')(inputs)
x = Bidirectional(LSTM(N_H, return_sequences=True, activation='tanh', recurrent_activation='sigmoid', name='lstm_fwd_2'), merge_mode='concat', name='biLSTM_2')(x)
outputs = Conv1D(filters=N_F, kernel_size=KERNEL_SIZE, padding='valid', activation='linear', name='cnn_output')(x)

model = Model(inputs=inputs, outputs=outputs)
model.compile(optimizer=tf.keras.optimizers.Adam(learning_rate=0.002), loss='mse')

# --- QAT Callback ---
class Q1_14_QuantizerCallback(tf.keras.callbacks.Callback):
    def on_train_batch_end(self, batch, logs=None):
        for layer in self.model.layers:
            weights = layer.get_weights()
            if weights:
                # Snap weights to nearest 1/16384, clamp to [-2.0, 1.9999]
                q_w = [np.clip(np.round(w * 16384.0) / 16384.0, -2.0, 1.99993896) for w in weights]
                layer.set_weights(q_w)

# --- 3. Train Model ---
print("Training model with QAT...")
early_stop = EarlyStopping(monitor='val_loss', patience=3, restore_best_weights=True)
qat_cb = Q1_14_QuantizerCallback()
model.fit(X_train, y_train, validation_data=(X_test, y_test), epochs=15, batch_size=64, callbacks=[early_stop, qat_cb])

# --- 4. Quantize and Export Weights ---
print("Exporting weights to Q1.14 fixed point...")
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(SCRIPT_DIR, "../sim_data/weights_bilstm")
os.makedirs(OUT_DIR, exist_ok=True)

FRAC_BITS = 14
SCALE_Q   = 1 << FRAC_BITS
def quantize(arr):
    return np.clip(np.round(arr * SCALE_Q), -32768, 32767).astype(int)

def save_flat(path, arr):
    np.savetxt(path, arr.flatten(), fmt='%d')

bilstm_idx = 1
for layer in model.layers:
    if isinstance(layer, Bidirectional):
        fwd, bwd = layer.forward_layer, layer.backward_layer
        W_f, RW_f, b_f = fwd.weights[0].numpy(), fwd.weights[1].numpy(), fwd.weights[2].numpy() if len(fwd.weights)>2 else np.zeros((fwd.weights[0].shape[1],))
        W_b, RW_b, b_b = bwd.weights[0].numpy(), bwd.weights[1].numpy(), bwd.weights[2].numpy() if len(bwd.weights)>2 else np.zeros((bwd.weights[0].shape[1],))
        save_flat(f"{OUT_DIR}/L{bilstm_idx}_forward_W.txt", quantize(W_f))
        save_flat(f"{OUT_DIR}/L{bilstm_idx}_forward_RW.txt", quantize(RW_f))
        save_flat(f"{OUT_DIR}/L{bilstm_idx}_forward_b.txt", quantize(b_f))
        save_flat(f"{OUT_DIR}/L{bilstm_idx}_backward_W.txt", quantize(W_b))
        save_flat(f"{OUT_DIR}/L{bilstm_idx}_backward_RW.txt", quantize(RW_b))
        save_flat(f"{OUT_DIR}/L{bilstm_idx}_backward_b.txt", quantize(b_b))
        bilstm_idx += 1
    elif isinstance(layer, Conv1D):
        W = layer.weights[0].numpy()
        b = layer.weights[1].numpy() if len(layer.weights)>1 else np.zeros((W.shape[-1],))
        save_flat(f"{OUT_DIR}/L3_W.txt", quantize(W))
        save_flat(f"{OUT_DIR}/L3_b.txt", quantize(b))

# --- 5. Export Simulation Data ---
n_samples = 200
X_q = quantize(X_test[:n_samples])
y_t_q = quantize(y_test[:n_samples])
y_p_q = quantize(model.predict(X_test[:n_samples], verbose=0))

with open(f"{OUT_DIR}/input_stimuli.txt", 'w') as f:
    for s in range(n_samples):
        for t in range(X_q.shape[1]):
            f.write(f"{X_q[s, t, 0]} {X_q[s, t, 1]}\n")

with open(f"{OUT_DIR}/target_voltages.txt", 'w') as f:
    for s in range(n_samples):
        for t in range(y_t_q.shape[1]):
            f.write(f"{y_t_q[s, t, 0]} {y_t_q[s, t, 1]}\n")

with open(f"{OUT_DIR}/expected_outputs.txt", 'w') as f:
    for s in range(n_samples):
        for t in range(y_p_q.shape[1]):
            f.write(f"{y_p_q[s, t, 0]} {y_p_q[s, t, 1]}\n")

print("Done! Weights and stimuli exported to sim_data/weights_bilstm/")

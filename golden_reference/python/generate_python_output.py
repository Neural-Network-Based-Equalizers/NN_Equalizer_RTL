import os
import numpy as np
from tensorflow.keras.models import load_model
from sklearn.model_selection import train_test_split

def main():
    # 1. Load the dataset (scaled) and metadata
    dataset_path = 'optical_dataset.npz'
    if not os.path.exists(dataset_path):
        print(f"Error: {dataset_path} not found in the current directory.")
        return

    data = np.load(dataset_path)
    X_data_scaled = data['X_data']
    y_data_scaled = data['y_data']
    max_val = float(data['max_val'])
    
    # 2. Re-create the X_test split (matching diverse_channles.ipynb Block A)
    _, X_test, _, _ = train_test_split(
        X_data_scaled, y_data_scaled, 
        test_size=0.2, 
        shuffle=False, 
        random_state=42
    )

    # 3. Slice to N_SIM = 2000 samples
    N_SIM = 2000
    X_slice = X_test[:N_SIM]

    # 4. Load Keras model
    model_path = 'my_equalizer_model.keras'
    if not os.path.exists(model_path):
        print(f"Error: {model_path} not found in the current directory.")
        return

    print("Loading model and predicting...")
    model = load_model(model_path)
    
    # Predict live (output scale is normalized, from 0 to 1)
    py_pred_normalized = model.predict(X_slice, verbose=0)
    
    # Un-normalize to voltage scale
    py_pred = py_pred_normalized * max_val

    # 5. Quantize to Q1.14 fixed-point integer format
    FRAC_BITS = 14
    SCALE_Q = 1 << FRAC_BITS
    py_pred_quantized = np.clip(np.round(py_pred / max_val * SCALE_Q), -32768, 32767).astype(int)

    # 6. Save as 'python_output.txt' in '../../sim_data/'
    out_dir = os.path.join('..', '..', 'sim_data')
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, 'python_output.txt')
    
    np.savetxt(out_path, py_pred_quantized, fmt='%d %d')
    print(f"Success! Python outputs exported to: {out_path}")

if __name__ == '__main__':
    main()

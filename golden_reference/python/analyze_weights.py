import tensorflow as tf
import numpy as np

model = tf.keras.models.load_model('my_equalizer_model.keras')

with open('weights_output_utf8.txt', 'w', encoding='utf-8') as f:
    f.write("Model loaded successfully.\\n\\n")

    max_weight = 0
    max_bias = 0

    for i, layer in enumerate(model.layers):
        if hasattr(layer, 'get_weights') and len(layer.get_weights()) > 0:
            weights = layer.get_weights()[0]
            biases = layer.get_weights()[1]
            f.write(f"Layer {i} - {layer.name}:\\n")
            f.write(f"  Weights min: {np.min(weights):.6f}, max: {np.max(weights):.6f}, abs_max: {np.max(np.abs(weights)):.6f}\\n")
            f.write(f"  Biases min: {np.min(biases):.6f}, max: {np.max(biases):.6f}, abs_max: {np.max(np.abs(biases)):.6f}\\n\\n")
            
            max_weight = max(max_weight, np.max(np.abs(weights)))
            max_bias = max(max_bias, np.max(np.abs(biases)))

    f.write(f"Global max absolute weight: {max_weight:.6f}\\n")
    f.write(f"Global max absolute bias: {max_bias:.6f}\\n")


# finlay it is 37 bit width 
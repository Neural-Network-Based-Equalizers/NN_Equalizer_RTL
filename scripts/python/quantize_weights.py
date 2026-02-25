import sys
import os

# Q1.14 parameters
WIDTH = 16
FRAC_BITS = 14

def float_to_fixed(val, width=WIDTH, frac_bits=FRAC_BITS):
    """
    Convert float to Q<width-frac_bits>.frac_bits fixed point integer.
    """
    scale = 1 << frac_bits
    max_val = (1 << (width - 1)) - 1
    min_val = -(1 << (width - 1))

    # Scale and round
    scaled = val * scale
    fixed_val = int(round(scaled))

    # Saturate
    if fixed_val > max_val:
        fixed_val = max_val
    elif fixed_val < min_val:
        fixed_val = min_val

    return fixed_val

def to_hex(val, width=WIDTH):
    """
    Convert signed integer to hex string (two's complement).
    """
    if val < 0:
        val = (1 << width) + val
    return f"{val:04X}" # 4 hex digits for 16 bits

def process_file(input_file, output_file):
    print(f"Quantizing {input_file} -> {output_file}")

    try:
        with open(input_file, 'r') as f:
            lines = f.readlines()
    except FileNotFoundError:
        print(f"Error: {input_file} not found.")
        return

    count = 0
    with open(output_file, 'w') as f:
        for line in lines:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            try:
                float_val = float(line)
                fixed_val = float_to_fixed(float_val)
                hex_val = to_hex(fixed_val)
                f.write(f"{hex_val}\n")
                count += 1
            except ValueError:
                print(f"Skipping invalid line: {line}")

    print(f"Processed {count} lines.")

if __name__ == "__main__":
    input_path = "data/dummy_weights.txt"
    output_path = "data/quantized_dummy_weights.hex"

    # If arguments provided
    if len(sys.argv) > 2:
        input_path = sys.argv[1]
        output_path = sys.argv[2]

    process_file(input_path, output_path)

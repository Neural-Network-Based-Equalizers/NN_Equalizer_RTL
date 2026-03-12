import os

def to_hex16(val_str):
    try:
        val = int(round(float(val_str)))
        return f"{val & 0xFFFF:04X}"
    except ValueError:
        return '0000'

def format_in(in_path, out_path):
    with open(in_path, 'r') as f:
        lines = [line.strip() for line in f if line.strip()]
    
    with open(out_path, 'w') as f:
        for i in range(0, len(lines), 2):
            if i+1 < len(lines):
                re = to_hex16(lines[i])
                im = to_hex16(lines[i+1])
                f.write(f"{re} {im}\n")

def format_out(in_path, out_path):
    with open(in_path, 'r') as f:
        lines = [line.strip() for line in f if line.strip()]
        
    with open(out_path, 'w') as f:
        for line in lines:
            parts = line.split()
            if len(parts) >= 2:
                re = to_hex16(parts[0])
                im = to_hex16(parts[1])
                f.write(f"{re} {im}\n")

base = "d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/stimuli/"
format_in(base + "input_symbols.txt", base + "input_symbols_hex.txt")
format_out(base + "target_voltages.txt", base + "target_voltages_hex.txt")
print("Done formatting stimuli")

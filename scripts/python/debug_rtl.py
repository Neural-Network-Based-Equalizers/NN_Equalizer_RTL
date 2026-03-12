import os, sys
BASE = 'd:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL'

def h16(h): 
    v = int(h, 16)
    return v - 0x10000 if v >= 0x8000 else v

# Load weights
L1_W = [h16(l.strip()) for l in open(f'{BASE}/data/weights/L1_W_hex.txt') if l.strip()]
L1_b = [h16(l.strip()) for l in open(f'{BASE}/data/weights/L1_b_hex.txt') if l.strip()]
L2_W = [h16(l.strip()) for l in open(f'{BASE}/data/weights/L2_W_hex.txt') if l.strip()]
L2_b = [h16(l.strip()) for l in open(f'{BASE}/data/weights/L2_b_hex.txt') if l.strip()]
L3_W = [h16(l.strip()) for l in open(f'{BASE}/data/weights/L3_W_hex.txt') if l.strip()]
L3_b = [h16(l.strip()) for l in open(f'{BASE}/data/weights/L3_b_hex.txt') if l.strip()]

# Load first 5 input symbols (one window)
rows = [l.strip().split() for l in open(f'{BASE}/data/stimuli/input_symbols_hex.txt') if l.strip()][:5]
syms = [(h16(r[0]), h16(r[1])) for r in rows]

# RTL input scaler: v * 3277 >> 14
SF = 3277
def scale(v):
    m = int(v) * SF
    r = m >> 14
    r = r & 0xFFFF
    return r - 0x10000 if r >= 0x8000 else r

window = []
for re, im in syms:
    window += [scale(re), scale(im)]

print('Scaled window (10 values):')
for i, v in enumerate(window):
    print(f'  w[{i}] = {v:6d}  (0x{v&0xFFFF:04X})')

def sat(v): return max(-32768, min(32767, int(v)))

# Method A: RTL formula  addr = neuron * N_IN + input
def layer_A(inp, W, b, n_in, n_out, relu):
    out = []
    for n in range(n_out):
        acc = 0
        for i in range(n_in):
            acc += inp[i] * W[n * n_in + i]
        biased = (acc >> 14) + b[n]
        if relu and biased < 0: biased = 0
        out.append(sat(biased))
    return out

# Method B: Transposed  addr = input * N_OUT + neuron
def layer_B(inp, W, b, n_in, n_out, relu):
    out = []
    for n in range(n_out):
        acc = 0
        for i in range(n_in):
            acc += inp[i] * W[i * n_out + n]
        biased = (acc >> 14) + b[n]
        if relu and biased < 0: biased = 0
        out.append(sat(biased))
    return out

# Run both methods
l1A = layer_A(window, L1_W, L1_b, 10, 32, True)
l2A = layer_A(l1A,   L2_W, L2_b, 32, 32, True)
l3A = layer_A(l2A,   L3_W, L3_b, 32,  2, False)

l1B = layer_B(window, L1_W, L1_b, 10, 32, True)
l2B = layer_B(l1B,    L2_W, L2_b, 32, 32, True)
l3B = layer_B(l2B,    L3_W, L3_b, 32,  2, False)

# Load C++ reference
cpp_lines = [l.strip().split() for l in open(f'{BASE}/data/stimuli/cpp_outputs.txt') if l.strip()][:5]
print()
print('Results comparison:')
print(f'  Method A (RTL: n*N_IN+i): I={l3A[0]:8d}  Q={l3A[1]:8d}')
print(f'  Method B (Transposed    ): I={l3B[0]:8d}  Q={l3B[1]:8d}')
print(f'  C++ golden   (sample #1): I={cpp_lines[0][0]:>8s}  Q={cpp_lines[0][1]:>8s}')
print()
print('C++ first 5 samples:')
for k, row in enumerate(cpp_lines):
    print(f'  [{k+1}] I={int(row[0]):8d}  Q={int(row[1]):8d}')

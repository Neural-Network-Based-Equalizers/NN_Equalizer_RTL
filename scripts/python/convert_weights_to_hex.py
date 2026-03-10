import os
import glob

def convert_to_hex(folder_path):
    txt_files = glob.glob(os.path.join(folder_path, '*.txt'))
    
    for fw in txt_files:
        if 'hex' in fw or 'output' in fw or 'analysis' in fw: continue
        with open(fw, 'r') as f:
            lines = f.readlines()
            
        hex_lines = []
        for line in lines:
            line = line.strip()
            if not line: continue
            
            # Read integer and convert to 16-bit two's complement hex
            try:
                val = int(line)
            except ValueError:
                continue
            
            # Read integer and convert to 16-bit two's complement hex
            val = int(line)
            # 16-bit masking
            val = val & 0xFFFF
            hex_lines.append(f"{val:04X}\n")
            
        hex_file = fw.replace('.txt', '_hex.txt')
        with open(hex_file, 'w') as f:
            f.writelines(hex_lines)
        print(f"Converted {fw} to {hex_file}")

if __name__ == '__main__':
    convert_to_hex('data/weights')

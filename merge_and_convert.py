import markdown
import os

# Read both files
with open('Final_Project_Report.md', 'r', encoding='utf-8') as f1:
    part1 = f1.read()

with open('Code_Explanation_Report.md', 'r', encoding='utf-8') as f2:
    part2 = f2.read()

# Merge them (remove duplicate title from part 2)
part2_cleaned = part2.replace('# BiLSTM-CNN Equalizer: Detailed Code Walkthrough', '## 5. Detailed Code Walkthrough (Line-by-Line)')

merged_md = part1 + '\n\n' + part2_cleaned

# Save merged Markdown
with open('Final_Comprehensive_Project_Report.md', 'w', encoding='utf-8') as f_out:
    f_out.write(merged_md)

# Convert to HTML
html = markdown.markdown(merged_md, extensions=['fenced_code', 'tables'])

final_html = f"""
<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <style>
        body {{
            font-family: Arial, sans-serif;
            line-height: 1.6;
            padding: 40px;
            color: #333;
            max-width: 900px;
            margin: auto;
        }}
        code {{
            background-color: #f4f4f4;
            padding: 2px 4px;
            border-radius: 4px;
            font-family: 'Courier New', Courier, monospace;
        }}
        pre {{
            background-color: #f4f4f4;
            padding: 15px;
            border-radius: 5px;
            white-space: pre-wrap;       /* css-3 */
            white-space: -moz-pre-wrap;  /* Mozilla, since 1999 */
            white-space: -pre-wrap;      /* Opera 4-6 */
            white-space: -o-pre-wrap;    /* Opera 7 */
            word-wrap: break-word;       /* Internet Explorer 5.5+ */
            border: 1px solid #ddd;
        }}
        pre code {{
            background-color: transparent;
            padding: 0;
            border: none;
        }}
        h1, h2, h3 {{
            color: #2c3e50;
        }}
        h1 {{
            text-align: center;
            border-bottom: 2px solid #2c3e50;
            padding-bottom: 10px;
        }}
        h2 {{
            border-bottom: 1px solid #eee;
            padding-bottom: 10px;
            margin-top: 40px;
        }}
        h3 {{
            margin-top: 30px;
        }}
        ul {{
            margin-bottom: 20px;
        }}
        li {{
            margin-bottom: 8px;
        }}
    </style>
</head>
<body>
    {html}
</body>
</html>
"""

with open('Final_Comprehensive_Project_Report.html', 'w', encoding='utf-8') as f:
    f.write(final_html)

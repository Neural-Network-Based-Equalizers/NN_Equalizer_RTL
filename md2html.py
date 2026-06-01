import markdown

with open('Code_Explanation_Report.md', 'r', encoding='utf-8') as f:
    md_text = f.read()

html = markdown.markdown(md_text, extensions=['fenced_code', 'tables'])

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
        }}
        code {{
            background-color: #f4f4f4;
            padding: 2px 4px;
            border-radius: 4px;
            font-family: monospace;
        }}
        pre {{
            background-color: #f4f4f4;
            padding: 15px;
            border-radius: 5px;
            overflow-x: auto;
        }}
        pre code {{
            background-color: transparent;
            padding: 0;
        }}
        h1, h2, h3 {{
            color: #2c3e50;
        }}
        h2 {{
            border-bottom: 1px solid #eee;
            padding-bottom: 10px;
            margin-top: 30px;
        }}
    </style>
</head>
<body>
    {html}
</body>
</html>
"""

with open('Code_Explanation_Report.html', 'w', encoding='utf-8') as f:
    f.write(final_html)

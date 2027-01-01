#!/usr/bin/env python3
"""Writes the tutorials as single web pages with their pictures inside, for the disk image.

Usage: python3 -I Scripts/tutorial.py <folder>. Supports only the Markdown that the tutorials use."""
import base64,html,pathlib,re,sys
docs=pathlib.Path(__file__).resolve().parent.parent/"Documentation"
css='body{font:16px/1.7 -apple-system,"PingFang SC",sans-serif;color:#222;background:#fff;max-width:820px;margin:40px auto;padding:0 24px}h1{font-size:30px}h2{font-size:22px;margin-top:44px}img{max-width:100%;border:1px solid #ddd;border-radius:6px}img.small{width:420px}table{border-collapse:collapse}th,td{border-bottom:1px solid #ddd;padding:7px 16px 7px 0;text-align:left}a{color:#0a66c2}li{margin:4px 0}'
def inline(text):
    def picture(m):
        data=base64.b64encode((docs/m[2]).read_bytes()).decode()
        small=' class="small"' if pathlib.Path(m[2]).stem in("explain","trash") else ""
        return f'<img{small} alt="{m[1]}" src="data:image/png;base64,{data}">'
    text=html.escape(text,quote=False)
    text=re.sub(r"!\[(.*?)\]\((.*?)\)",picture,text)
    text=re.sub(r"\[(.*?)\]\((.*?)\)",r'<a href="\2">\1</a>',text)
    return re.sub(r"\*\*(.+?)\*\*",r"<strong>\1</strong>",text)
def block(text):
    lines=text.split("\n")
    if m:=re.match(r"(#+) (.*)",text):return f"<h{len(m[1])}>{inline(m[2])}</h{len(m[1])}>"
    if re.match(r"\d+\. ",text):return "<ol>"+"".join(f"<li>{inline(x.split('. ',1)[1])}</li>" for x in lines)+"</ol>"
    if text.startswith("- "):return "<ul>"+"".join(f"<li>{inline(x[2:])}</li>" for x in lines)+"</ul>"
    if text.startswith("|"):
        rows=[[c.strip() for c in x.strip("|").split("|")] for x in lines]
        def row(cells,tag):return "<tr>"+"".join(f"<{tag}>{inline(c)}</{tag}>" for c in cells)+"</tr>"
        return "<table>"+row(rows[0],"th")+"".join(row(x,"td") for x in rows[2:])+"</table>"
    return "<p>"+"<br>".join(map(inline,lines))+"</p>"
for name,language in(("使用教程","zh-Hans"),("Tutorial","en")):
    text=(docs/f"{name}.md").read_text(encoding="utf-8").strip()
    title=text.split("\n")[0].lstrip("# ")
    body="\n".join(block(x) for x in re.split(r"\n\s*\n",text))
    page=f'<!DOCTYPE html>\n<html lang="{language}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>{title}</title><style>{css}</style></head><body>\n{body}\n</body></html>\n'
    (pathlib.Path(sys.argv[1])/f"{name}.html").write_text(page,encoding="utf-8")

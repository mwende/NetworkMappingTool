#!/usr/bin/env python3
"""
Erzeugt aus "Invoke-DriveMapping.ps1 – Dokumentation.md" eine eigenständige HTML-Datei
und daraus mit Google Chrome (headless) ein PDF.

    python3 docs/build-docs.py

Ausgabe: docs/DriveMapping-Dokumentation.html und docs/DriveMapping-Dokumentation.pdf
Benötigt nur Python 3 und Google Chrome; keine weiteren Pakete.
Unterstützt die Markdown-Teile, die die Doku nutzt: Überschriften, Absätze, Listen,
Tabellen, Code (inline und Block), fett, Links. Der Mermaid-Block wird durch flowchart.svg ersetzt.
"""
import html, re, subprocess, sys
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "Invoke-DriveMapping.ps1 – Dokumentation.md"
OUT_HTML = ROOT / "docs" / "DriveMapping-Dokumentation.html"
OUT_PDF = ROOT / "docs" / "DriveMapping-Dokumentation.pdf"
FLOWCHART = ROOT / "docs" / "flowchart.svg"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


def slug(text):
    s = re.sub(r"[^\w\s-]", "", text.lower(), flags=re.U).strip()
    return re.sub(r"\s+", "-", s)


def inline(text):
    # Code zuerst herausnehmen, damit * und [ darin nicht umgewandelt werden
    codes = []
    def keep(m):
        codes.append(m.group(1))
        return f"\x00{len(codes) - 1}\x00"
    text = re.sub(r"`([^`]+)`", keep, text)
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', text)
    text = text.replace("&amp;#91;", "[")
    return re.sub(r"\x00(\d+)\x00", lambda m: f"<code>{html.escape(codes[int(m.group(1))])}</code>", text)


def table(lines):
    rows = [[c.strip() for c in l.strip().strip("|").split("|")] for l in lines]
    head, body = rows[0], rows[2:]
    out = ["<table>", "<thead><tr>" + "".join(f"<th>{inline(c)}</th>" for c in head) + "</tr></thead>", "<tbody>"]
    out += ["<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>" for r in body]
    return "\n".join(out + ["</tbody>", "</table>"])


def convert(md):
    lines = md.splitlines()
    out, toc, i = [], [], 0
    title = byline = None
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
            continue
        if line.startswith("```"):
            lang = line[3:].strip()
            block = []
            i += 1
            while not lines[i].startswith("```"):
                block.append(lines[i])
                i += 1
            i += 1
            if lang == "mermaid":
                out.append('<figure class="flow">' + FLOWCHART.read_text(encoding="utf-8")
                           + "<figcaption>Ablauf je Laufwerk in Invoke-DriveMapping.ps1</figcaption></figure>")
            else:
                out.append(f"<pre><code>{html.escape(chr(10).join(block))}</code></pre>")
            continue
        m = re.match(r"(#{1,3}) (.+)", line)
        if m:
            level, text = len(m.group(1)), m.group(2).strip()
            if level == 1:
                title = text
            else:
                sid = slug(text)
                toc.append((level, text, sid))
                out.append(f'<h{level} id="{sid}">{inline(text)}</h{level}>')
            i += 1
            continue
        if line.startswith("|"):
            block = []
            while i < len(lines) and lines[i].startswith("|"):
                block.append(lines[i])
                i += 1
            out.append(table(block))
            continue
        if re.match(r"\s*([-*]|\d+\.) ", line):
            ordered = bool(re.match(r"\s*\d+\. ", line))
            tag = "ol" if ordered else "ul"
            items = []
            while i < len(lines) and re.match(r"\s*([-*]|\d+\.) ", lines[i]):
                items.append(re.sub(r"\s*([-*]|\d+\.) ", "", lines[i], count=1))
                i += 1
            out.append(f"<{tag}>" + "".join(f"<li>{inline(t)}</li>" for t in items) + f"</{tag}>")
            continue
        para = []
        while i < len(lines) and lines[i].strip() and not re.match(r"(#|\||```|\s*([-*]|\d+\.) )", lines[i]):
            para.append(lines[i].strip())
            i += 1
        text = " ".join(para)
        if byline is None and title and not out:
            byline = text
        else:
            out.append(f"<p>{inline(text)}</p>")
    return title, byline, toc, "\n".join(out)


CSS = """
:root { --blue: #4160AA; --text: #1b1d22; --muted: #5d6370; --line: #dde0e6; --soft: #f3f5f8; }
* { box-sizing: border-box; }
html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body { margin: 0; color: var(--text); background: #fff;
       font: 15px/1.6 -apple-system, "Segoe UI", system-ui, sans-serif; }
.page { max-width: 880px; margin: 0 auto; padding: 48px 40px 32px; }
header.doc { border-bottom: 3px solid var(--blue); padding-bottom: 18px; margin-bottom: 28px; }
header.doc .kicker { color: var(--blue); font-weight: 600; font-size: 13px; letter-spacing: .06em; text-transform: uppercase; margin: 0 0 6px; }
header.doc h1 { font-size: 32px; line-height: 1.2; margin: 0 0 8px; letter-spacing: -.01em; }
header.doc .meta { color: var(--muted); font-size: 14px; margin: 0; }
nav.toc { background: var(--soft); border-radius: 8px; padding: 16px 22px; margin: 0 0 32px; }
nav.toc h2 { font-size: 13px; text-transform: uppercase; letter-spacing: .06em; color: var(--muted); margin: 0 0 8px; border: 0; padding: 0; }
nav.toc ol { margin: 0; padding-left: 20px; columns: 2; column-gap: 32px; }
nav.toc li { margin: 2px 0; break-inside: avoid; }
nav.toc ul { list-style: none; padding-left: 12px; margin: 0; font-size: 14px; color: var(--muted); }
nav.toc a { color: var(--text); text-decoration: none; }
h2 { font-size: 22px; margin: 40px 0 12px; padding-bottom: 6px; border-bottom: 1px solid var(--line); break-after: avoid; }
h3 { font-size: 17px; margin: 28px 0 8px; color: var(--blue); break-after: avoid; }
p { margin: 0 0 12px; }
ul, ol { margin: 0 0 14px; padding-left: 22px; }
li { margin: 3px 0; }
a { color: var(--blue); }
code { font: 12.5px/1.4 ui-monospace, Consolas, monospace; background: var(--soft); border-radius: 4px; padding: 1px 4px; overflow-wrap: anywhere; }
pre { background: var(--soft); border-radius: 6px; padding: 12px 14px; overflow-x: auto; }
pre code { background: none; padding: 0; }
table { width: 100%; border-collapse: collapse; margin: 8px 0 18px; font-size: 13.5px; break-inside: auto; }
thead { display: table-header-group; }
tr { break-inside: avoid; }
th { text-align: left; background: var(--soft); font-weight: 600; }
th, td { border: 1px solid var(--line); padding: 6px 9px; vertical-align: top; }
figure.flow { margin: 12px 0 18px; break-inside: avoid; }
figure.flow svg { width: 100%; height: auto; display: block; }
figcaption { color: var(--muted); font-size: 13px; text-align: center; margin-top: 6px; }
footer.doc { border-top: 1px solid var(--line); margin-top: 40px; padding-top: 12px; color: var(--muted); font-size: 13px; display: flex; justify-content: space-between; }
@page { size: A4; margin: 18mm 16mm 18mm 16mm;
        @bottom-left { content: "Invoke-DriveMapping.ps1 – Dokumentation"; font: 9pt sans-serif; color: #5d6370; }
        @bottom-right { content: "Seite " counter(page) " von " counter(pages); font: 9pt sans-serif; color: #5d6370; } }
@media print {
  body { font-size: 10.5pt; }
  .page { max-width: none; padding: 0; }
  header.doc h1 { font-size: 24pt; }
  h2 { font-size: 15pt; margin-top: 22pt; }
  h3 { font-size: 12pt; }
  table { font-size: 9pt; }
  code { font-size: 8.5pt; }
  a { color: inherit; text-decoration: none; }
}
"""


def main():
    title, byline, toc, body = convert(SRC.read_text(encoding="utf-8"))
    byline = (byline or "").replace("@", "")
    # Unterabschnitte als eigene Liste im Hauptpunkt, damit die Nummerierung stimmt
    toc_items = []
    for level, text, sid in toc:
        link = f'<a href="#{sid}">{inline(text)}</a>'
        if level == 2:
            toc_items.append([link, []])
        elif toc_items:
            toc_items[-1][1].append(link)
    toc_items = [f"<li>{l}" + (f'<ul>{"".join(f"<li>{s}</li>" for s in subs)}</ul>' if subs else "") + "</li>"
                 for l, subs in toc_items]
    page = f"""<!DOCTYPE html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<style>{CSS}</style>
</head>
<body>
<div class="page">
<header class="doc">
  <p class="kicker">NetworkMappingTool</p>
  <h1>{inline(title)}</h1>
  <p class="meta">{inline(byline)}</p>
</header>
<nav class="toc"><h2>Inhalt</h2><ol>{''.join(toc_items)}</ol></nav>
<main>
{body}
</main>
<footer class="doc"><span>Powered by WENDE.IT · Marco Wende</span><span>github.com/mwende/NetworkMappingTool · erzeugt {date.today():%d.%m.%Y}</span></footer>
</div>
</body>
</html>
"""
    OUT_HTML.write_text(page, encoding="utf-8")
    print(f"HTML: {OUT_HTML}")
    if "--no-pdf" in sys.argv:
        return
    subprocess.run([CHROME, "--headless", "--disable-gpu", "--no-pdf-header-footer",
                    f"--print-to-pdf={OUT_PDF}", OUT_HTML.as_uri()],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print(f"PDF:  {OUT_PDF}")


if __name__ == "__main__":
    main()

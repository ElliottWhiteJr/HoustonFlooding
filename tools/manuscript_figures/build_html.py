#!/usr/bin/env python3
"""Manuscript-format HTML of the tables and figures written by make_figures.R.

    python3 tools/manuscript_figures/build_html.py [figures_dir]

figures_dir defaults to analysis/manuscript_figures. Writes results.html there, with the PNGs embedded so the
page is a single file. node tools/manuscript_figures/to_pdf.js turns it (and methods.html) into PDF.
"""
import base64, csv, html, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
D = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "analysis", "manuscript_figures")
meta = json.load(open(os.path.join(D, "tables_meta.json")))
caps = {}
for line in open(os.path.join(D, "figure_captions.txt"), encoding="utf-8"):
    f, c = line.rstrip("\n").split("\t", 1)
    caps[f.replace(".png", "")[:5]] = (f, c)

def esc(s): return html.escape(str(s))

def label_split(text):
    """'Figure 4. Rest' -> ('Figure 4.', 'Rest')"""
    k = text.find(". ")
    return (text[:k + 1], text[k + 2:]) if 0 < k < 12 else ("", text)

NUM = set("0123456789.,-+$()%[]; /\u00b1\u2192")
WORDS = ("p < ", "p = ", " of ")
def numeric(v):
    s = v
    for w in WORDS: s = s.replace(w, "")
    return (v == "-" or (s != "" and all(ch in NUM for ch in s) and any(ch.isdigit() for ch in s)))

def table(key):
    m = meta["tables"][key]
    rows = list(csv.reader(open(os.path.join(D, key + ".csv"), encoding="utf-8")))
    head, body = rows[0], rows[1:]
    lab, rest = label_split(m["title"])
    b = m.get("bold") or []; bold = set(b if isinstance(b, list) else [b])
    out = [f'<figure class="tab" id="{key}"><figcaption><b>{esc(lab)}</b> {esc(rest)}</figcaption><table>']
    out.append("<thead><tr>" + "".join(f"<th>{esc(h)}</th>" for h in head) + "</tr></thead><tbody>")
    for i, r in enumerate(body, 1):
        last = r[0].lower().startswith("average")
        cls = ' class="avg"' if last else ""
        tds = []
        for j, v in enumerate(r):
            c = "num" if j > 0 and numeric(v) else ""
            inner = f"<b>{esc(v)}</b>" if (j == 0 and i in bold) else esc(v)
            tds.append(f'<td class="{c}">{inner}</td>' if c else f"<td>{inner}</td>")
        out.append(f"<tr{cls}>" + "".join(tds) + "</tr>")
    out.append("</tbody></table>")
    if m.get("note"):
        out.append(f'<p class="note">{esc(m["note"])}</p>')
    out.append("</figure>")
    return "\n".join(out)

def figure(key):
    f, c = caps[key]
    b64 = base64.b64encode(open(os.path.join(D, f), "rb").read()).decode()
    lab, rest = label_split(c)
    wide = "" if key in ("fig02", "fig03") else " wide"
    return (f'<figure class="fig{wide}" id="{key}"><img src="data:image/png;base64,{b64}" alt="{esc(lab)}">'
            f"<figcaption><b>{esc(lab)}</b> {esc(rest)}</figcaption></figure>")

def block(k): return table(k) if k.startswith("table") else figure(k)

CSS = """
:root { --ink:#111; --rule:#000; --muted:#444; --paper:#fff; }
* { box-sizing:border-box; }
body { margin:0; background:#e9e9e6; color:var(--ink); font:11pt/1.45 "Times New Roman", Times, "Liberation Serif", serif; }
main { max-width:8.5in; margin:24px auto; background:var(--paper); padding:0.9in 0.85in; box-shadow:0 1px 6px rgba(0,0,0,.15); }
h1 { font-size:15pt; text-align:center; margin:0 0 4px; }
.sub { text-align:center; color:var(--muted); margin:0 0 22px; font-size:10pt; }
h2 { font-size:12.5pt; margin:30px 0 10px; border-bottom:1px solid #999; padding-bottom:3px; }
nav { font-size:9.5pt; columns:2; margin:0 0 10px; }
nav a { color:#0b4f8a; text-decoration:none; display:block; }
figure { margin:22px 0 26px; }
figure.fig { text-align:center; break-inside:avoid; }
figure.fig img { max-width:100%; height:auto; }
figure.fig:not(.wide) img { max-width:82%; }
figure.fig figcaption { text-align:justify; font-size:10pt; margin-top:6px; }
figure.tab figcaption { font-size:10pt; margin-bottom:6px; text-align:left; }
table { border-collapse:collapse; width:100%; font-size:9pt; line-height:1.3; }
thead th { border-top:1.5px solid var(--rule); border-bottom:1px solid var(--rule); font-weight:bold; text-align:left; padding:4px 6px; vertical-align:bottom; }
tbody td { padding:3px 6px; vertical-align:top; }
tbody tr:last-child td { border-bottom:1.5px solid var(--rule); }
tr.avg td { border-top:1px solid var(--rule); font-style:italic; }
td.num { text-align:right; font-variant-numeric:tabular-nums; white-space:nowrap; }
.note { font-size:8.5pt; font-style:italic; margin:4px 0 0; }
@media (max-width:700px) { main { padding:24px 16px; margin:0; } table { font-size:8pt; } figure.tab { overflow-x:auto; } nav { columns:1; } }
@media print {
  @page { size:letter; margin:0.75in 0.7in; }
  body { background:none; } main { box-shadow:none; margin:0; padding:0; max-width:none; }
  nav { display:none; } h2 { break-after:avoid; } figure.tab { break-inside:auto; } thead { display:table-header-group; }
  tr { break-inside:avoid; } figure.tab figcaption { break-after:avoid; }
}
"""

def nav_items(keys):
    out = []
    for k in keys:
        t = meta["tables"][k]["title"] if k.startswith("table") else caps[k][1]
        lab, rest = label_split(t)
        out.append(f'<a href="#{k}">{esc(lab)} {esc(rest.split(". ")[0][:70])}</a>')
    return "".join(out)

o = meta["order"]
page = f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>HCFCD Restoration Results</title>
<style>{CSS}</style></head><body><main>
<h1>Upstream wetland restoration across the HCFCD watersheds</h1>
<p class="sub">Tables and figures: runoff model (Part 1), community-scale analysis (Part 2){', downstream cascade (Part 3)' if o.get('part3') else ''}</p>
<nav>{nav_items(o['part1'] + o['part2'] + list(o.get('part3') or []))}</nav>
<h2>Part 1. Runoff model</h2>
{''.join(block(k) for k in o['part1'])}
<h2>Part 2. Community scale</h2>
{''.join(block(k) for k in o['part2'])}
{('<h2>Part 3. Downstream cascade</h2>' + ''.join(block(k) for k in o['part3'])) if o.get('part3') else ''}
</main></body></html>"""
out = os.path.join(D, "results.html")
open(out, "w", encoding="utf-8").write(page)
print("wrote", out, f"({os.path.getsize(out) / 1e6:.1f} MB)")

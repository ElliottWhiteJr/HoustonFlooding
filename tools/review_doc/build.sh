#!/bin/bash
# build.sh <file.md> [outdir] [title]
# Markdown review document -> styled HTML (<name>.html) and PDF (<name>.pdf), written next to the input by default.
# Status cells written as **Addressed ...**, **Partly ...**, **Gap ...** or **Confirmed ...**, and bare "Text" cells,
# become coloured badges. Images with relative paths (resolved from the Markdown file's folder) are embedded,
# so the HTML is self-contained. Needs pandoc, python3 and node with playwright (pre-installed in cloud sessions).
set -euo pipefail
MD=$(realpath "$1"); OUT=$(realpath "${2:-$(dirname "$MD")}"); NAME=$(basename "$MD" .md)
TITLE=${3:-"Reviewer Feedback Review"}; D=$(cd "$(dirname "$0")" && pwd); TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
HTML="$OUT/$NAME.html"; PDF="$OUT/$NAME.pdf"
pandoc "$MD" -f gfm -t html5 -o "$TMP/body.html"
python3 -I - "$TMP/body.html" "$D/style.css" "$HTML" "$TITLE" "$(dirname "$MD")" <<'PY'
import sys, re, html, base64, mimetypes, os
body = open(sys.argv[1]).read(); css = open(sys.argv[2]).read(); title = html.escape(sys.argv[4])
def embed(m):
    src = m.group(2)
    if re.match(r"(?i)(data:|https?:)", src): return m.group(0)
    f = os.path.join(sys.argv[5], html.unescape(src))
    if not os.path.isfile(f): sys.exit(f"image not found: {f}")
    t = mimetypes.guess_type(f)[0] or "application/octet-stream"
    return m.group(1) + "data:" + t + ";base64," + base64.b64encode(open(f, "rb").read()).decode() + m.group(3)
body = re.sub(r'(<img\b[^>]*?\bsrc=")([^"]+)(")', embed, body)
cls = {'Addressed': 's-add', 'Partly': 's-part', 'Gap': 's-gap', 'Text': 's-text', 'Confirmed': 's-gap'}
def badge(m):
    t = m.group(1); k = next((v for a, v in cls.items() if t.startswith(a)), 's-text')
    return f'<span class="status {k}">{t}</span>'
body = re.sub(r'<td><strong>((?:Addressed|Partly|Gap|Confirmed)[^<]*)</strong>', lambda m: '<td>' + badge(m), body)
body = re.sub(r'<td>(Text)</td>', lambda m: '<td>' + badge(m) + '</td>', body)
open(sys.argv[3], 'w').write(f'<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" '
    f'content="width=device-width, initial-scale=1"><title>{title}</title><style>{css}</style></head><body><main>{body}</main></body></html>')
PY
HTML="$HTML" PDF="$PDF" node -e "
const {chromium}=require('playwright');(async()=>{const b=await chromium.launch();const p=await b.newPage();
await p.goto('file://'+process.env.HTML);await p.emulateMedia({media:'print'});
await p.pdf({path:process.env.PDF,printBackground:true,preferCSSPageSize:true});await b.close();})()"
echo "wrote $HTML and $PDF"

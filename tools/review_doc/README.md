# Review document builder

Turns a Markdown review document (for example the point-by-point response to reviewer comments kept in the
gitignored `manuscript/` folder) into a styled HTML page and a Letter-size PDF.

```bash
tools/review_doc/build.sh manuscript/review_vs_reviewer_feedback.md
```

Optional arguments: an output folder (default: next to the input) and a page title. Output files take the input's
name (`review_vs_reviewer_feedback.html` / `.pdf`).

Status cells in tables are turned into coloured badges when they start with **Addressed**, **Partly**, **Gap** or
**Confirmed** (written in bold), or are the bare word `Text`. A literal `|` inside a table cell must be escaped as `\|`.

Images: write `<figure><img src="relative/path.png"><figcaption>...</figcaption></figure>` (raw HTML) or a Markdown
image. Relative paths are resolved from the Markdown file's folder and embedded as data URIs, so the HTML is
self-contained. A missing image stops the build.

Requirements: `pandoc`, `python3`, and `node` with `playwright` (pre-installed in Claude Code cloud sessions).
The review document itself is manuscript material: keep it in `manuscript/`, never commit it.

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

Requirements: `pandoc`, `python3`, and `node` with `playwright` (pre-installed in Claude Code cloud sessions).
The review document itself is manuscript material: keep it in `manuscript/`, never commit it.

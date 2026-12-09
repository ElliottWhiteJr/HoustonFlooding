# Manuscript-style tables and figures

`make_figures.R` lays out the HCFCD-watershed results the same way as the submitted manuscript's tables and figures
(Tables 1-2, Figures 2-8). It adds matching community-scale ones (Tables 3-5, Figures 9-13), robustness tables (Tables 6-10) and, when cascade runs
are given, Part 3 "Downstream cascade" (Figures 14-16, Table 11).

    Rscript tools/manuscript_figures/make_figures.R [results_dir] [cascade_core_dir [cascade_upstream_dir]]

The default `results_dir` is `analysis/results_hcfcd_watershed_pfds_zonal_undev`. It must come from a real run with `socio: true`,
which writes the `15_`-`18_` exports and `14_socio_*`. Output goes to `analysis/manuscript_figures/`, which is gitignored:
PNGs, table CSVs, `figure_captions.txt` and `wetland_hcfcd_tables_figures.docx`.
Required R packages: sf, terra, officer, flextable.

Part 3: `cascade_core_dir` is a `zone_level = huc12` run of the study area (it must have `23_`/`24_` exports, and `25_` for the
wetland CN range columns of Table 11, which show a dash otherwise); `cascade_upstream_dir` is the optional `hcfcd_upstream` run.
The script calls `tools/cascade_figures/make_cascade_figures.R` and copies figures C2, C7 and C5 as Figures 14-16. Table 11 picks,
in each HCFCD watershed (`group`), the receiving unit with the largest outlet volume increase, and keeps the top six, so it
does not depend on Houston unit names. Without cascade arguments, Part 3 is skipped.

## HTML, PDF and methods infographic

    python3 tools/manuscript_figures/build_html.py       # results.html (images embedded), uses tables_meta.json from make_figures.R
    cp tools/manuscript_figures/methods.html analysis/manuscript_figures/
    node tools/manuscript_figures/to_pdf.js              # results.pdf (Letter), methods.pdf (17 x 11 in) and methods.png

`methods.html` is a one-page infographic of the method. Its numbers (watershed count, pixels, depths, residents,
criteria passed, cascade panel) are written in by hand from the HCFCD watershed pfds_zonal run, so update them after a new run. It must stay one page: check `pdfinfo methods.pdf` shows Pages: 1.

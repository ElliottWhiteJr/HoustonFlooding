# Manuscript-style tables and figures

`make_figures.R` lays out the HCFCD-watershed results the same way as the submitted manuscript's tables and figures
(Tables 1-2, Figures 2-8). It adds matching community-scale ones: Tables 3-5 and Figures 9-13.

    Rscript tools/manuscript_figures/make_figures.R [results_dir]

The default `results_dir` is `analysis/results_hcfcd_watershed_pfds_zonal`. It must come from a real run with `socio: true`,
which writes the `15_`-`18_` exports and `14_socio_*`. Output goes to `analysis/manuscript_figures/`, which is gitignored:
PNGs, table CSVs, `figure_captions.txt` and `wetland_hcfcd_tables_figures.docx`.
Required R packages: sf, terra, officer, flextable.

## HTML, PDF and methods infographic

    python3 tools/manuscript_figures/build_html.py       # results.html (images embedded), uses tables_meta.json from make_figures.R
    cp tools/manuscript_figures/methods.html analysis/manuscript_figures/
    node tools/manuscript_figures/to_pdf.js              # results.pdf (Letter), methods.pdf (17 x 11 in) and methods.png

`methods.html` is a one-page infographic of the method. Its numbers (watershed count, pixels, depths, residents,
criteria passed) are written in by hand from the HCFCD watershed pfds_zonal run, so update them after a new run.

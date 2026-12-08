# Manuscript-style tables and figures

`make_figures.R` lays out the HCFCD-watershed results the same way as the submitted manuscript's tables and figures
(Tables 1-2, Figures 2-8). It adds matching community-scale ones: Tables 3-5 and Figures 9-13.

    Rscript tools/manuscript_figures/make_figures.R [results_dir]

The default `results_dir` is `analysis/results_hcfcd_watershed_pfds_zonal`. It must come from a real run with `socio: true`,
which writes the `15_`-`18_` exports and `14_socio_*`. Output goes to `analysis/manuscript_figures/`, which is gitignored:
PNGs, table CSVs, `figure_captions.txt` and `wetland_hcfcd_tables_figures.docx`.
Required R packages: sf, terra, officer, flextable.

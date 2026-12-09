# Summary pages

Standalone HTML pages that summarised the notebook's real-data results for co-authors as of 2026-12-08.

**Frozen snapshot.** They describe the earlier full-restoration (WRS_full) runs and read the archived result folders in
`analysis/archive_superseded/` (gitignored), not the current runs; each page carries a "superseded" banner. Current results
are in the manuscript figure set (`tools/manuscript_figures/`) and the cascade figures (`tools/cascade_figures/`). The
scripts are kept so the snapshot can be rebuilt; they are not updated for the current runs.

| Script | Page | Reads |
|---|---|---|
| `build_summary.py` | `wetland_robustness_summary.html`: the runoff model across the four runs | archived `results` (paper15), `results_hcfcd`, `results_hcfcd_watershed_pfds`, `results_hcfcd_watershed_pfds_zonal`, and `analysis/wetland_robustness_paper15.html` (1-ft table) |
| `build_socio.py` | `wetland_community_impacts.html`: the community-scale analysis | `results_hcfcd_watershed_pfds_zonal` and `results_hcfcd` (both run with `socio=true`) |
| `build_combined.py` | `wetland_restoration_combined_summary.html`: both, in three parts | the two pages above (run them first) |

Order: run the three scripts in the order above (all paths, including `wetland_robustness_paper15.html`, are under
`analysis/archive_superseded/`). Pages are written to
`analysis/summary_pages/` (gitignored, like all rendered HTML). `style.css` holds the shared styling.

The numbers are read from the result files, but the narrative sentences (headline, notes, "what this means")
describe the results as of December 2026. Check them against the numbers after any re-run.

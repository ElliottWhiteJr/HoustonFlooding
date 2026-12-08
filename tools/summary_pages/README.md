# Summary pages

Standalone HTML pages that summarise the notebook's real-data results for co-authors.

| Script | Page | Reads |
|---|---|---|
| `build_summary.py` | `wetland_robustness_summary.html`: the runoff model across the four runs | `analysis/results`, `results_hcfcd`, `results_hcfcd_watershed_pfds`, `results_hcfcd_watershed_pfds_zonal`, and `analysis/wetland_robustness_paper15.html` (1-ft table) |
| `build_socio.py` | `wetland_community_impacts.html`: the community-scale analysis | `results_hcfcd_watershed_pfds_zonal` and `results_hcfcd` (both run with `socio=true`) |
| `build_combined.py` | `wetland_restoration_combined_summary.html`: both, in three parts | the two pages above (run them first) |

Order: produce the results with `run.R` (see `CLAUDE.md` for the four real-run commands), copy each run's report to
`analysis/wetland_robustness_<run>.html`, then run the three scripts in the order above. Pages are written to
`analysis/summary_pages/` (gitignored, like all rendered HTML). `style.css` holds the shared styling.

The numbers are read from the result files, but the narrative sentences (headline, notes, "what this means")
describe the results as of December 2026. Check them against the numbers after any re-run.

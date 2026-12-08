# Wetland restoration and runoff retention: robustness analyses

Robustness analyses for a study of how upstream wetland restoration changes modelled runoff retention
in the Houston area (Northeast Houston and Baytown, and county-wide across the Harris County Flood
Control District watersheds). The model reproduces the runoff-retention core of the InVEST Urban
Flood Risk Mitigation model (SCS curve number) and adds scenario, uncertainty and prioritisation
analyses on top of it.

Everything is in one R Markdown notebook, `analysis/wetland_robustness.Rmd`, which downloads its own
public inputs, runs the analyses, draws the figures and checks results against pre-specified
robustness criteria.

## Quick start

```sh
Rscript run.R                                   # synthetic self-test, no downloads (about 10 s)
Rscript run.R mode=real study=hcfcd             # all HCFCD watersheds, HUC12s as units
Rscript run.R mode=real study=paper15           # the original 15 HUC12 subwatersheds
```

Run from the repository root. In RStudio, open the notebook and use **Knit ▸ Knit with Parameters…**.
Do not run the `.Rmd` with `Rscript` directly (R reads its header as code and fails with
`Error in -title`).

Requirements: R ≥ 4.1 with `rmarkdown`, `knitr`, `jsonlite`; for real runs also `terra`, `sf`, `httr`.
The model and analyses use base R only. Peak memory at county scale is about 1.5 GB.

## Before a real run

1. `analysis/cn_table.csv` (columns `lucode,name,cn_a,cn_b,cn_c,cn_d`) holds the curve numbers supplied
   by the authors. Every land-cover class present in the study area needs a row; open water (21) does not.
   Wetlands have CN = 1, so curve numbers are clamped to [1, 98], not [30, 98]. `analysis/ccap_classes.csv` lists all C-CAP
   codes and how the pipeline treats each.
2. `restored_class` (default 15, palustrine emergent wetland) is the class given to restored pixels; any of 13-18 gives the same result because all wetland classes have CN = 1.

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `mode` | `selftest` | `selftest` (synthetic) or `real` (download inputs) |
| `study` | `paper15` | `paper15` (15 HUC12s) or `hcfcd` (all HCFCD watersheds) |
| `zone_level` | `huc12` | `hcfcd` only: `huc12` (HUC12s grouped by watershed) or `watershed` |
| `huc12_clip` | `true` | `hcfcd` + `huc12`: clip HUC12s to the HCFCD footprint |
| `min_overlap_km2` | `2` | drop HUC12 boundary slivers smaller than this |
| `cn_table` | `cn_table.csv` | curve-number table |
| `restored_class` | `15` | C-CAP class for restored wetlands |
| `rain` | `paper` | `paper` (1-h design depths), `pfds` (NOAA Atlas 14 at one point, adds 24-h storms) or `pfds_zonal` (NOAA Atlas 14 depths for every zone) |
| `draws`, `cn_rel` | `1000`, `0.10` | Monte Carlo draws and ± relative curve-number uncertainty (non-wetland classes) |
| `wet_unc_max` | `1.0` | wetland CN uncertainty: each wetland class moves a fraction f ~ U(0, `wet_unc_max`) of the way to the anchor class CN (0 = off) |
| `wet_cn_anchor` | `8` | C-CAP class whose CNs bound the wetland range (8 = grassland/herbaceous, as left behind by many flood buyouts) |
| `huc12_codes` | `""` | `paper15`: CSV `paper_name,huc12` to select subwatersheds by code |
| `hcfcd_file`, `wetpot_file` | `""` | local files if the county GIS or NOAA downloads fail |
| `main_scenario` | `"WRS_full"` | scenario behind OR-BR, Monte Carlo, OAT, socio and the manuscript exports: `WRS_full` (all potential land, upper bound) or `WRS_undeveloped` (undeveloped land only) |
| `socio` | `false` | real mode: add the community-scale analysis (block-group retention gain linked to CDC SVI, ACS, NFIP claims and HCFCD buyout lots) |

## Data sources (downloaded and cached under `analysis/data/`)

USGS Watershed Boundary Dataset (HUC12); Harris County Flood Control District watershed layer (Harris
County GIS); NOAA C-CAP 30 m regional land cover (1996, 2021) and wetland potential layer; USDA-NRCS
SSURGO hydrologic soil groups via Soil Data Access; NOAA Atlas 14 precipitation frequency (PFDS). With `socio=true`: Census TIGER 2022 block groups and ACS
2018-2022 summary-file tables (B01003, B03002, B19013, B25003), CDC/ATSDR SVI 2022 (Texas ranking), FEMA
OpenFEMA NFIP claims, and HCAD parcels owned by the Harris County Flood Control District (lots as a buyout proxy).
The first real run downloads several hundred MB and queries SSURGO tile by tile, so it is slow; later
runs use the cache. The exact file versions used are recorded in each report's provenance section.

## Outputs

`analysis/results/` (real runs) or `analysis/results_SYNTHETIC_selftest/` (self-test): CSV tables for
scenarios, transition decomposition, 1996–2021 hindcast, sensitivity, Monte Carlo, OR–BR robustness,
response curve, watershed-level results and criteria, per-zone PFDS depths (`pfds_zonal`), land-cover transitions across all C-CAP releases with an alluvial diagram (PNG and SVG), community-scale tables `14_socio_*` (`socio=true`), plus `08_summary.json` and `00_RUN_INFO.json`
(records mode, study and zone names, so synthetic output cannot be mistaken for real results).

## Testing

```sh
Rscript run.R                         # notebook knits in self-test mode
Rscript tests/run_all_chunks.R        # every chunk runs even when chunk options are ignored
Rscript tests/run_all_chunks.R scale  # same, with a county-sized number of zones
```

## Repository layout

```
run.R                         command-line renderer
analysis/wetland_robustness.Rmd  the analysis (single source of truth)
analysis/cn_table.csv         curve numbers (to be filled in)
analysis/ccap_classes.csv     C-CAP class codes and their role in the pipeline
tests/run_all_chunks.R        chunk-by-chunk test
legacy/                       earlier standalone R and Python versions (not maintained)
```

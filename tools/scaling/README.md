# Scaling to other regions

`analysis/wetland_robustness.Rmd` runs on any set of US counties with `study = "region"` and
`region = "regions/<id>.json"`. The region file lists the counties (5-digit FIPS) and options:

| field | meaning |
|---|---|
| `id`, `name` | cache prefix (`region_<id>_*`) and display name |
| `counties` | 5-digit county FIPS codes |
| `unit_rule`, `min_share` | `"majority"`: keep a HUC12 whole if at least `min_share` of it lies in the counties; `"clip"`: cut at the boundary |
| `svi_state` | CDC SVI state ranking used by the community section |
| `lot_counties` | counties with parcel data for the buyout-lot proxy (only Harris, 48201, so far) |

Units are WBD HUC12s grouped by HUC10; `zone_level = "watershed"` uses the HUC10s themselves.
Land cover is C-CAP, so only coastal regions are supported for now.

## Comparing with an earlier run

```bash
Rscript tools/scaling/compare_overlap.R analysis/<region_results> analysis/<reference_results> [out_dir]
```

Matches HUC12s by code (from `23_cascade_zones.csv`) and writes `overlap_units.csv` and
`overlap_summary.csv` (default `analysis/scaling_compare/`, gitignored).

## Summary table across regions

```bash
Rscript tools/scaling/compare_regions.R [out_dir] [storm]
```

Reads every `analysis/regions/*.json`, uses `results_<id>_watershed_pfds_zonal_undev` (HUC10 units) and, for the
cascade rows, `results_<id>_huc12_pfds_zonal_undev`; regions without a finished watershed run are skipped. Writes
`regions_summary.csv` and `regions_summary.md` (default `analysis/scaling_compare/`, storm `1h_100yr`).

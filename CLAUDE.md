# CLAUDE.md: project brief for Claude Code

## What this project is
Robustness analyses for a manuscript on upstream wetland restoration and modelled
runoff retention in Houston. The original study used the InVEST Urban Flood Risk Mitigation (UFRM)
model on 15 HUC12 subwatersheds draining to Northeast Houston and Baytown, comparing present land
cover (BAU) with a wetland restoration scenario (WRS = C-CAP wetland-potential classes 5–9 converted
to wetland), under 1-, 100- and 500-year 1-h design storms, and an Opportunity-for-Restoration (OR)
vs Benefit-of-Restoration (BR) prioritisation framework. This repo re-implements the UFRM runoff core
and adds scenario, uncertainty and prioritisation-robustness analyses, now also at county scale (all
HCFCD watersheds).

## Manuscript (local only)
The submitted manuscript is kept in `manuscript/` (gitignored: `*.docx`, and the folder is listed in
`.gitignore`). `manuscript/NOTES.md` lists the reported methods and numbers to reproduce. The GitHub repo
is public: never commit manuscript text or files. If `manuscript/` is missing, ask the authors for the file.

## Single source of truth
`analysis/wetland_robustness.Rmd` is the only maintained code. Edit it directly. The files in
`legacy/` are frozen earlier versions (standalone R and Python); do not update them unless asked, and
never treat them as authoritative. (The notebook was originally assembled from the legacy R scripts by
a generator script that is not part of this repo.)

## Model (do not change without discussion)
Per pixel: S = 25400/CN − 254 (mm); Ia = λS with λ = 0.2; Q = (P − Ia)² / (P + (1−λ)S) if P > Ia else 0;
retention R = 1 − Q/P. Pixels do not interact, so all results are computed from count tables
[zone × land cover × soil]; this is exact and makes Monte Carlo cheap. Validation: CN = 95 reproduces
the manuscript's Figure 4 minimum retention values (0.267, 0.110, 0.087). Curve numbers are clamped to
[1, 98] in `make_lut()` (lower bound lowered from 30 because the authors' table gives wetlands CN = 1,
which also reproduces Figure 4's maximum retention 1.000).

Uncertainty: non-wetland classes get a multiplicative ±`cn_rel` draw. Wetland classes 13–18 and restored
wetlands (100) instead move a fraction f ~ U(0, `wet_unc_max`) of the way from their CN to the CN of
`wet_cn_anchor` (default 8, grassland) on the same soil group (`wetland_cn()`), drawn independently per
class. One-at-a-time variants with `family = "wetland_cn"` (25/50/100% for all wetlands; 50/100% for
restored only) are reported separately and are NOT part of the pre-specified OAT criterion.

## Conventions
- Land-cover codes 0–127 (row = code + 1 in CN matrices); −1 = excluded pixel. Open water (21),
  background (0) and unclassified (1) are excluded. Wetland classes are 13–18. Restored wetlands get
  their own code (100) so they carry their own CN row and an independent Monte Carlo draw.
- Soil codes 1=A 2=B 3=C 4=D 5=B/D 6=C/D 7=A/D, 0 = no data (excluded). The paper resolved B/D→B, C/D→C.
- Zones are 1..Z, 0 = outside. Zone labels are the paper's subwatershed names (WBD names kept in
  `wbd_name`); in HCFCD mode HUC12 labels are "<name> (<huc12>)" and `group` is the HCFCD watershed.
- PROJ network access is OFF on purpose (`PROJ_NETWORK=OFF`, `sf_proj_network(FALSE)`): when
  cdn.proj.org is unreachable PROJ silently corrupted the first coordinate transformation of a session.
- Every chunk that needs real data must also be wrapped in `if (real)` inside the chunk, not only
  `eval = real`: RStudio runs chunks interactively regardless of eval options. Two bugs came from this.
- Synthetic (self-test) output goes to `results_SYNTHETIC_selftest/`; real output to `results/`.
  `00_RUN_INFO.json` records which run produced a folder. Check it before interpreting any results.
- Never invent curve numbers or other parameter values. `cn_table.csv` must come from the OpenNSPECT
  Technical Guide v1.2 table the authors used (or their original InVEST biophysical table).
- Downloads must report the server's actual reply on failure (status, ArcGIS error text, or the first
  characters of a non-JSON page). Never swallow it.
- Do not commit `data/`, `results*/`, or rendered HTML (see `.gitignore`).

## Testing protocol (run after every change)
1. `Rscript run.R` must knit (self-test).
2. `Rscript tests/run_all_chunks.R` and `Rscript tests/run_all_chunks.R scale` must print PASS.
3. For changes to the model or analyses, compare `results_SYNTHETIC_selftest/` CSVs before and after;
   deterministic files should be identical unless the change is meant to alter results.
4. For changes to a download function, test it against a mock or a local server (`python3 -m
   http.server`) covering success, an HTTP error, an error page, and total failure.

## Current status (as of the hand-over)
Real-run progress on the author's machine, study = hcfcd:
- Done: HCFCD watershed layer download; C-CAP 2021 land-cover window read (master grid).
- Next to verify live: wetland-potential download (rewritten to try three NOAA hosts with
  verification; tested only against a local server), C-CAP 1996, SSURGO tiling via Soil Data Access
  (largest and slowest step), PFDS if rain = pfds.
- `analysis/cn_table.csv` filled from the table supplied by the authors (wetlands, shore, water and aquatic
  beds CN = 1).
- The results the author shared earlier were synthetic (self-test), not real.
- 2026-12-07: first real run, study = paper15, in a cloud session (all downloads worked, ~3 min). Reproduces
  the paper closely: runoff cut 34.7/35.7/35.8% (paper's 1-ft metric, which equals its runoff cut, 36.6/36.9/37.0); mean
  retention 63.9->76.5 / 39.4->61.0 / 34.7->58.1% (paper 62.2->76.0 / 39.5->61.8 / 35.3->59.2). (The 36.5/36.9/36.9% quoted
  earlier came from the equiv-1ft chunk, which uses the paper's own retention values; it is not a model result.) Median BR
  10.10/18.38/20.19 pp (paper 9.43/18.36/20.17); OR within ~2 pp of Table 2 except Goose Creek (21 vs 42)
  and Highlands Reservoir (29 vs 48), the two water-dominated units; valid pixels 1,526,138 vs 1,596,314.
- 2026-12-07: first real county run, study = hcfcd, zone_level = huc12 (outdir results_hcfcd). 23 HCFCD
  watersheds, 78 HUC12s in 18 groups: Armand Bayou, San Jacinto & Galveston Bay, Vince Bayou, Spring Gully &
  Goose Creek and Jackson Bayou get no HUC12 of their own (each HUC12 goes to the watershed it overlaps
  most); use zone_level = watershed for all 23. All 12 pre-specified criteria pass.
- 2026-12-07: study = hcfcd, zone_level = watershed, rain = pfds (outdir results_hcfcd_watershed_pfds).
  PFDS at the footprint centroid gives 1-h depths 48/120/156 mm (paper used 48.77/134.62/172.72) and 24-h
  100/500-yr 428/635 mm. Depths vary 14-22% (of the median) across the 23 watersheds, but one depth is
  applied everywhere. 18 of 20 criteria pass (median-vs-tercile class stability 0.696 at 1-h 100/500-yr).
- 2026-12-07: rain = "pfds_zonal" added: PFDS queried at a point inside every zone (`pfds_zonal()`), and
  `zone_retention()`, `landscape()` (via `pooled_metrics()`), groups and decomposition accept one depth per
  zone. Checked: a uniform depth vector reproduces scalar results exactly, and zonal pooling matches a
  pixel-level brute force. Real run (hcfcd, watershed, outdir results_hcfcd_watershed_pfds_zonal): 1-h
  100-yr depths 112-135 mm; BR changes by at most 0.9 pp vs one depth, rank rho 0.995, no class changes.
- Land-cover change section reads all six C-CAP releases (1996-2021) and draws an alluvial diagram
  (`draw_alluvial()`, nine groups); writes 13_landcover_transitions.csv and 13_landcover_alluvial.png/svg.
- 2026-12-07: classes 19, 22, 23 excluded from conversion; all four real runs re-run. BR unchanged (those
  classes already had CN = 1); OR falls by up to 0.8 pp (paper15), 1.5 pp (HUC12 county), 0.5 pp
  (watersheds). paper15 median OR 29.18 -> 29.01. In the HUC12 county run Jackson Bayou-San Jacinto River
  and Panther Branch-Spring Creek change median class (both sit at the median OR); no other class changes.
- 2026-12-08: community-scale (socioeconomic) section added (`socio: true`; self-test always runs it).
  Block groups (TIGER 2022) are rasterized onto the model grid, so retention gain and avoided runoff per
  block group come from the pixels; linked to ACS 2018-2022 summary-file tables (the Census API now
  requires a key), CDC SVI 2022 (Texas ranking), OpenFEMA NFIP claims v3 (2010 block-group IDs split to
  2020 by land area via the Census relationship file; 98.1% located) and HCFCD-owned subdivision lots from
  HCAD parcels as a buyout proxy (FEMA HMA buyouts are ZIP-level only; the FEMA NRI download is retired).
  Run for hcfcd watershed pfds_zonal and hcfcd huc12; hydrology outputs unchanged. Watershed run, 1-h
  100-yr: 5.74 M residents; local gain 14.6 pp in the most vulnerable SVI fifth vs 18.4 pp overall
  (denser, less restorable land); concentration indices within 0.1 of zero; 6 of 10 HH watersheds have
  above-median SVI; top-quartile-gain block groups hold 28% of households but 18% of NFIP claims; buyout
  lots 14x more frequent per household in the most vs least vulnerable fifth, and C-CAP 2021 maps 71% of
  them as developed (30 m pixels), so the buyout-to-grass bound cannot be checked from land cover.
- 2026-12-08: `main_scenario` parameter ("WRS_full" default, or "WRS_undeveloped") selects the scenario behind OR-BR,
  Monte Carlo, OAT, socio and the manuscript exports; full-vs-undeveloped comparisons are computed either way. Real run
  hcfcd watershed pfds_zonal socio with WRS_undeveloped (outdir results_hcfcd_watershed_pfds_zonal_undev): runoff cut
  6.5/9.2/9.8% (full 28.9/29.9/30.1%); median OR 9.1, median BR 1.4/3.6/4.2 pp; 19 of 20 criteria pass; no class changes
  between storms; 11 HH watersheds (4 above-median SVI); BR with wetlands as grassland 4.8 -> 0.5 pp (100-yr; base 4.849);
  concentration indices now negative (local -0.07 by SVI, -0.10 by income; watershed -0.12). Manuscript-style figures
  (tools/manuscript_figures) are built from this run; the full-WRS set is kept locally in analysis/manuscript_figures_fullWRS.
- 2026-12-08: wetland CN range (`a_wet_range()`, 19_wetland_cn_range.csv; f = 0/0.25/0.5/1 toward the grassland anchor).
  Undeveloped-only run, 1-h 100-yr runoff cut 9.2/9.2/8.7/0.9%; 24-h 100-yr 11.2/10.0/6.1/0.3%; classes unchanged up to
  f = 0.5 for 1-h storms (21 of 23 kept at 24-h 100-yr), 19/19/17 of 23 kept at f = 1 (1-h storms). Manuscript Table 6, Table 4 grassland-like column, Fig 7 range bars.
- 2026-12-08: pixel-level significance tests replaced (section 8b). 20_effect_sizes.csv: region-wide BR and runoff cut with
  Monte Carlo 5-95% ranges (one-sided, because wetland CNs only move toward grassland), grassland-like values and the exact
  KS D (descriptive). 21_watershed_inference.csv: BR ~ 0 + storm + (1 | zone) (lmerTest), Bonferroni CIs and Holm p for storm
  contrasts, plus a cluster bootstrap over watersheds. The model assumes equal spread across storms (1-yr CI dips below 0),
  so manuscript Table 7 uses the bootstrap for means and the model for contrasts. Undeveloped run, 1-h storms: mean
  watershed BR 1.7/4.2/4.9 pp; 100- vs 1-yr +2.5 pp (Holm p < 0.001), 500- vs 100-yr +0.7 pp (p = 0.37); KS D 0.10-0.11.
- 2026-12-08: equivalent 1-ft flooded area retired (it is runoff depth / 304.8 mm). `metrics_from()` now outputs runoff volume
  (V_bau_Mm3, V_wrs_Mm3, V_avoided_Mm3; depth x valid-pixel area) instead of eq1ft_*; the equiv-1ft chunk is kept as the
  justification (summary pages parse it). Manuscript Fig 6 = runoff cut and avoided volume maps. Undeveloped run: avoided
  6.9/42.6/65.4 million m3 (1-h 1/100/500-yr) over 7,153 km2 of modelled land. Only results_hcfcd_watershed_pfds_zonal_undev
  has been re-run; older result folders still carry eq1ft columns, and make_figures.R stops on them.
- 2026-12-08: "Harvey-type" framing dropped (it was manuscript text only; no code used it). Manuscript Table 8 compares the
  1-h 100/500-yr with the 24-h 100/500-yr storms (per-watershed NOAA Atlas 14 depths 403-463 / 589-701 mm). Undeveloped run:
  runoff cut 11.2/11.5% at 24 h (Monte Carlo 5% bound 0.7/0.5%), BR rank rho with 1-h 100-yr 0.98/0.97, 23/21 of 23 keep
  their class, all 4 criteria pass; mean watershed BR +2.8/+3.4 pp vs 1-h 100-yr (Holm p < 0.001).
- 2026-12-08: OR-BR class robustness in the manuscript set (figure script only; inputs already in 06_orbr_robustness.csv).
  Table 9 = per-watershed Monte Carlo P(same class), P(HH) by Monte Carlo and by watershed bootstrap, leave-one-out kept,
  tercile and efficiency classes (100-yr). Fig 8 circles watersheds with P(same class) < 0.9 or any leave-one-out change
  (Carpenters Bayou, Spring Creek; plus Clear Creek at 1-yr). Fig 7b = BR/OR vs OR (100-yr): 0.29-0.64; only 4 watersheds
  HH on efficiency (Cedar, Jackson, Spring Gully & Goose Creek, Barker). Fixed Fig 7 caption R2 order (was 500-yr first).
- 2026-12-09: `a_cn_change()` writes 22_cn_before_after.csv (CN of converted pixels before/after, by source class x
  hydrologic group, after at f = 0 / 0.5 / 1, both scenarios); manuscript Table 10. Undeveloped run: 792.5 km2 converted
  (pasture 34%, evergreen forest 20%), mean CN 71.1 -> 1 (34.9 halfway, 68.7 grassland-like); soils A/B/C/D 6/18/41/35%.
- Summary pages for co-authors are built by `tools/summary_pages/` (see its README); output in
  `analysis/summary_pages/` (gitignored). They are a frozen snapshot of the 2026-12-08 runs and read analysis/archive_superseded/.
- The reviewer-response document lives in `manuscript/review_vs_reviewer_feedback.md` (gitignored; Updates 1-9 so far);
  build its HTML/PDF with `tools/review_doc/build.sh manuscript/review_vs_reviewer_feedback.md`.
- 2026-12-09: literature comparison drafted in `manuscript/literature_comparison.md` (gitignored; Update 8 of the review
  document). 9 core studies plus 9 dropped rows; numbers come from search-result abstracts (journal sites were blocked) and
  are graded A/B/Q, so every citation must be checked against the full text before submission.
- 2026-12-09: downstream cascade of land-cover change (section "Downstream cascade", `a_cascade()`; 23_cascade_zones.csv,
  23_cascade_pairs.csv; HUC12 only). HUC12s are linked by WBD ToHUC (`fetch_huc12_network()`, HUC4 1203/1204); each unit's
  added runoff V(2021 LC) - V(1996 LC) is passed unchanged to every downstream unit, a volume upper bound (no routing or
  attenuation). `study = "hcfcd_upstream"` adds the 34 HUC12s upstream of HCFCD (whole units, upstream search within
  1204). Runs: results_hcfcd_huc12_pfds_zonal_undev (socio) and results_hcfcd_upstream_huc12_pfds_zonal_undev. 1-h 100-yr:
  +48.2 million m3 (+11.7%) in HCFCD, 25% from wetland loss; median receiving unit gets 63% of its added water from upstream,
  San Jacinto main stem/Lake Houston/Buffalo 94-99%; Lake Houston outlet volume +18.4% (HCFCD only) / +11.2% (with upstream).
  Figures and tables: `tools/cascade_figures/make_cascade_figures.R <core_dir> [upstream_dir]` -> analysis/cascade_figures/.
  Bay/Gulf-frontal units (>= 20 upstream units and either land < 25 km2 or >= 30% open water, except units named for a
  dam/reservoir/lake) are receiving waters and are left out of the transfers (figure script only; small edge slivers without
  a large upstream area stay tributaries, fixed 2026-12-10). Analyst choices, to be stated in the methods (D12). Write-up: manuscript/cascade_framing.md (gitignored; trimmed
  to a 7-page draft section, figures C2, C5, C7). Authors: the cascade stays a section for now (2026-12-09).
- 2026-12-09: restoration through the cascade (`a_cascade_restoration()`; 24_cascade_restoration_zones/pairs.csv; main
  scenario, avoided = present - restored, passed downstream the same way; offset_of_added_pct and net_vs_1996 vs the loss
  cascade). 1-h 100-yr, HCFCD only: avoided 42.0 vs added 48.2 million m3; restoration fully offsets the outlet increase in
  17 of 43 receiving units (38 of 43 at 24-h 100-yr); Lake Houston 87% (118% with the upstream area), Buffalo 64%, lower
  Greens 61%, Ship Channel 52%. Figures C6/C7 and tableC4 from make_cascade_figures.R.
- 2026-12-09: a USGS gauge check of the cascade volume bound was built and then dropped at the authors' request (scope).
  The script is in git history only (tools/gauge_check/gauge_check.R, removed after commit ec2f98f); do not restore it unless asked.
- 2026-12-10: cascade wetland CN range (`cascade-cn-range` chunk, 25_cascade_cn_range.csv; loss and restoration cascades at
  f = 0 / 0.5 / 1 toward grassland). 1-h 100-yr: restoration offsets 87 / 84 / 10% of the added runoff (17 / 17 / 7 of 43 units
  fully offset); added runoff itself falls 48.2 -> 40.5 million m3 at f = 1. Manuscript Part 3 (Figs 14-16, Table 11) in
  make_figures.R. All four real runs re-run on the final code (results_paper15 replaces results/; reproduction unchanged);
  superseded folders moved to analysis/archive_superseded/ (gitignored, README inside); summary pages are a frozen snapshot.
- 2026-12-10: branch `scaling` (region mode, four MSA runs) is PAUSED by the authors and not merged. Three of its fixes were
  ported to main: Soil Data Access errors report the server's ServiceException and stop at once when the service refuses;
  the census reader uses one state code (`SOCIO_STATE`, "48") and stops if most block groups lack ACS rows; buyout outputs
  are skipped when no lots are read. Self-test outputs identical before/after.
- 2026-12-10: buyout land-cover history (section "Buyout land-cover history", `a_buyout_lc()`; 26_buyout_lots / transitions /
  event_time / by_zone / by_period / vs_control). HCFCD-owned subdivision lots (HCAD, acquisition year = new_owner_date) are
  put on the grid (pixels whose centre lies in a lot, else the point-on-surface pixel); categories split developed
  intensity from developed open space; "before" = last C-CAP release before the acquisition year, "after" = first release
  after it and 2021; control = other study-area pixels, same release and starting category. Run on hcfcd watershed
  pfds_zonal undev socio (all earlier outputs byte-identical; the previous folder is in archive_superseded/). 5,272 lots,
  13,307 pixels; acquired before 1997 479, 1997-2000 273, 2001-2005 2,327, 2006-2009 568, 2010-2015 397, 2016-2020 797,
  2021+ 431; most in White Oak 1,308, Greens 1,108, Cypress 640, Halls 639, San Jacinto 631 (median year 2019). Lots bought
  1997-2020 (8,519 pixels) before acquisition: 45% built (low to high), 7% developed open space, 28% forest/scrub, 10%
  wetland, 9% grass. Key finding: C-CAP shows no clearing: 100% of built lot pixels stay built, as in the control, and over
  ~2.3 M built pixels around the lots none changes to any non-built class 1996-2021 (development never reverts in these
  C-CAP releases), while 32% of undeveloped pixels became developed. C-CAP therefore cannot document post-buyout land cover;
  another source (e.g. imagery or a land-cover product that maps reversion) would be needed. Decision for the authors.
- 2026-12-10: a NAIP imagery check of 60 buyout lots was built and then dropped at the authors' request (little added
  value: it only confirmed that C-CAP cannot show post-buyout clearing; houses were gone and lots were grass or trees).
  The script and visual codes are in git history only (tools/buyout_naip/, removed after commit 02e181b); do not
  restore it unless asked.
- 2026-12-10 (final pre-writing check): 00_RUN_INFO.json now has a `provenance` block (git commit and uncommitted changes
  under analysis/, R, package and GDAL/PROJ/GEOS versions, every cached input file with size and download date via
  `cached()`, live sources C-CAP and PFDS). All four real runs re-run on commit 865e49d: every results CSV byte-identical to
  the previous run (the HUC12 socio run gains the 26_buyout_* files); manuscript and cascade figure tables, captions and
  cascade_summary.json identical. Headline numbers in manuscript/coauthor_reviewer_summary.md and methods.html checked one by
  one against the result files (`manuscript/check_reported_numbers.R`, gitignored): 138 of 138 match after two fixes in the
  documents (paper15 reproduction, which had quoted the equiv-1ft chunk's paper-derived 36.5/36.9/36.9%; converted area
  792 -> 792.5 km2). review_vs_reviewer_feedback.md and cascade_framing.md then checked the same way
  (`manuscript/check_review_cascade_numbers.R`): 278 of 278 match after three fixes (base landscape BR 4.849 written as 4.9,
  now 4.8; BR vs NFIP claims rho -0.07 was from the full-WRS run, now +0.09; class stability at f = 0.5 holds for 1-h storms
  only, 21 of 23 at 24-h 100-yr). A blind number trace (any value in any CSV) was tried and dropped: ~95% chance-match rate.
- Scope (authors, 2026-12-09): no further hydrologic or flood modelling (no MRMS runoff check, no HCFCD HEC-HMS/HEC-RAS
  models, no routing). See "Decisions by the authors".

## Decisions by the authors (2026-12-07)
- `restored_class`: any wetland class 13-18 is acceptable; all have CN = 1 in the table, so 15 is kept.
- Only classes 13-18 are wetland; 19, 22, 23 are excluded from conversion in the WRS (`NONCONVERTIBLE`).
- Wetland CN uncertainty: anchor class 8 (grassland) with `wet_unc_max` = 1 is accepted, because flood
  mitigation buyouts often leave behind only grass.
- Goose Creek-Frontal Galveston Bay = WBD "Goose Creek" (120401040706) is confirmed.
- Region of interest: the manuscript will use the HCFCD watershed layer (about 7,354 km2) as the ROI, so
  describe the county-scale domain as "the HCFCD watersheds", not "Harris County".
- Figure 4 maximum retention 1.000: explained by wetland CN = 1 in the authors' table.
- Wetland share / OR denominator: land pixels with soil data (open water excluded; `wetland_share()`
  base "valid"), matching the modelled domain. The original Table 2 likely included open water (best
  match, mean error 0.23 pp vs 0.59), which explains the Goose Creek and Highlands Reservoir OR gaps
  (~22% open water). State the basis in the revised methods.

- Scope and framing (2026-12-09): the downstream cascade is enough to answer the reviewers' comments and stays a section,
  presented as a volume upper bound (a screening of where added runoff goes, not a flood simulation). Do not extend the
  hydrologic or flood modelling (routing, peaks, HCFCD models, runoff-magnitude validation): the authors expect it would
  open a new line of criticism. The planning stance is "realistic idealism". Do not propose these extensions again unless asked.
- Main scenario (2026-12-08): undeveloped land only (`main_scenario = "WRS_undeveloped"`); the full WRS, which also
  converts developed land, is reported as an upper bound.
- D2, model framing (2026-12-10): the paper presents the model as a screening and ranking tool for runoff generation, not a
  flood-mitigation estimate. A title change is not yet decided.

## Open questions for the authors (do not decide these silently)
- Writing decisions D1, D3 and D5-D12 in `manuscript/coauthor_reviewer_summary.md` (2026-12-09; gitignored; supersedes
  coauthor_summary_report.md): abstract numbers, role of the community analysis, class
  presentation, the original 15 subwatersheds, a land-ownership filter (now recommended as a limitation only), main text vs
  supplement, literature table placement, storm set, and cascade presentation (D11), cascade analyst choices (D12), plus how to present the C-CAP buyout finding (no reversion of
  developed land). D4 (validation) is closed by the scope decision; D2 (screening framing) is decided. The report gives recommendations only; nothing is decided until the authors say so.

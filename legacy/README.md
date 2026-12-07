# Legacy versions (not maintained)

Frozen copies of earlier standalone versions, kept for reference:

- `R/`: standalone R scripts (`Rscript R/wetland_analysis.R --selftest`). These match the notebook as of
  the hand-over, including county-scale (HCFCD) support.
- `python/`: the original Python version. It matches the R version for the 15-subwatershed analysis
  (outputs agreed to ~1e-13 on identical inputs) but has **no** county-scale (HCFCD) support and none of
  the later download fixes.

The maintained analysis is `analysis/wetland_robustness.Rmd`.

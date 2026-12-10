#!/usr/bin/env Rscript
# Compare the HUC12 units two real runs share (matched by HUC12 code), e.g. a region run against the HCFCD run.
#   Rscript tools/scaling/compare_overlap.R <region_dir> <reference_dir> [out_dir]
# Both runs must be zone_level = huc12 (they need 23_cascade_zones.csv for the HUC12 codes). Units are compared on
# the main scenario: inputs (land and depths), OR, BR, runoff cut, avoided volume, OR-BR class (median thresholds are
# relative to each run's own set of units, so classes can change while BR does not), and the cascade.
# Writes overlap_units.csv and overlap_summary.csv to out_dir (default analysis/scaling_compare/) and prints a summary.
args <- commandArgs(TRUE)
if (length(args) < 2) stop("usage: compare_overlap.R <region_dir> <reference_dir> [out_dir]")
A <- args[1]; R <- args[2]; OUT <- if (length(args) >= 3) args[3] else "analysis/scaling_compare"
dir.create(OUT, showWarnings = FALSE, recursive = TRUE)
rd <- function(d, f) { p <- file.path(d, f); if (!file.exists(p)) stop("missing ", p); read.csv(p, stringsAsFactors = FALSE, check.names = FALSE) }
info <- function(d) jsonlite::read_json(file.path(d, "00_RUN_INFO.json"))
for (d in c(A, R)) { i <- info(d); if (isTRUE(i$synthetic)) stop("synthetic run: ", d); if (i$zone_level != "huc12") stop("needs zone_level = huc12: ", d) }
main <- function(d) { m <- info(d)$main_scenario; if (is.null(m)) "WRS_full" else m }
if (main(A) != main(R)) stop("runs use different main scenarios: ", main(A), " vs ", main(R))
MAIN <- main(A)

key <- function(d) { z <- rd(d, "23_cascade_zones.csv"); z <- z[!duplicated(z$zone), ]; setNames(sprintf("%012.0f", as.numeric(z$huc12)), z$zone) }
core <- function(d) { z <- rd(d, "23_cascade_zones.csv"); z <- z[!duplicated(z$zone), ]; setNames(z$in_study_core %in% c(TRUE, "TRUE"), sprintf("%012.0f", as.numeric(z$huc12))) }
kA <- key(A); kR <- key(R); coreR <- core(R)
units <- function(d, k) {
  s <- rd(d, "01_scenarios.csv"); s <- s[s$scenario == MAIN, ]
  o <- rd(d, "06_orbr_robustness.csv"); cv <- rd(d, "00_coverage.csv"); dp <- rd(d, "12_zone_depths_pfds.csv")
  c1 <- rd(d, "23_cascade_zones.csv"); c2 <- rd(d, "24_cascade_restoration_zones.csv")
  x <- data.frame(huc12 = k[s$zone], zone = s$zone, storm = s$storm, OR_pp = s$OR_pp, BR_pp = s$BR_pp,
                  runoff_cut_pct = s$runoff_cut_pct, V_avoided_Mm3 = s$V_avoided_Mm3)
  x$class_median <- o$class_median[match(paste(x$zone, x$storm), paste(o$zone, o$storm))]
  pcol <- intersect(c("pixels", "valid_pixels", "n_valid"), names(cv))[1]
  x$pixels <- cv[[pcol]][match(x$zone, cv$zone)]
  x$depth_mm <- mapply(function(z, st) if (st %in% names(dp)) dp[[st]][match(z, dp$zone)] else NA_real_, x$zone, x$storm)
  m <- match(paste(x$zone, x$storm), paste(c1$zone, c1$storm))
  x$n_upstream_units <- c1$n_upstream_units[m]; x$outlet_increase_pct <- c1$dV_at_outlet_pct[m]; x$share_from_upstream_pct <- c1$share_from_upstream_pct[m]
  m <- match(paste(x$zone, x$storm), paste(c2$zone, c2$storm)); x$offset_of_added_pct <- c2$offset_of_added_pct[m]
  x
}
a <- units(A, kA); r <- units(R, kR)
shared <- intersect(a$huc12, r$huc12)
m <- merge(a[a$huc12 %in% shared, ], r[r$huc12 %in% shared, ], by = c("huc12", "storm"), suffixes = c("_region", "_ref"))
m$in_ref_core <- coreR[m$huc12]
for (v in c("OR_pp", "BR_pp", "runoff_cut_pct", "V_avoided_Mm3", "pixels", "depth_mm", "n_upstream_units", "outlet_increase_pct",
            "share_from_upstream_pct", "offset_of_added_pct")) m[[paste0("d_", v)]] <- m[[paste0(v, "_region")]] - m[[paste0(v, "_ref")]]
m$class_changed <- m$class_median_region != m$class_median_ref
write.csv(m, file.path(OUT, "overlap_units.csv"), row.names = FALSE)

q <- function(x) if (all(is.na(x))) NA else max(abs(x), na.rm = TRUE)
summ <- do.call(rbind, lapply(split(m, list(m$storm, m$in_ref_core)), function(s) if (!nrow(s)) NULL else data.frame(
  storm = s$storm[1], in_ref_core = s$in_ref_core[1], units = nrow(s),
  max_abs_d_pixels = q(s$d_pixels), max_abs_d_depth_mm = q(s$d_depth_mm), max_abs_d_OR_pp = q(s$d_OR_pp), max_abs_d_BR_pp = q(s$d_BR_pp), median_abs_d_BR_pp = median(abs(s$d_BR_pp), na.rm = TRUE),
  max_abs_d_runoff_cut_pct = q(s$d_runoff_cut_pct), rho_BR = suppressWarnings(cor(s$BR_pp_region, s$BR_pp_ref, method = "spearman")),
  class_changes = sum(s$class_changed, na.rm = TRUE),
  units_identical_pixels = sum(s$d_pixels == 0, na.rm = TRUE), units_more_upstream = sum(s$d_n_upstream_units > 0, na.rm = TRUE),
  median_d_outlet_increase_pct = median(s$d_outlet_increase_pct, na.rm = TRUE),
  median_d_offset_pct = median(s$d_offset_of_added_pct, na.rm = TRUE))))
summ <- summ[order(summ$in_ref_core, decreasing = TRUE), ]
write.csv(summ, file.path(OUT, "overlap_summary.csv"), row.names = FALSE)
cat(sprintf("region run: %s (%d units); reference: %s (%d units); shared HUC12s: %d (%d in the reference core)\n",
            basename(A), length(unique(a$huc12)), basename(R), length(unique(r$huc12)), length(shared), sum(coreR[shared], na.rm = TRUE)))
print(summ, row.names = FALSE, digits = 3)

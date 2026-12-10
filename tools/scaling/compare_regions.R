# One summary table across region runs (study = "region").
#
# Usage: Rscript tools/scaling/compare_regions.R [out_dir] [storm] -- region ids are read from analysis/regions/*.json
#   For each region it reads analysis/results_<id>_watershed_pfds_zonal_undev (HUC10 units) and, for the cascade
#   rows, analysis/results_<id>_huc12_pfds_zonal_undev. Regions without a watershed run are skipped with a note.
#   Writes regions_summary.csv (long: metric x region) and regions_summary.md to out_dir
#   (default analysis/scaling_compare/, gitignored).
suppressMessages(library(jsonlite))
args <- commandArgs(TRUE)
out_dir <- if (length(args) >= 1) args[1] else "analysis/scaling_compare"
ST <- if (length(args) >= 2) args[2] else "1h_100yr"
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
A <- "analysis"
rd <- function(d, f) { p <- file.path(d, f); if (file.exists(p)) read.csv(p, stringsAsFactors = FALSE) else NULL }

one <- function(cfg_file) {
  cfg <- fromJSON(cfg_file); id <- cfg$id
  dw <- file.path(A, sprintf("results_%s_watershed_pfds_zonal_undev", id))
  dh <- file.path(A, sprintf("results_%s_huc12_pfds_zonal_undev", id))
  if (!file.exists(file.path(dw, "09_criteria.csv"))) { message("skipping ", id, ": no finished watershed run in ", dw); return(NULL) }
  info <- fromJSON(file.path(dw, "00_RUN_INFO.json"))
  if (isTRUE(info$synthetic) || !identical(info$region, id)) stop(dw, " is not a real run of region ", id)
  cv <- rd(dw, "00_coverage.csv"); s <- rd(dw, "01_scenarios.csv"); o <- rd(dw, "06_orbr_robustness.csv")
  cr <- rd(dw, "09_criteria.csv"); oat <- rd(dw, "04_sensitivity_oat.csv"); dep <- rd(dw, "12_zone_depths_pfds.csv")
  cn <- rd(dw, "22_cn_before_after.csv"); sm <- fromJSON(file.path(dw, "08_summary.json"))
  tot <- function(sc) { x <- s[s$scenario == sc & s$storm == ST, ]; c(V = sum(x$V_bau_Mm3), A = sum(x$V_avoided_Mm3)) }
  u <- tot("WRS_undeveloped"); f <- tot("WRS_full")
  ob <- o[o$storm == ST, ]; ov <- oat[oat$storm == ST, ]
  conv <- cn[cn$scenario == "WRS_undeveloped" & cn$source_code == "all", ]
  dcol <- paste0("X", ST); if (!dcol %in% names(dep)) dcol <- ST
  r <- list(
    "Counties" = length(cfg$counties),
    "HUC10 units (watershed run)" = nrow(cv),
    "HUC12 units" = if (!is.null(rd(dh, "00_coverage.csv"))) nrow(rd(dh, "00_coverage.csv")) else NA,
    "Units area (km2)" = sum(cv$pixels) * 900 / 1e6,
    "Open water (% of unit area)" = weighted.mean(cv$open_water_pct, cv$pixels),
    "No soil group in SSURGO (% of unit area)" = weighted.mean(cv$soil_nodata_pct, cv$pixels),
    "Design depth, min-max (mm)" = sprintf("%.0f-%.0f", min(dep[[dcol]]), max(dep[[dcol]])),
    "Runoff today (million m3)" = u[["V"]],
    "Runoff cut, undeveloped only (%)" = 100 * u[["A"]] / u[["V"]],
    "Runoff cut, full WRS (%)" = 100 * f[["A"]] / f[["V"]],
    "Avoided runoff, undeveloped (million m3)" = u[["A"]],
    "Converted land, undeveloped (km2)" = conv$area_km2[conv$soil_group == "all"],
    "Converted land on A soils incl. A/D (%)" = sum(conv$share_of_converted_pct[conv$soil_group == "A"]),
    "Mean CN of converted land before" = conv$cn_before[conv$soil_group == "all"],
    "Median OR (pp)" = median(ob$OR_pp),
    "Median BR (pp)" = median(ob$BR_pp),
    "Region-wide BR (pp)" = ov$landscape_BR_pp[ov$variant == "base"],
    "Region-wide BR, wetlands as grassland (pp)" = sm[[ST]]$landscape_BR_pp_wetland_cn_100pct,
    "Region-wide BR, dual soils all D (pp)" = ov$landscape_BR_pp[ov$variant == "dual_all_D"],
    "High-high units (median split)" = sprintf("%d of %d", sum(ob$class_median == "HH"), nrow(ob)),
    "Criteria passed (all storms)" = sprintf("%d of %d", sum(cr$pass), nrow(cr)),
    "Min P(runoff reduced), this storm" = sm[[ST]]$sign_min_P_runoff_reduced)
  cz <- rd(dh, "23_cascade_zones.csv"); rz <- rd(dh, "24_cascade_restoration_zones.csv")
  if (!is.null(cz)) {
    z <- cz[cz$storm == ST, ]; q <- rz[rz$storm == ST & rz$n_upstream_units > 0, ]
    r[["Added runoff 1996-2021, HUC12 (%)"]] <- 100 * sum(z$dV_local_Mm3) / sum(z$V1996_Mm3)
    r[["Share of added runoff from wetland loss (%)"]] <- 100 * sum(z$dV_local_wetland_loss_Mm3) / sum(z$dV_local_Mm3)
    r[["Receiving units fully offset by restoration"]] <- sprintf("%d of %d", sum(q$offset_of_added_pct >= 100, na.rm = TRUE), nrow(q))
  }
  g <- rd(dw, "14_socio_benefit_groups.csv"); cc <- rd(dw, "14_socio_concentration.csv")
  if (!is.null(g)) {
    g <- g[g$storm == ST, ]; all <- g[g$level == "all", ]; q5 <- g[grepl("^SVI", g$dimension) & g$level == "5", ]
    ci <- cc[cc$storm == ST & cc$benefit == "BR_pp", ]
    r[["Residents"]] <- all$population
    r[["Local BR, all residents (pp)"]] <- all$BR_pp
    r[["Local BR, most vulnerable SVI fifth (pp)"]] <- q5$BR_pp
    r[["Concentration index by SVI"]] <- ci$CI[grepl("^SVI", ci$ranked_by)]
    r[["Concentration index by income"]] <- ci$CI[grepl("^income", ci$ranked_by)]
    r[["SVI ranking"]] <- cfg$svi_state
  }
  data.frame(metric = names(r), value = vapply(r, function(v) if (is.numeric(v)) formatC(v, digits = 3, format = "fg", big.mark = ",") else as.character(v), ""),
             region = cfg$name, stringsAsFactors = FALSE)
}

cfgs <- list.files(file.path(A, "regions"), "\\.json$", full.names = TRUE)
long <- do.call(rbind, lapply(cfgs, one))
if (is.null(long)) stop("no finished region runs found")
long$metric <- factor(long$metric, levels = unique(long$metric))
wide <- reshape(long, idvar = "metric", timevar = "region", direction = "wide")
names(wide) <- sub("^value\\.", "", names(wide)); wide <- wide[order(wide$metric), ]; wide[is.na(wide)] <- "-"
write.csv(long, file.path(out_dir, "regions_summary.csv"), row.names = FALSE)
md <- c(sprintf("Region runs, %s storm, main scenario WRS_undeveloped (HUC10 watershed runs; cascade rows from HUC12 runs).", ST), "",
        paste0("| ", paste(names(wide), collapse = " | "), " |"), paste0("|", paste(rep("---", ncol(wide)), collapse = "|"), "|"),
        apply(wide, 1, function(x) paste0("| ", paste(x, collapse = " | "), " |")))
writeLines(md, file.path(out_dir, "regions_summary.md")); cat(md, sep = "\n")

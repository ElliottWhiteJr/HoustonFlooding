#!/usr/bin/env Rscript
# Figures and tables for the downstream cascade of 1996-2021 storage loss (notebook section 5b, 23_cascade_*.csv).
#   Rscript tools/cascade_figures/make_cascade_figures.R <core_results_dir> [upstream_results_dir]
# core: study = hcfcd, zone_level = huc12 (HUC12s clipped to the HCFCD watersheds), ideally with socio = true.
# upstream (optional): study = hcfcd_upstream (whole HUC12s plus every unit upstream of them).
# Writes PNGs (300 dpi), CSV tables and cascade_summary.json to analysis/cascade_figures/ (gitignored). Run from the repo root.
invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "C.UTF-8")))
Sys.setenv(PROJ_NETWORK = "OFF")
suppressMessages(library(sf)); sf_proj_network(FALSE)
args <- commandArgs(TRUE)
if (!length(args)) stop("usage: make_cascade_figures.R <core_results_dir> [upstream_results_dir]")
RES <- args[1]; UPR <- if (length(args) > 1) args[2] else NULL
OUT <- "analysis/cascade_figures"; dir.create(OUT, showWarnings = FALSE, recursive = TRUE)
ST <- "1h_100yr"; STL <- c(`1h_1yr` = "1-h 1-yr", `1h_100yr` = "1-h 100-yr", `1h_500yr` = "1-h 500-yr",
                           `24h_100yr` = "24-h 100-yr", `24h_500yr` = "24-h 500-yr")
MAIN_STEM <- 20      # units with at least this many units upstream carry a main river (San Jacinto, Ship Channel)
SMALL_LAND <- 25     # km2: main-stem-sized units with this little land are bay/Gulf frontal receiving waters, not communities
                     # (small units without a large upstream area are edge slivers clipped by the study boundary: kept as tributaries)
BAY_WATER <- 30      # % open water: main-stem-sized units this wet are Galveston Bay or Gulf frontal units (receiving waters)
short <- function(z) sub(" \\(([0-9]{12})\\)$", "", z)
fmt <- function(x, d = 1) formatC(x, format = "f", digits = d, big.mark = ",")
PNG <- function(name, w, h, code) {
  f <- file.path(OUT, paste0(name, ".png"))
  png(f, width = w, height = h, units = "in", res = 300, type = if (capabilities("cairo")) "cairo" else "Xlib")
  par(family = "sans"); on.exit(dev.off()); code; invisible(f)
}
load_run <- function(dir) {
  info <- jsonlite::read_json(file.path(dir, "00_RUN_INFO.json"))
  if (isTRUE(info$synthetic)) stop("synthetic (self-test) results: ", dir)
  if (!file.exists(file.path(dir, "23_cascade_zones.csv"))) stop("no 23_cascade_zones.csv in ", dir, " (needs zone_level = huc12)")
  z <- read.csv(file.path(dir, "23_cascade_zones.csv"), stringsAsFactors = FALSE)
  cov <- read.csv(file.path(dir, "00_coverage.csv")); ow <- cov$open_water_pct[match(z$zone, cov$zone)]
  # receiving waters: units with little land, or mostly-water units that the WBD routes the whole basin through
  # (units named for a dam, reservoir or lake, e.g. Lake Houston at "San Jacinto Dam", are reservoirs on the main stem)
  big <- z$n_upstream_units >= MAIN_STEM
  bay <- big & (z$land_km2 < SMALL_LAND | (ow >= BAY_WATER & !grepl("Dam|Reservoir|Lake", z$zone)))
  z$type <- ifelse(bay, "bay/Gulf frontal", ifelse(z$n_upstream_units >= MAIN_STEM, "main stem", "tributary"))
  g <- st_read(file.path(dir, "17_zones.gpkg"), quiet = TRUE); names(g)[names(g) == "name"] <- "zone"
  rf <- file.path(dir, "24_cascade_restoration_zones.csv")
  r <- if (file.exists(rf)) read.csv(rf, stringsAsFactors = FALSE) else NULL     # restoration through the cascade
  if (!is.null(r)) r$type <- z$type[match(paste(r$zone, r$storm), paste(z$zone, z$storm))]
  list(info = info, z = z, r = r, p = read.csv(file.path(dir, "23_cascade_pairs.csv"), stringsAsFactors = FALSE),
       g = st_transform(g, 5070), ws = st_transform(st_read(file.path(dir, "17_hcfcd_watersheds.gpkg"), quiet = TRUE), 5070),
       prof = if (file.exists(file.path(dir, "14_socio_unit_profile.csv"))) read.csv(file.path(dir, "14_socio_unit_profile.csv")) else NULL,
       cov = read.csv(file.path(dir, "00_coverage.csv")))
}
core <- load_run(RES); up <- if (!is.null(UPR)) load_run(UPR) else NULL
pal_seq <- function(n) hcl.colors(n, "YlOrRd", rev = TRUE)
breaks_cls <- function(x, br) {
  f <- function(v) format(round(v, 1), trim = TRUE)
  lab <- vapply(seq_len(length(br) - 1), function(i) {
    lo <- br[i]; hi <- br[i + 1]
    if (!is.finite(lo)) paste("<", f(hi)) else if (!is.finite(hi)) paste("≥", f(lo)) else paste0(f(lo), "–", f(round(hi)))
  }, "")
  cut(x, br, labels = lab, include.lowest = TRUE, right = FALSE)
}

# ------------------------------------------------------------------ maps
cascade_map <- function(run, col, br, title, legend_title, arrows = TRUE, main_stem_hatch = FALSE,
                        zdat = run$z, wcol = "dV_at_outlet_Mm3", pal = pal_seq, na_col = "grey95",
                        na_label = "no value") {
  z <- zdat[zdat$storm == ST, ]; g <- run$g; g <- g[match(z$zone, g$zone), ]
  cl <- breaks_cls(z[[col]], br); cols <- pal(length(br) - 1)[cl]; cols[is.na(cols)] <- na_col
  cols[z$type == "bay/Gulf frontal"] <- "grey85"
  bb <- st_bbox(g); xl <- c(bb[["xmin"]], bb[["xmax"]] + 0.32 * (bb[["xmax"]] - bb[["xmin"]]))   # room for the legend
  plot(st_geometry(g), col = cols, border = "white", lwd = .3, main = "", reset = FALSE, xlim = xl, ylim = bb[c(2, 4)])
  plot(st_geometry(run$ws), add = TRUE, border = "grey25", lwd = .8)
  if (arrows) {
    pt <- st_coordinates(st_point_on_surface(st_geometry(g)))
    dn <- match(z$downstream, z$zone)
    k <- which(!is.na(dn))
    w <- 0.5 + 2.5 * sqrt(pmax(z[[wcol]][k], 0) / max(z[[wcol]], na.rm = TRUE))
    arrows(pt[k, 1], pt[k, 2], pt[dn[k], 1], pt[dn[k], 2], length = .04, lwd = w, col = adjustcolor("#08306b", .75))
  }
  title(title, cex.main = 1, font.main = 2, line = .3)
  lab <- levels(cl); na_lab <- if (any(is.na(cl) & z$type != "bay/Gulf frontal")) na_label else character()
  legend("bottomright", c(lab, na_lab, "bay/Gulf frontal"), fill = c(pal(length(lab)), if (length(na_lab)) na_col, "grey85"),
                            title = legend_title, cex = .62, bty = "n", border = NA)
}
pct_br <- c(-Inf, 2.5, 5, 10, 15, 20, 30, Inf)
PNG("figC1_local_runoff_increase", 11, 6.2, {
  par(mfrow = c(1, if (is.null(up)) 1 else 2), mar = c(.5, .5, 2, .5))
  cascade_map(core, "dV_local_pct", pct_br, "(a) HCFCD watersheds only", "Runoff increase, %")
  if (!is.null(up)) cascade_map(up, "dV_local_pct", pct_br, "(b) Including the area upstream of HCFCD", "Runoff increase, %")
})
PNG("figC2_outlet_volume_increase", 11, 6.2, {
  par(mfrow = c(1, if (is.null(up)) 1 else 2), mar = c(.5, .5, 2, .5))
  cascade_map(core, "dV_at_outlet_pct", pct_br, "(a) HCFCD watersheds only", "Added volume at outlet, %")
  if (!is.null(up)) cascade_map(up, "dV_at_outlet_pct", pct_br, "(b) Including the area upstream of HCFCD", "Added volume at outlet, %")
})
sh_br <- c(0, 10, 25, 50, 75, 90, 100.0001)
PNG("figC3_share_from_upstream", 11, 6.2, {
  par(mfrow = c(1, if (is.null(up)) 1 else 2), mar = c(.5, .5, 2, .5))
  cascade_map(core, "share_from_upstream_pct", sh_br, "(a) HCFCD watersheds only", "Share of added water\nfrom upstream, %", arrows = FALSE)
  if (!is.null(up)) cascade_map(up, "share_from_upstream_pct", sh_br, "(b) Including the area upstream of HCFCD", "Share of added water\nfrom upstream, %", arrows = FALSE)
})

# ------------------------------------------------------------------ receivers: local vs upstream
recv <- function(run, n = 15) {
  z <- run$z[run$z$storm == ST & run$z$type != "bay/Gulf frontal" & run$z$n_upstream_units > 0, ]
  head(z[order(-z$dV_at_outlet_Mm3), ], n)
}
PNG("figC4_top_receivers", 12, 6.8, {
  runs <- c(list(core = core), if (!is.null(up)) list(up = up))
  par(mfrow = c(1, length(runs)), mar = c(4.2, 16, 2.5, 2), oma = c(2.2, 0, 0, 0))
  for (nm in names(runs)) {
    r <- recv(runs[[nm]]); r <- r[nrow(r):1, ]
    if (nm == "up") r <- r[r$in_study_core, , drop = FALSE]
    m <- rbind(pmax(r$dV_local_Mm3, 0), pmax(r$dV_from_upstream_Mm3, 0))
    bp <- barplot(m, horiz = TRUE, xlim = c(0, max(colSums(m)) * 1.18), names.arg = short(r$zone), las = 1, cex.names = .62, col = c("#fdae61", "#2c7bb6"),
                  border = NA, xlab = "Added runoff volume (million m\u00b3)",
                  main = if (nm == "core") "(a) HCFCD watersheds only" else "(b) With the upstream area",
                  cex.main = .95)
    text(colSums(m), bp, sprintf(" %s%%", fmt(r$dV_at_outlet_pct)), pos = 4, cex = .58, xpd = NA)
  }
  par(fig = c(0, 1, 0, 1), oma = c(0, 0, 0, 0), mar = c(0, 0, 0, 0), new = TRUE)
  plot.new()
  legend("bottom", c("generated in the unit", "received from upstream"), fill = c("#fdae61", "#2c7bb6"),
         border = NA, bty = "n", cex = .8, horiz = TRUE)
})

# ------------------------------------------------------------------ watershed-to-watershed transfers
ws_matrix <- function(run) {
  p <- run$p[run$p$storm == ST, ]; z <- run$z[run$z$storm == ST, ]
  gz <- setNames(z$group, z$zone)
  p$gs <- gz[p$source]; p$gr <- gz[p$receiver]
  bay <- z$zone[z$type == "bay/Gulf frontal"]; p <- p[!p$receiver %in% bay, ]   # receiving waters, not watersheds
  p <- p[p$gs != p$gr, ]; p <- p[!duplicated(p[, c("source", "gr")]), ]       # count each source once per receiving watershed
  m <- tapply(p$dV_Mm3, list(p$gs, p$gr), sum); m[is.na(m)] <- 0
  own <- tapply(z$V1996_Mm3, z$group, sum)
  list(m = m, own = own)
}
write_matrix <- function(run, f) {
  x <- ws_matrix(run); m <- x$m
  d <- as.data.frame(as.table(m), stringsAsFactors = FALSE); names(d) <- c("from_watershed", "to_watershed", "added_Mm3")
  d <- d[d$added_Mm3 > 0, ]; d$pct_of_receiver_1996_runoff <- d$added_Mm3 / x$own[d$to_watershed] * 100
  d <- d[order(-d$added_Mm3), ]; write.csv(d, file.path(OUT, f), row.names = FALSE); d
}
mat_core <- write_matrix(core, "tableC2_watershed_transfers_core.csv")
mat_up <- if (!is.null(up)) write_matrix(up, "tableC2_watershed_transfers_upstream.csv") else NULL

# ------------------------------------------------------------------ communities (core run, needs socio = true)
if (!is.null(core$prof)) {
  z <- core$z[core$z$storm == ST, ]; z <- merge(z, core$prof, by = "zone")
  z <- z[z$type != "bay/Gulf frontal" & z$population > 0, ]
  zr <- z[z$n_upstream_units > 0, ]            # receiving units only
  PNG("figC5_communities", 8.5, 5.6, {
    par(mar = c(7.5, 4.5, 1.5, 1))
    cx <- 0.6 + 3 * sqrt(zr$population / max(zr$population))
    colv <- ifelse(zr$type == "main stem", "#2c7bb6", "#d7191c")
    plot(zr$svi_mean, zr$share_from_upstream_pct, cex = cx, pch = 21, bg = adjustcolor(colv, .45), col = colv,
         xlab = "Population-weighted social vulnerability (CDC SVI 2022, Texas percentile)",
         ylab = "Share of added runoff that comes from upstream units (%)", ylim = c(0, 100))
    big <- zr[zr$share_from_upstream_pct >= 50, ]; big <- head(big[order(-big$population), ], 6)
    text(big$svi_mean, big$share_from_upstream_pct, short(big$zone), cex = .55, pos = c(1, 3)[seq_len(nrow(big)) %% 2 + 1])
    abline(v = median(zr$svi_mean, na.rm = TRUE), lty = 3, col = "grey50")
    legend("bottom", inset = c(0, -0.33), xpd = NA, horiz = TRUE, c("tributary unit", "main-stem unit (≥ 20 units upstream)"),
           pt.bg = adjustcolor(c("#d7191c", "#2c7bb6"), .45), col = c("#d7191c", "#2c7bb6"), pch = 21, pt.cex = 1.4,
           bty = "n", cex = .75, title = "Circle area = residents; dotted line = median SVI", title.cex = .75)
  })
  com <- data.frame(
    measure = c("Residents (HCFCD HUC12 units)", "in units where most added water comes from upstream (share >= 50%)",
                "of whom in the most vulnerable half of units (SVI above median)"),
    value = c(sum(z$population), sum(z$population[z$share_from_upstream_pct >= 50]),
              sum(z$population[z$share_from_upstream_pct >= 50 & z$svi_mean > median(z$svi_mean, na.rm = TRUE)])))
  write.csv(com, file.path(OUT, "tableC3_communities.csv"), row.names = FALSE)
}

# ------------------------------------------------------------------ restoration through the cascade (24_cascade_restoration_*)
pal_blue <- function(n) hcl.colors(n + 1, "Blues 3", rev = TRUE)[-1]   # skip the near-white end
if (!is.null(core$r)) {
  runs <- c(list(core = core), if (!is.null(up) && !is.null(up$r)) list(up = up))
  ttl <- c(core = "(a) HCFCD watersheds only", up = "(b) Including the area upstream of HCFCD")
  PNG("figC6_restoration_outlet_avoided", 11, 6.2, {
    par(mfrow = c(1, length(runs)), mar = c(.5, .5, 2, .5))
    for (nm in names(runs)) cascade_map(runs[[nm]], "avoided_at_outlet_pct", c(0, 2.5, 5, 7.5, 10, 15, 20, Inf), ttl[[nm]],
                                        "Runoff avoided at outlet,\n% of present volume", zdat = runs[[nm]]$r,
                                        wcol = "avoided_at_outlet_Mm3", pal = pal_blue)
  })
  PNG("figC7_restoration_offset", 11, 6.2, {
    par(mfrow = c(1, length(runs)), mar = c(.5, .5, 2, .5))
    for (nm in names(runs)) cascade_map(runs[[nm]], "offset_of_added_pct", c(0, 25, 50, 75, 100, 150, 200, Inf), ttl[[nm]],
                                        "Restoration as % of runoff\nadded since 1996 (at outlet)", zdat = runs[[nm]]$r,
                                        wcol = "avoided_at_outlet_Mm3", pal = pal_blue, arrows = FALSE,
                                        na_label = "no runoff added since 1996")
  })
  rest_table <- function(run, label) {
    r <- run$r; r <- r[r$type != "bay/Gulf frontal" & r$storm %in% names(STL), ]
    data.frame(domain = label, storm = r$storm, unit = short(r$zone), huc12 = r$huc12, watershed = r$group, type = r$type,
               in_hcfcd = r$in_study_core, units_upstream = r$n_upstream_units, restored_km2 = round(r$restored_km2, 2),
               avoided_local_Mm3 = round(r$avoided_local_Mm3, 2), avoided_local_pct = round(r$avoided_local_pct, 1),
               avoided_from_upstream_Mm3 = round(r$avoided_from_upstream_Mm3, 2),
               avoided_at_outlet_pct = round(r$avoided_at_outlet_pct, 1), share_from_upstream_pct = round(r$share_from_upstream_pct, 1),
               added_since_1996_at_outlet_Mm3 = round(r$added_since_1996_at_outlet_Mm3, 2),
               offset_of_added_pct = round(r$offset_of_added_pct, 1), net_vs_1996_at_outlet_pct = round(r$net_vs_1996_at_outlet_pct, 1))
  }
  rt <- do.call(rbind, lapply(names(runs), function(nm) rest_table(runs[[nm]], c(core = "HCFCD only", up = "with upstream area")[[nm]])))
  write.csv(rt, file.path(OUT, "tableC4_restoration_units.csv"), row.names = FALSE)
}

# ------------------------------------------------------------------ tables and summary
unit_table <- function(run, label) {
  z <- run$z; z <- z[z$type != "bay/Gulf frontal" & z$n_upstream_units > 0 & z$storm %in% names(STL), ]
  data.frame(domain = label, storm = z$storm, unit = short(z$zone), huc12 = z$huc12, watershed = z$group, type = z$type,
             in_hcfcd = z$in_study_core, units_upstream = z$n_upstream_units, upstream_land_km2 = round(z$upstream_land_km2),
             local_increase_pct = round(z$dV_local_pct, 1), local_added_Mm3 = round(z$dV_local_Mm3, 2),
             received_Mm3 = round(z$dV_from_upstream_Mm3, 2), received_wetland_loss_Mm3 = round(z$dV_from_upstream_wetland_loss_Mm3, 2),
             outlet_increase_pct = round(z$dV_at_outlet_pct, 1), share_from_upstream_pct = round(z$share_from_upstream_pct, 1))
}
ut <- rbind(unit_table(core, "HCFCD only"), if (!is.null(up)) unit_table(up, "with upstream area"))
write.csv(ut, file.path(OUT, "tableC1_receiving_units.csv"), row.names = FALSE)
region <- function(run, core_only = FALSE) {
  z <- run$z; if (core_only) z <- z[z$in_study_core, ]
  a <- aggregate(cbind(V1996_Mm3, dV_local_Mm3, dV_local_wetland_loss_Mm3) ~ storm, z, sum)
  a$increase_pct <- a$dV_local_Mm3 / a$V1996_Mm3 * 100; a$wetland_loss_share_pct <- a$dV_local_wetland_loss_Mm3 / a$dV_local_Mm3 * 100
  a[match(names(STL), a$storm), ]
}
summ <- list(storm_focus = ST, core = list(run = core$info$study, units = length(unique(core$z$zone)),
                                           region = region(core), receivers = sum(core$z$storm == ST & core$z$n_upstream_units > 0 & core$z$type != "bay/Gulf frontal")))
if (!is.null(up)) summ$upstream <- list(run = up$info$study, units = length(unique(up$z$zone)),
                                        units_upstream_of_hcfcd = sum(up$z$storm == ST & !up$z$in_study_core),
                                        region_all = region(up), region_hcfcd_units = region(up, TRUE))
rregion <- function(run, core_only = FALSE) {
  r <- run$r; if (is.null(r)) return(NULL); if (core_only) r <- r[r$in_study_core, ]
  a <- aggregate(cbind(V_present_Mm3, avoided_local_Mm3, restored_km2) ~ storm, r, sum)
  a$avoided_pct <- a$avoided_local_Mm3 / a$V_present_Mm3 * 100
  a[match(names(STL), a$storm), ]
}
summ$core$restoration <- rregion(core)
if (!is.null(up)) { summ$upstream$restoration_all <- rregion(up); summ$upstream$restoration_hcfcd_units <- rregion(up, TRUE) }
jsonlite::write_json(summ, file.path(OUT, "cascade_summary.json"), auto_unbox = TRUE, pretty = TRUE, digits = 6)
cat("wrote", length(list.files(OUT)), "files to", OUT, "\n")

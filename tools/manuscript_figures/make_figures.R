#!/usr/bin/env Rscript
# Manuscript-style tables and figures for the HCFCD study region (runoff model + community scale),
# laid out like the submitted manuscript's Tables 1-2 and Figures 2-8, plus matching socioeconomic ones.
#   Rscript tools/manuscript_figures/make_figures.R [results_dir] [cascade_core_dir [cascade_upstream_dir]]
# Default results_dir: analysis/results_hcfcd_watershed_pfds_zonal_undev (run with socio=true). Run from the repo root.
# The optional cascade folders (zone_level = huc12; study = hcfcd with socio = true, and study = hcfcd_upstream) add
# Part 3, the downstream cascade: Figures 14-16 (built by tools/cascade_figures/make_cascade_figures.R) and Table 11.
# Writes PNG figures (300 dpi), CSV tables and one Word document to analysis/manuscript_figures/ (gitignored).
invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "C.UTF-8")))   # so plot text can show R\u00b2 under a POSIX locale
Sys.setenv(PROJ_NETWORK = "OFF")   # as in the notebook: unreachable PROJ grids can silently corrupt transformations
suppressMessages({ library(sf); library(terra); library(officer); library(flextable) })
sf_proj_network(FALSE)
args <- commandArgs(TRUE)
RES <- if (length(args)) args[1] else "analysis/results_hcfcd_watershed_pfds_zonal_undev"
CASC <- if (length(args) > 1) args[2] else NULL; CASC_UP <- if (length(args) > 2) args[3] else NULL
OUT <- "analysis/manuscript_figures"; dir.create(OUT, showWarnings = FALSE, recursive = TRUE)
rd <- function(f) read.csv(file.path(RES, f), check.names = FALSE, stringsAsFactors = FALSE)
info <- jsonlite::read_json(file.path(RES, "00_RUN_INFO.json"))
if (isTRUE(info$synthetic)) stop("results folder holds synthetic (self-test) output: ", RES)
MAIN <- if (is.null(info$main_scenario)) "WRS_full" else info$main_scenario   # older runs: full WRS
UNDEV <- MAIN == "WRS_undeveloped"
WRS_DEF <- if (UNDEV) "wetland potential classes 5-9 on undeveloped land only, keeping developed C-CAP classes 2-5" else "wetland potential classes 5-9, including developed land (upper bound)"
ST <- c("1h_1yr", "1h_100yr", "1h_500yr"); SL <- setNames(c("1-year", "100-year", "500-year"), ST)
SCOL <- setNames(c("#e69500", "#d6185e", "#6a3d9a"), ST)
short <- function(z) sub(" \\([^)]*\\)$", "", z)
fmt <- function(x, d = 1) ifelse(is.na(x), "\u2014", formatC(as.numeric(x), format = "f", digits = d, big.mark = ","))
PNG <- function(name, w, h, code) {
  f <- file.path(OUT, paste0(name, ".png"))
  png(f, width = w, height = h, units = "in", res = 300, type = if (capabilities("cairo")) "cairo" else "Xlib")
  par(family = "sans"); on.exit(dev.off()); code; invisible(f)
}

# ------------------------------------------------------------------ inputs
zones <- st_read(file.path(RES, "17_zones.gpkg"), quiet = TRUE)
names(zones)[names(zones) == "name"] <- "zone"
scn <- rd("01_scenarios.csv"); orbr <- rd("06_orbr_robustness.csv"); shares <- rd("15_wetland_shares.csv")
# wetland curve-number range (f = fraction of the way from wetland CN to grassland CN); older runs lack it
wr <- if (file.exists(file.path(RES, "19_wetland_cn_range.csv"))) rd("19_wetland_cn_range.csv") else NULL
WALL <- "ALL (landscape)"
wget <- function(st, f, col = "BR_pp", zone = WALL) { r <- wr[wr$storm == st & wr$f_to_anchor == f & wr$zone %in% zone, ]; r[[col]][match(zone, r$zone)] }
hist <- rd("16_retention_hist.csv"); lcc <- rd("18_lc_1996_2021_classes.csv"); cov <- rd("00_coverage.csv")
depth <- if (file.exists(file.path(RES, "12_zone_depths_pfds.csv"))) rd("12_zone_depths_pfds.csv") else NULL
prof <- rd("14_socio_unit_profile.csv"); targ <- rd("14_socio_targeting_units.csv"); bgd <- rd("14_socio_blockgroups.csv")
ben <- rd("14_socio_benefit_groups.csv"); conc <- rd("14_socio_concentration.csv"); expo <- rd("14_socio_exposure.csv")
lots <- rd("14_socio_buyout_lots_xy.csv")
bgg <- st_read(file.path(RES, "14_socio_blockgroups.gpkg"), quiet = TRUE)
ret <- lapply(setNames(nm = c(paste0("BAU_", ST), paste0("WRS_", ST))), function(k) rast(file.path(RES, sprintf("17_retention_%s.tif", k))) / 1000)
wmap <- rast(file.path(RES, "17_wetland_map.tif"))
zv <- st_transform(zones, crs(wmap)); outline <- st_union(zv)
nZ <- nrow(zones); area_km2 <- round(sum(cov$pixels) * 900 / 1e6)

# map helpers -------------------------------------------------------------
bb <- st_bbox(zv)
map_frame <- function() { plot(st_geometry(zv), col = NA, border = NA, xlim = bb[c(1, 3)], ylim = bb[c(2, 4)], asp = 1) }
borders <- function(col = "#b5544a", lwd = 0.7) { plot(st_geometry(zv), add = TRUE, border = col, lwd = lwd); plot(outline, add = TRUE, border = "grey25", lwd = 1.1) }
scalebar <- function() {
  x0 <- bb[1] + 0.04 * (bb[3] - bb[1]); y0 <- bb[2] + 0.04 * (bb[4] - bb[2]); L <- 20000
  rect(x0, y0, x0 + L, y0 + 0.008 * (bb[4] - bb[2]), col = "#0b2a6f", border = NA)
  rect(x0 + L / 4, y0, x0 + L / 2, y0 + 0.008 * (bb[4] - bb[2]), col = "white", border = NA)
  text(c(x0, x0 + L / 2, x0 + L), y0, c("0", "10", "20 km"), pos = 3, cex = 0.55, offset = 0.3)
}
colorbar <- function(pal, lo, hi, title, x = c(0.3, 0.7), y = 0.45) {
  par(mar = c(0, 0, 0, 0)); plot.new(); n <- length(pal); xs <- seq(x[1], x[2], length.out = n + 1)
  rect(xs[-(n + 1)], y, xs[-1], y + 0.28, col = pal, border = NA)
  text(x[1], y - 0.02, lo, adj = c(0, 1), cex = 0.75); text(x[2], y - 0.02, hi, adj = c(1, 1), cex = 0.75)
  text(mean(x), y - 0.05, title, adj = c(0.5, 1), cex = 0.85, font = 2)
}
choro <- function(vals, pal, lo, hi, border = "#b5544a") {
  k <- pmin(pmax(round((vals - lo) / (hi - lo) * (length(pal) - 1)) + 1, 1), length(pal))
  map_frame(); plot(st_geometry(zv), col = pal[k], border = border, lwd = 0.6, add = TRUE); plot(outline, add = TRUE, border = "grey25", lwd = 1.1)
}
YLGN <- colorRampPalette(c("#ffffcc", "#d9f0a3", "#addd8e", "#78c679", "#31a354", "#006837", "#00441b"))(100)
FLOOD <- colorRampPalette(c("#1a7a1a", "#4cb050", "#c5e384", "#ffffbf", "#fdb44b", "#f46d6d", "#c51b7d", "#6a0dad"))(100)
PRI <- c(HH = "#fff7bc", HL = "#e8a07f", LH = "#c74a3a", LL = "#6b0000")
PRI_LAB <- c(HH = "High OR / High BR", HL = "High OR / Low BR", LH = "Low OR / High BR", LL = "Low OR / Low BR")

figs <- list(); tabs <- list()

# ------------------------------------------------------------------ Table 1. data sources
tabs$t1 <- list(title = "Table 1. Data sources used for the HCFCD study region BAU and WRS counterfactual scenario modeling.",
  df = data.frame(`Layer/Data` = c("Study region", "Wetland potential", "Land cover", "Soil data", "Biophysical table", "Rainfall depth*"),
    Source = c("Harris County Flood Control District (HCFCD) watershed layer (Harris County GIS)", "NOAA C-CAP Wetland Potential Layer",
               "NOAA Coastal Change Analysis Program (C-CAP) Regional Land Cover (1996-2021 releases)", "USDA Soil Survey Geographic Database (SSURGO), Soil Data Access",
               "NOAA Technical Guide for OpenNSPECT, Version 1.2 (authors' curve-number table)", "NOAA Atlas 14, Precipitation Frequency Data Server (PFDS)"),
    `Role in analysis` = c(sprintf("Defines the region of interest (%s km²) and its %d watersheds, the units of analysis", fmt(area_km2, 0), nZ),
               paste0("Defines candidate restoration areas for the WRS: ", WRS_DEF, "; existing wetland, unconsolidated shore and aquatic beds not converted"),
               "2021 represents present-day land cover (BAU); earlier releases describe 1996-2021 change", "Hydrologic soil groups; dual groups B/D and C/D assigned to B and C",
               "Land-cover and soil-specific curve numbers (wetlands CN = 1)", "1-h depths queried inside each watershed for the 1-, 100- and 500-year storms"),
    check.names = FALSE),
  note = if (!is.null(depth)) sprintf("*1-h depths ranged %s-%s mm (1-year), %s-%s mm (100-year) and %s-%s mm (500-year) across watersheds.",
    fmt(min(depth$`1h_1yr`), 0), fmt(max(depth$`1h_1yr`), 0), fmt(min(depth$`1h_100yr`), 0), fmt(max(depth$`1h_100yr`), 0),
    fmt(min(depth$`1h_500yr`), 0), fmt(max(depth$`1h_500yr`), 0)) else "*1-h design storm depths.")

# ------------------------------------------------------------------ Figure 2. existing and potential wetlands
figs$f2 <- list(file = PNG("fig02_wetlands", 7, 6.2, {
  layout(matrix(1:2, 2), heights = c(9, 1)); par(mar = c(0.3, 0.3, 0.3, 0.3))
  map_frame(); plot(outline, col = "grey93", border = NA, add = TRUE)
  plot(wmap, col = c("#3a78c2", "#7fc97f"), breaks = c(0.5, 1.5, 2.5), legend = FALSE, axes = FALSE, add = TRUE, maxcell = 2e6)
  borders(); scalebar()
  par(mar = c(0, 0, 0, 0)); plot.new()
  legend("center", c("Existing wetland (C-CAP 13-18)", if (UNDEV) "Converted in the WRS (classes 5-9, undeveloped land)" else "Wetland potential converted in the WRS (classes 5-9)"), fill = c("#3a78c2", "#7fc97f"),
         border = NA, bty = "n", horiz = TRUE, cex = 0.8)
}), caption = sprintf("Figure 2. Existing wetland areas and the areas converted in the WRS (%s) across the %d HCFCD watersheds.", WRS_DEF, nZ))

# ------------------------------------------------------------------ Figure 3. 1996-2021 transitions (two-column Sankey)
CN <- c(`6` = "Cultivated Land", `7` = "Pasture/Hay", `8` = "Grassland", `9` = "Deciduous Forest", `10` = "Evergreen Forest",
        `11` = "Mixed Forest", `12` = "Scrub/Shrub", `19` = "Unconsolidated Shore", `20` = "Bare Land", `21` = "Open Water",
        `22` = "Aquatic Bed", `23` = "Aquatic Bed")
grp <- function(code) ifelse(code %in% 2:5, "Development", ifelse(code %in% 13:18, "Wetlands", CN[as.character(code)]))
lcc$g_from <- grp(lcc$from); lcc$g_to <- grp(lcc$to)
tr <- aggregate(km2 ~ g_from + g_to, lcc[lcc$g_from != lcc$g_to, ], sum)
tot_change <- sum(tr$km2); thr <- 10
tr <- tr[tr$km2 >= thr, ]; tr <- tr[order(-tr$km2), ]
NCOL <- c(Wetlands = "#5b9bd5", `Evergreen Forest` = "#2e8b57", `Deciduous Forest` = "#7fc97f", `Mixed Forest` = "#8dd3c7",
          `Pasture/Hay` = "#f0b36e", Grassland = "#b8d98a", `Scrub/Shrub` = "#d4b03a", `Cultivated Land` = "#c3a0e0",
          Development = "#e5958e", `Bare Land` = "#b7a596", `Open Water` = "#2b6cb0", `Unconsolidated Shore` = "#e8d6a8", `Aquatic Bed` = "#7fb3d5")
sankey <- function(tr) {
  L <- tapply(tr$km2, tr$g_from, sum); L <- L[order(-L)]; R <- tapply(tr$km2, tr$g_to, sum); R <- R[order(-R)]
  tot <- sum(tr$km2); gap <- 0.02 * tot; H <- tot + gap * max(length(L), length(R))
  pos <- function(v) { top <- H - c(0, cumsum(v + gap))[seq_along(v)]; m <- cbind(top, top - v); rownames(m) <- names(v); m }
  pl <- pos(L); pr <- pos(R); x0 <- 0.25; x1 <- 0.75; w <- 0.02
  plot(NA, xlim = c(0, 1), ylim = c(0, H * 1.06), axes = FALSE, xlab = "", ylab = "")
  offL <- setNames(pl[, 1], rownames(pl)); offR <- setNames(pr[, 1], rownames(pr))
  for (i in seq_len(nrow(tr))) {
    a <- tr$g_from[i]; b <- tr$g_to[i]; v <- tr$km2[i]
    ya <- c(offL[a], offL[a] - v); yb <- c(offR[b], offR[b] - v); offL[a] <- offL[a] - v; offR[b] <- offR[b] - v
    t <- seq(0, 1, length.out = 60); s <- (1 - cos(pi * t)) / 2; xs <- x0 + w + (x1 - x0 - w) * t
    polygon(c(xs, rev(xs)), c(ya[1] + (yb[1] - ya[1]) * s, rev(ya[2] + (yb[2] - ya[2]) * s)),
            col = adjustcolor(NCOL[a], 0.45), border = NA)
  }
  spread <- function(y) { d <- strheight("M", cex = 0.8) * 1.5; o <- order(y); z <- y[o]
    for (j in seq_along(z)[-1]) z[j] <- max(z[j], z[j - 1] + d); y[o] <- z; y }   # keep labels of thin bars apart
  yl <- spread(rowMeans(pl)); yr <- spread(rowMeans(pr))
  for (k in rownames(pl)) { rect(x0, pl[k, 2], x0 + w, pl[k, 1], col = NCOL[k], border = "white"); text(x0 - 0.01, yl[k], k, adj = 1, cex = 0.8) }
  for (k in rownames(pr)) { rect(x1, pr[k, 2], x1 + w, pr[k, 1], col = NCOL[k], border = "white")
    if (abs(yr[k] - mean(pr[k, ])) > 1e-9) segments(x1 + w + 0.002, mean(pr[k, ]), x1 + w + 0.012, yr[k], col = "grey50", lwd = 0.6)
    text(x1 + w + 0.015, yr[k], k, adj = 0, cex = 0.8) }
  text(x0 + w / 2, H * 1.04, "1996", cex = 1.3); text(x1 + w / 2, H * 1.04, "2021", cex = 1.3)
}
figs$f3 <- list(file = PNG("fig03_landcover_transitions", 7, 4.6, { par(mar = c(0.5, 0.5, 0.5, 0.5)); sankey(tr) }),
  caption = sprintf("Figure 3. Major land-cover transitions across the HCFCD watersheds between 1996 and 2021 (NOAA C-CAP). Ribbon width is proportional to the area undergoing each transition. Developed classes are aggregated as Development and palustrine and estuarine wetland classes as Wetlands. Only transitions >= %d km² are shown; the %d transitions shown account for %s km², or %s%% of the %s km² of grouped land-cover change.",
    thr, nrow(tr), fmt(sum(tr$km2), 1), fmt(sum(tr$km2) / tot_change * 100, 1), fmt(tot_change, 1)))
tabs$t3tr <- tr

# ------------------------------------------------------------------ Figure 4. retention maps
figs$f4 <- list(file = PNG("fig04_retention_maps", 7.5, 5.6, {
  layout(rbind(matrix(1:6, 2, byrow = TRUE), 7), heights = c(4, 4, 1)); par(oma = c(0, 2, 1.6, 0))
  for (sn in c("BAU", "WRS")) for (st in ST) {
    par(mar = c(0.2, 0.2, 0.2, 0.2)); map_frame(); plot(outline, col = "grey90", border = NA, add = TRUE)
    plot(ret[[paste0(sn, "_", st)]], col = YLGN, range = c(0, 1), legend = FALSE, axes = FALSE, add = TRUE, maxcell = 1.5e6)
    borders(lwd = 0.5); box(col = "grey40")
    if (sn == "BAU") mtext(SL[st], 3, line = 0.3, cex = 0.85)
    if (st == ST[1]) mtext(c(BAU = "Baseline (BAU)", WRS = "Wetland Restoration (WRS)")[sn], 2, line = 0.4, cex = 0.8)
    if (sn == "WRS" && st == ST[1]) scalebar()
  }
  colorbar(YLGN, "Low (0)", "High (1)", "Water retention")
}), caption = paste0("Figure 4. Spatial distribution of modeled runoff retention under Business as Usual (BAU) and Wetland Restoration Scenario (WRS: ", WRS_DEF, ") land cover for the 1-, 100- and 500-year 1-h design storms. Pixel values are the runoff-retention index (0-1). Red lines are HCFCD watershed boundaries."))

# ------------------------------------------------------------------ Figure 5. KDE and ECDF
wmed <- function(x, w) x[which(cumsum(w) / sum(w) >= 0.5)[1]]
ks <- c()
figs$f5 <- list(file = PNG("fig05_retention_distributions", 7.5, 5, {
  par(mfrow = c(2, 3), mar = c(3.2, 3.4, 1.8, 0.6), mgp = c(2, 0.6, 0), oma = c(0, 0, 0, 0))
  cl <- c(BAU = "#7a7a7a", WRS = "#1a9a1a")
  dens <- lapply(ST, function(st) lapply(c(BAU = "BAU", WRS = "WRS"), function(sn) { h <- hist[hist$scenario == sn & hist$storm == st, ]
    list(x = h$r_milli / 1000, w = h$n, d = density(h$r_milli / 1000, weights = h$n / sum(h$n), bw = 0.012, from = 0, to = 1)) }))
  ym <- max(sapply(dens, function(z) max(sapply(z, function(q) max(q$d$y)))))
  for (i in 1:3) {
    plot(NA, xlim = c(0, 1), ylim = c(0, ym * 1.05), xlab = "", ylab = if (i == 1) "Density" else "", main = paste(SL[ST[i]], "design storm"), cex.main = 0.95)
    for (sn in c("BAU", "WRS")) { q <- dens[[i]][[sn]]; lines(q$d, col = cl[sn], lwd = 2); abline(v = wmed(q$x, q$w), col = cl[sn], lty = 2) }
    mtext(paste0(letters[i], "."), 3, line = -1.3, adj = 0.03, font = 2)
    if (i == 1) legend("topleft", c("BAU", "WRS", "Median"), col = c(cl, "black"), lty = c(1, 1, 2), lwd = c(2, 2, 1), bty = "n", cex = 0.8, inset = c(0.06, 0.08))
  }
  for (i in 1:3) {
    plot(NA, xlim = c(0, 1), ylim = c(0, 1), xlab = "Water retention", ylab = if (i == 1) "Proportion of pixels" else "")
    abline(h = seq(0.2, 0.8, 0.2), col = "grey85", lty = 3); E <- list()
    for (sn in c("BAU", "WRS")) { q <- dens[[i]][[sn]]; E[[sn]] <- cumsum(q$w) / sum(q$w); lines(q$x, E[[sn]], type = "s", col = cl[sn], lwd = 2) }
    ks[ST[i]] <- max(abs(E$BAU - E$WRS)); mtext(paste0(letters[i + 3], "."), 3, line = -1.3, adj = 0.03, font = 2)
    text(0.98, 0.06, sprintf("KS D = %.3f", ks[ST[i]]), adj = 1, cex = 0.8)
  }
}))
pooled <- sapply(ST, function(st) sapply(c("BAU", "WRS"), function(sn) { h <- hist[hist$scenario == sn & hist$storm == st, ]; sum(as.numeric(h$r_milli) * h$n) / sum(as.numeric(h$n)) / 10 }))
figs$f5$caption <- sprintf("Figure 5. Distribution of modeled pixel-level runoff retention under BAU and WRS for the 1-, 100- and 500-year design storms (N = %s valid terrestrial pixels per scenario). Panels a-c show kernel density estimates with dashed lines at scenario medians; panels d-f show empirical cumulative distribution functions. Mean retention rose from %s%% to %s%%, %s%% to %s%% and %s%% to %s%%; the largest ECDF separation (Kolmogorov-Smirnov D) was %.3f, %.3f and %.3f.",
  fmt(sum(hist$n[hist$scenario == "BAU" & hist$storm == ST[1]]), 0), fmt(pooled[1, 1]), fmt(pooled[2, 1]), fmt(pooled[1, 2]), fmt(pooled[2, 2]), fmt(pooled[1, 3]), fmt(pooled[2, 3]), ks[1], ks[2], ks[3])

# ------------------------------------------------------------------ Table 2. existing / potential / OR
t2 <- shares[order(-shares$OR_pp), ]
t2d <- data.frame(Name = short(t2$zone), `Existing Wetlands (%)` = fmt(t2$existing_pct, 0), `Potential Wetlands (%)` = fmt(t2$potential_pct, 0),
                  `Difference (percentage points)` = fmt(t2$OR_pp, 0), check.names = FALSE)
msd <- function(x, u = "%") sprintf("%s ± %s%s", fmt(mean(x)), fmt(sd(x)), u)
t2d <- rbind(t2d, data.frame(Name = "Average (± Standard Deviation)", `Existing Wetlands (%)` = msd(t2$existing_pct), `Potential Wetlands (%)` = msd(t2$potential_pct),
                             `Difference (percentage points)` = msd(t2$OR_pp, " percentage points"), check.names = FALSE))
t2note <- "Shares are percentages of land with soil data (open water excluded)."
if (UNDEV) {   # upper-bound comparison: the paper's original scenario, which also converts developed land
  sc_all <- rd("01_scenarios.csv"); full <- sc_all[sc_all$scenario == "WRS_full" & sc_all$storm == ST[1], ]
  orf <- full$OR_pp[match(t2$zone, full$zone)]
  t2d$`Difference if developed land is also converted (pp)` <- c(fmt(orf, 0), msd(orf, " percentage points"))
  t2note <- paste(t2note, "Potential wetlands and Difference use undeveloped land only (the main scenario); the last column is the original, upper-bound scenario that also converts developed land.")
}
tabs$t2 <- list(title = sprintf("Table 2. Existing and potential wetland cover and Opportunity for Restoration across the %d HCFCD watersheds.", nZ), df = t2d,
  note = t2note)

# ------------------------------------------------------------------ Figure 6. runoff cut and avoided runoff volume
# (replaces the equivalent 1-ft flooded area, which is runoff depth / 304.8 mm and so adds nothing to the runoff cut)
e <- scn[scn$scenario == MAIN & scn$storm %in% ST, ]
if (!"V_avoided_Mm3" %in% names(e)) stop("01_scenarios.csv has no runoff volume columns: re-run the notebook (1-ft metric retired)")
BLUES <- colorRampPalette(c("#f7fbff", "#c6dbef", "#6baed6", "#2171b5", "#08306b"))(100)
cmax <- ceiling(max(e$runoff_cut_pct) / 5) * 5; vmax <- ceiling(max(e$V_avoided_Mm3) * 2) / 2
tot <- sapply(ST, function(st) { x <- e[e$storm == st, ]; c(bau = sum(x$V_bau_Mm3), wrs = sum(x$V_wrs_Mm3), avoided = sum(x$V_avoided_Mm3)) })
land_km2 <- with(e[e$storm == ST[2], ], sum(V_bau_Mm3 / Q_bau_mm * 1000))   # modelled land (valid pixels), km2
dep <- tot / land_km2 * 1000                                                 # Mm3 / km2 -> mm (pixel-mean depth)
cut_pct <- (tot["bau", ] - tot["wrs", ]) / tot["bau", ] * 100
figs$f6 <- list(file = PNG("fig06_runoff_cut_volume_maps", 7.5, 6.0, {
  layout(rbind(1:3, 4, 5:7, 8), heights = c(4, 1, 4, 1)); par(oma = c(0, 2, 1.6, 0))
  for (st in ST) { par(mar = c(0.2, 0.2, 0.2, 0.2)); x <- e[e$storm == st, ]
    choro(x$runoff_cut_pct[match(zones$zone, x$zone)], YLGN, 0, cmax); box(col = "grey40"); mtext(SL[st], 3, line = 0.3, cex = 0.85)
    if (st == ST[1]) { mtext("Runoff cut", 2, line = 0.4, cex = 0.8); mtext("a.", 3, line = -1.3, adj = 0.03, font = 2) } }
  colorbar(YLGN, "0", sprintf("%d", cmax), "Runoff cut, WRS vs BAU (%)")
  for (st in ST) { par(mar = c(0.2, 0.2, 0.2, 0.2)); x <- e[e$storm == st, ]
    choro(x$V_avoided_Mm3[match(zones$zone, x$zone)], BLUES, 0, vmax); box(col = "grey40")
    if (st == ST[1]) { mtext("Avoided runoff volume", 2, line = 0.4, cex = 0.8); mtext("b.", 3, line = -1.3, adj = 0.03, font = 2); scalebar() } }
  colorbar(BLUES, "0", format(vmax), "Avoided runoff volume (million m³)")
}), caption = sprintf("Figure 6. Runoff reduction across the %d HCFCD watersheds for the 1-, 100- and 500-year design storms: (a) runoff cut, WRS relative to BAU (%%); (b) avoided runoff volume (million m³). Across the region, runoff fell from %s to %s, %s to %s and %s to %s million m³, a cut of %s%%, %s%% and %s%% (on average %s, %s and %s mm less runoff over the %s km² of modelled land). Volumes are runoff generated on each pixel, not routed flow or inundation. These maps replace the equivalent 1-ft flooded area used previously, which is runoff depth divided by 304.8 mm and so carries the same information as the runoff cut.",
  nZ, fmt(tot["bau", 1]), fmt(tot["wrs", 1]), fmt(tot["bau", 2]), fmt(tot["wrs", 2]), fmt(tot["bau", 3]), fmt(tot["wrs", 3]),
  fmt(cut_pct[1]), fmt(cut_pct[2]), fmt(cut_pct[3]), fmt(dep["avoided", 1]), fmt(dep["avoided", 2]), fmt(dep["avoided", 3]), fmt(land_km2, 0)))

# ------------------------------------------------------------------ Figure 7. BR vs OR
# Put each label right, left, above or below its point, whichever first clears all points and earlier labels.
place_labels <- function(x, y, lab, px, py, cex = 0.65, col = "grey25") {
  h <- strheight("M", cex = cex); dx <- strwidth("m", cex = cex); u <- par("usr"); rx <- dx * 0.5; ry <- h * 0.6; done <- list()
  for (i in seq_along(lab)) { w <- strwidth(lab[i], cex = cex)
    cand <- list(c(x[i] + dx, y[i]), c(x[i] - dx - w, y[i]), c(x[i] - w / 2, y[i] + 1.6 * h), c(x[i] - w / 2, y[i] - 1.6 * h),
                 c(x[i] - w / 2, y[i] + 3 * h), c(x[i] - w / 2, y[i] - 3 * h), c(x[i] - dx - w, y[i] - 1.6 * h), c(x[i] + dx, y[i] - 1.6 * h))
    cand <- c(cand, list(c(x[i] - 2 * dx - w, y[i] + 1.6 * h), c(x[i] - 2 * dx - w, y[i] - 3 * h), c(x[i] - w / 2, y[i] - 4.4 * h)))
    bad <- function(c) { l <- c[1]; r <- l + w; b <- c[2] - h / 2; t <- c[2] + h / 2   # Inf if off the plot, else number of clashes
      if (l < u[1] || r > u[2] || b < u[3] || t > u[4]) return(Inf)
      sum(px > l - rx & px < r + rx & py > b - ry & py < t + ry) +
        10 * sum(vapply(done, function(d) l < d[2] && r > d[1] && b < d[4] && t > d[3], TRUE)) }
    sc <- vapply(cand, bad, 0); k <- cand[[which.min(sc)]]
    text(k[1], k[2], lab[i], adj = c(0, 0.5), cex = cex, col = col); done[[i]] <- c(k[1], k[1] + w, k[2] - h / 2, k[2] + h / 2) } }
scatter_fit <- function(xvar, xlab, main, labels_n = 3, d = orbr, xget = function(s) s$OR_pp, bars = FALSE) {
  r2 <- c(); xs <- c(); ys <- c()
  for (st in ST) { s <- d[d$storm == st, ]; xs <- c(xs, xget(s)); ys <- c(ys, s$BR_pp) }
  plot(NA, xlim = c(0, max(xs) * 1.05), ylim = c(0, max(ys) * 1.12), xlab = xlab, ylab = "Benefit of Restoration (WRS - BAU, pp)", main = main, cex.main = 1, font.main = 1)
  grid(col = "grey90", lty = 2)
  for (st in rev(ST)) { s <- d[d$storm == st, ]; x <- xget(s); m <- lm(s$BR_pp ~ x); r2[st] <- summary(m)$r.squared
    xx <- range(x); lines(xx, predict(m, data.frame(x = xx)), col = SCOL[st], lty = 2)
    if (bars && !is.null(wr)) { dx <- (match(st, ST) - 2) * 0.006 * diff(par("usr")[1:2])   # side by side per storm
      segments(x + dx, wget(st, 1, zone = s$zone), x + dx, s$BR_pp, col = adjustcolor(SCOL[st], 0.5), lwd = 1.6) }
    points(x, s$BR_pp, pch = 19, col = SCOL[st], cex = 0.9) }
  r2
}
figs$f7 <- list(file = PNG("fig07_BR_vs_OR", 7.5, 4.4, {
  layout(rbind(1:2, 3), heights = c(6, 0.8)); par(mar = c(3.4, 3.6, 2, 0.8), mgp = c(2.2, 0.6, 0))
  r2 <- scatter_fit("OR_pp", "Opportunity for Restoration (pp)", "a. Benefit vs opportunity", bars = TRUE)
  s <- orbr[orbr$storm == "1h_500yr", ]; top <- head(s[order(-s$OR_pp), ], 3)
  for (i in seq_len(nrow(top))) { z <- top$zone[i]; y <- orbr$BR_pp[orbr$zone == z & orbr$storm %in% ST]; x <- top$OR_pp[i]
    u <- par("usr"); xr <- u[2] - u[1]; yr <- u[4] - u[3]   # ellipse and label sizes follow the axes
    t <- seq(0, 2 * pi, length.out = 80); cy <- mean(range(y)); ry <- diff(range(y)) / 2 + 0.05 * yr; rx <- 0.022 * xr
    col <- c("#1f77b4", "#2ca02c", "#ff7f0e")[i]; lines(x + rx * cos(t), cy + ry * sin(t), lty = 2, col = col)
    w <- strwidth(short(z), cex = 0.75); lx <- min(max(x, u[1] + w / 2), u[2] - w / 2)
    up <- cy + ry + 0.035 * yr; dn <- cy - ry - 0.035 * yr
    ly <- if (i == 3 || up > u[4] - 0.02 * yr) dn else up; if (ly < u[3] + 0.02 * yr) ly <- up
    text(lx, ly, short(z), col = col, cex = 0.75, xpd = NA) }
  # b. efficiency at the 100-year storm: retention gained per percentage point of wetland added, median thresholds
  s <- orbr[orbr$storm == ST[2], ]; mo <- median(s$OR_pp); me <- median(s$BR_per_OR)
  plot(NA, xlim = c(0, max(s$OR_pp) * 1.05), ylim = c(min(s$BR_per_OR) * 0.85, max(s$BR_per_OR) * 1.08), xlab = "Opportunity for Restoration (pp)",
       ylab = "Efficiency, BR / OR (pp per pp of wetland)", main = sprintf("b. Benefit per unit of opportunity (%s)", SL[ST[2]]), cex.main = 1, font.main = 1)
  grid(col = "grey90", lty = 2); abline(v = mo, h = me, col = "grey40", lty = 3)
  points(s$OR_pp, s$BR_per_OR, pch = 21, bg = PRI[s$class_efficiency], col = "grey20", cex = 1.3)
  u <- par("usr"); text(u[2], me, "median", adj = c(1, -0.4), cex = 0.6, col = "grey35"); text(mo, u[4], " median", adj = c(0, 1.4), cex = 0.6, col = "grey35")
  hh <- s[s$class_efficiency == "HH", ]
  place_labels(hh$OR_pp, hh$BR_per_OR, short(hh$zone), s$OR_pp, s$BR_per_OR, cex = 0.65)
  legend("bottomleft", sub("BR$", "efficiency", PRI_LAB[names(PRI)]), pt.bg = PRI, pch = 21, col = "grey20", pt.cex = 1.2, bty = "n", cex = 0.62, y.intersp = 1.1)
  par(mar = c(0, 0, 0, 0)); plot.new()
  legend("center", sprintf("%s rainfall   R² = %.4f", SL[rev(ST)], r2[rev(ST)]), col = SCOL[rev(ST)], pch = 19, bty = "n", horiz = TRUE, cex = 0.8)
}))
figs$f7$caption <- sprintf("Figure 7. Relationship between restoration opportunity and modeled restoration benefit across the %d HCFCD watersheds for the 1-, 100- and 500-year design storms. Dashed lines show linear regressions (R² = %.3f, %.3f and %.3f). Ellipses mark the three watersheds with the highest restoration opportunity. No watershed is more than 20%% open water, so none is excluded. Because BR grows with the area converted, a strong positive relationship is expected by construction.", nZ, r2[ST[1]], r2[ST[2]], r2[ST[3]])
eff2 <- orbr[orbr$storm == ST[2], ]; hhE <- eff2$zone[eff2$class_efficiency == "HH"]
figs$f7$caption <- sub("^Figure 7\\. ", "Figure 7. (a) ", figs$f7$caption)
figs$f7$caption <- paste0(figs$f7$caption, sprintf(" (b) Efficiency, BR per percentage point of wetland added, removes that construction effect: shown for the 100-year storm, it ranges from %s to %s across watersheds. Dotted lines mark the medians; colours give the class with efficiency in place of BR, and labelled watersheds are high on both (%d, against %d with BR itself; Table 9).",
  sprintf("%.2f", min(eff2$BR_per_OR)), sprintf("%.2f", max(eff2$BR_per_OR)), length(hhE), sum(eff2$class_median == "HH")))

# ------------------------------------------------------------------ Figure 8. priority maps
p_own <- function(o) vapply(seq_len(nrow(o)), function(i) { k <- paste0("P_", o$class_median[i], "_mc"); if (k %in% names(o)) o[[k]][i] else NA_real_ }, 0)
UNC_P <- 0.9
uncertain_zones <- function(st) { o <- orbr[orbr$storm == st, ]; o$zone[(!is.na(p_own(o)) & p_own(o) < UNC_P) | o$LOO_changes > 0] }
legend_cats <- function(cols, labs, title) { par(mar = c(0, 0, 0, 0)); plot.new(); text(0.5, 0.92, title, font = 2, cex = 0.85)
  legend("center", labs, fill = cols, border = "grey40", bty = "n", ncol = 2, cex = 0.8, inset = c(0, 0.05)) }
figs$f8 <- list(file = PNG("fig08_priority_maps", 7.5, 3.6, {
  layout(rbind(1:3, 4), heights = c(4, 1.3)); par(oma = c(0, 0, 1.4, 0))
  for (st in ST) { par(mar = c(0.2, 0.2, 0.2, 0.2)); s <- orbr[orbr$storm == st, ]; cl <- s$class_median[match(zones$zone, s$zone)]
    map_frame(); plot(st_geometry(zv), col = PRI[cl], border = "grey35", lwd = 0.5, add = TRUE); plot(outline, add = TRUE, border = "grey20", lwd = 1); box(col = "grey40")
    un <- uncertain_zones(st); if (length(un)) { pt <- st_coordinates(st_point_on_surface(st_geometry(zv)[match(un, zones$zone)]))
      points(pt[, 1], pt[, 2], pch = 21, bg = "white", col = "black", cex = 1.1, lwd = 1.2) }
    mtext(SL[st], 3, line = 0.2, cex = 0.9); if (st == ST[1]) scalebar() }
  legend_cats(PRI, PRI_LAB[names(PRI)], "Restoration priority category")
  legend("bottom", "Category uncertain (Table 9)", pch = 21, pt.bg = "white", col = "black", pt.cex = 1.1, bty = "n", cex = 0.8, inset = c(0, 0.02))
}))
nchg <- sum(sapply(zones$zone, function(z) length(unique(orbr$class_median[orbr$zone == z & orbr$storm %in% ST])) > 1))
figs$f8$caption <- sprintf("Figure 8. Restoration-priority categories across the %d HCFCD watersheds for the 1-, 100- and 500-year design storms (median thresholds; median OR %s pp, median BR %s, %s and %s pp). %s between storms.",
  nZ, fmt(median(orbr$OR_pp[orbr$storm == ST[1]])), fmt(median(orbr$BR_pp[orbr$storm == ST[1]])), fmt(median(orbr$BR_pp[orbr$storm == ST[2]])), fmt(median(orbr$BR_pp[orbr$storm == ST[3]])), if (nchg == 0) "No watershed changes category" else if (nchg == 1) "One watershed changes category" else sprintf("%d watersheds change category", nchg))
unc <- lapply(ST, uncertain_zones)
figs$f8$caption <- paste0(figs$f8$caption, sprintf(" Open circles mark watersheds whose category is uncertain: Monte Carlo probability of keeping it below %s, or a change when any one other watershed is left out (%s; Table 9). All other watersheds keep their category in at least %s%% of Monte Carlo draws.",
  UNC_P, paste(vapply(seq_along(ST), function(i) sprintf("%s: %s", SL[ST[i]], if (length(unc[[i]])) paste(short(unc[[i]]), collapse = ", ") else "none"), ""), collapse = "; "),
  fmt(100 * min(unlist(lapply(ST, function(st) { o <- orbr[orbr$storm == st, ]; q <- p_own(o); q[!o$zone %in% uncertain_zones(st)] }))), 0)))

# Table 6. headline numbers across the wetland curve-number range
if (!is.null(wr)) {
  FS <- c(0, 0.25, 0.5, 1); zn <- unique(wr$zone[wr$zone != WALL])
  row <- function(meas, fun) do.call(rbind, lapply(ST, function(st) { v <- vapply(FS, function(f) fun(st, f), ""); data.frame(Measure = meas, Storm = SL[st], t(v), check.names = FALSE) }))
  t6 <- rbind(row("Runoff cut, whole region (%)", function(st, f) fmt(wget(st, f, "runoff_cut_pct"))),
              row("Mean retention gain, whole region (pp)", function(st, f) fmt(wget(st, f))),
              row("Median watershed BR (pp)", function(st, f) fmt(median(wget(st, f, zone = zn)))),
              row(sprintf("Watersheds keeping their priority class (of %d)", length(zn)), function(st, f) as.character(sum(as.logical(wget(st, f, "class_same_as_table_cn", zn))))))
  names(t6)[3:6] <- c("Table CN = 1 (f = 0)", "f = 0.25", "f = 0.5", "Grassland-like (f = 1)")
  tabs$t6 <- list(title = "Table 6. Headline results across the wetland curve-number range.", df = t6,
    note = sprintf("Existing and restored wetlands move a fraction f of the way from the table value (CN = 1, no runoff) to the grassland curve number on the same soil group (C-CAP class %s). Priority classes use median thresholds; OR does not depend on CN.", info$wet_cn_anchor))
  cut1 <- function(st) wget(st, 1, "runoff_cut_pct"); cut0 <- function(st) wget(st, 0, "runoff_cut_pct")
  figs$f5$caption <- paste0(figs$f5$caption, sprintf(" If wetlands retain only as much as grassland, the regional runoff cut falls from %s%%, %s%% and %s%% to %s%%, %s%% and %s%% (Table 6).",
    fmt(cut0(ST[1])), fmt(cut0(ST[2])), fmt(cut0(ST[3])), fmt(cut1(ST[1])), fmt(cut1(ST[2])), fmt(cut1(ST[3]))))
  figs$f7$caption <- paste0(figs$f7$caption, " In (a), vertical bars run from each point down to its value if wetlands retain only as much as grassland (upper end of the wetland curve-number range).")
  keep1 <- sapply(ST, function(st) sum(as.logical(wget(st, 1, "class_same_as_table_cn", zn))))
  figs$f8$caption <- paste0(figs$f8$caption, sprintf(" If wetlands retain only as much as grassland, %d, %d and %d of %d watersheds keep their category.", keep1[1], keep1[2], keep1[3], length(zn)))
}

# Table 7. effect sizes and watershed-level inference (replaces pixel-level significance tests)
es <- if (file.exists(file.path(RES, "20_effect_sizes.csv"))) rd("20_effect_sizes.csv") else NULL
wi <- if (file.exists(file.path(RES, "21_watershed_inference.csv"))) rd("21_watershed_inference.csv") else NULL
if (!is.null(es) && !is.null(wi)) {
  e <- es[match(ST, es$storm), ]; rng <- function(a, lo, hi) sprintf("%s [%s, %s]", fmt(a), fmt(lo), fmt(hi))
  ks <- setNames(e$ks_D, ST)
  ci <- function(term) { r <- wi[wi$term == term, ]; if (!nrow(r)) return("-"); rng(r$estimate, r$ci_lo, r$ci_hi) }
  pv <- function(p) if (is.na(p)) "" else if (p < 0.001) "Holm p < 0.001" else sprintf("Holm p = %.3f", p)
  reg <- data.frame(Measure = c("Mean retention gain, whole region, pp [Monte Carlo 5-95%]", "Runoff cut, whole region, % [Monte Carlo 5-95%]",
                                "Mean retention gain if wetlands act like grassland (pp)", "Runoff cut if wetlands act like grassland (%)",
                                "Largest ECDF gap between BAU and WRS (KS D, descriptive)",
                                "Mean watershed BR, pp [95% CI, cluster bootstrap]"), check.names = FALSE)
  for (i in seq_along(ST)) reg[[SL[ST[i]]]] <- c(rng(e$BR_pp[i], e$BR_mc_p05[i], e$BR_mc_p95[i]), rng(e$runoff_cut_pct[i], e$cut_mc_p05[i], e$cut_mc_p95[i]),
    fmt(e$BR_wetlands_as_grass[i]), fmt(e$cut_wetlands_as_grass[i]), sprintf("%.3f", e$ks_D[i]),
    ci(paste0("mean BR (cluster bootstrap), ", ST[i])))
  cst <- function(x, y) { r <- wi[wi$term == paste(x, "minus", y), ]; if (!nrow(r)) return("-")
    paste0(rng(r$estimate, r$ci_lo, r$ci_hi), "; ", sub("Holm p", "p", pv(r$p_holm))) }
  sdb <- wi$estimate[wi$term == "SD between watersheds"]; sdr <- wi$estimate[wi$term == "SD residual"]
  t7 <- rbind(reg, setNames(data.frame(c("Change in mean watershed BR from the previous storm, pp [95% CI]; Holm p", "Change in mean watershed BR from the 1-year storm, pp [95% CI]; Holm p"),
    sapply(seq_along(ST), function(i) c(if (i == 1) "-" else cst(ST[i], ST[i - 1]), if (i == 1) "-" else cst(ST[i], ST[1]))), check.names = FALSE), names(reg)))
  tabs$t7 <- list(title = "Table 7. Effect sizes and watershed-level inference (in place of pixel-level significance tests).", df = t7,
    note = sprintf("Pixels are not independent samples (neighbouring pixels share land cover, soil and rainfall), so pixel-level p-values are not reported. Region-wide values are exact (computed from count tables). Bracketed ranges are the 5th-95th percentiles of %s Monte Carlo draws of the curve numbers; they are asymmetric because wetland curve numbers can only rise from the table value (CN = 1) toward grassland. KS D is the largest gap between the BAU and WRS cumulative distributions (Figure 5) and is descriptive only. Watershed rows treat each of the %d HCFCD watersheds as one unit. Means use a cluster bootstrap that resamples whole watersheds (2,000 resamples). Storm contrasts come from BR ~ storm + (1 | watershed) fitted to all %d design storms (Satterthwaite degrees of freedom), with Bonferroni-adjusted 95%% intervals and Holm-adjusted p-values over all %d storm pairs. Between-watershed SD %s pp, within-watershed SD %s pp.",
      fmt(if (is.null(info$draws)) 1000 else info$draws, 0), nZ, length(unique(es$storm)), sum(grepl(" minus ", wi$term)), fmt(sdb), fmt(sdr)))
}
figs$f5$caption <- sub("the largest ECDF separation \\(Kolmogorov-Smirnov D\\) was ([0-9.]+), ([0-9.]+) and ([0-9.]+)\\.",
  sprintf("the largest ECDF separation (Kolmogorov-Smirnov D, descriptive only) was %.3f, %.3f and %.3f.", ks[1], ks[2], ks[3]), figs$f5$caption)

# Table 8. short (1-h) vs long-duration (24-h) design storms (replaces the "Harvey-type" framing of the 1-h 500-yr storm)
L8 <- c("1h_100yr" = "1-h 100-year", "1h_500yr" = "1-h 500-year", "24h_100yr" = "24-h 100-year", "24h_500yr" = "24-h 500-year")
zd <- if (file.exists(file.path(RES, "12_zone_depths_pfds.csv"))) rd("12_zone_depths_pfds.csv") else NULL
if (!is.null(es) && !is.null(wi) && all(names(L8) %in% es$storm) && all(names(L8) %in% orbr$storm)) {
  S8 <- names(L8); crit <- rd("09_criteria.csv"); ref <- orbr[orbr$storm == "1h_100yr", ]
  col8 <- function(st) {
    e8 <- es[es$storm == st, ]; o <- orbr[orbr$storm == st, ]; o <- o[match(ref$zone, o$zone), ]
    sm <- scn[scn$scenario == MAIN & scn$storm == st, ]; sf <- scn[scn$scenario == "WRS_full" & scn$storm == st, ]
    cr <- crit[crit$storm == st, ]; ctr <- wi[wi$term == paste(st, "minus 1h_100yr"), ]
    c(if (is.null(zd)) "-" else sprintf("%s-%s", fmt(min(zd[[st]]), 0), fmt(max(zd[[st]]), 0)),
      sprintf("%s \u2192 %s", fmt(e8$R_bau_pct), fmt(e8$R_wrs_pct)),
      sprintf("%s [%s, %s]", fmt(e8$runoff_cut_pct), fmt(e8$cut_mc_p05), fmt(e8$cut_mc_p95)),
      fmt(sum(sm$V_avoided_Mm3)), fmt(e8$cut_wetlands_as_grass), fmt(sf$landscape_cut_pct[1]),
      fmt(median(o$BR_pp)), ci(paste0("mean BR (cluster bootstrap), ", st)),
      if (nrow(ctr)) paste0(rng(ctr$estimate, ctr$ci_lo, ctr$ci_hi), "; ", sub("Holm p", "p", pv(ctr$p_holm))) else "-",
      sprintf("%.2f", cor(rank(o$BR_pp), rank(ref$BR_pp))), as.character(sum(o$class_median == ref$class_median)),
      as.character(sum(o$class_median == "HH")), sprintf("%d of %d", sum(as.logical(cr$pass)), nrow(cr)))
  }
  t8 <- data.frame(Measure = c("Rainfall depth across watersheds (mm)", "Mean pixel retention, BAU \u2192 WRS (%)",
    "Runoff cut, whole region, % [Monte Carlo 5-95%]", "Avoided runoff volume (million m³)",
    "Runoff cut if wetlands act like grassland (%)", "Runoff cut, full WRS incl. developed land (upper bound, %)",
    "Median watershed BR (pp)", "Mean watershed BR, pp [95% CI, cluster bootstrap]",
    "Mean watershed BR minus 1-h 100-year, pp [95% CI]; Holm p", "Rank correlation of watershed BR with 1-h 100-year (Spearman)",
    sprintf("Watersheds in the same priority class as 1-h 100-year (of %d)", nrow(ref)), "High OR / High BR watersheds",
    "Pre-specified robustness criteria passed"), check.names = FALSE)
  for (st in S8) t8[[L8[st]]] <- col8(st)
  t8$`1-h 100-year`[c(9, 10, 11)] <- "-"
  tabs$t8 <- list(title = "Table 8. Short (1-h) and long-duration (24-h) design storms.", df = t8,
    note = sprintf("Rainfall depths are NOAA Atlas 14 values queried for each watershed. All storms use the same curve-number model, a single event with no routing, infiltration recovery or antecedent wetting between bursts, so the 24-h storms test whether the conclusions hold for long-duration rainfall; they do not represent a multi-day event such as Hurricane Harvey (2017). Monte Carlo ranges are one-sided, as in Table 7: wetland curve numbers can only rise toward grassland, and long storms are the most sensitive to that. Priority classes use median OR and BR thresholds; OR does not depend on the storm. Contrasts come from the watershed mixed model in Table 7 (Bonferroni 95%% intervals, Holm p over all %d storm pairs).", sum(grepl(" minus ", wi$term))))
}

# Table 9. priority-class probabilities per watershed (100-year storm)
if (all(c("P_HH_mc", "LOO_changes", "P_HH_bootstrap") %in% names(orbr))) {
  o <- orbr[orbr$storm == ST[2], ]; o$p_own <- p_own(o)
  o <- o[order(match(o$class_median, c("HH", "HL", "LH", "LL")), -o$BR_pp), ]
  keep_st <- vapply(o$zone, function(z) sum(orbr$class_median[orbr$zone == z & orbr$storm %in% ST] == o$class_median[o$zone == z]), 0)
  t9 <- data.frame(Watershed = short(o$zone), `OR (pp)` = fmt(o$OR_pp), `BR (pp)` = fmt(o$BR_pp), `BR / OR` = sprintf("%.2f", o$BR_per_OR),
    Class = o$class_median, `P(same class), Monte Carlo` = sprintf("%.2f", o$p_own), `P(HH), Monte Carlo` = sprintf("%.2f", o$P_HH_mc),
    `P(HH), watershed bootstrap` = sprintf("%.2f", o$P_HH_bootstrap), `Leave-one-out: class kept (of %d)` = as.character(nZ - 1 - o$LOO_changes),
    `Storms with same class (of 3)` = as.character(keep_st), `Class, tercile thresholds` = o$class_tercile, `Class, efficiency (BR / OR)` = o$class_efficiency, check.names = FALSE)
  names(t9)[9] <- sprintf("Leave-one-out: class kept (of %d)", nZ - 1)
  tabs$t9 <- list(title = sprintf("Table 9. Robustness of the restoration-priority category for each of the %d HCFCD watersheds (100-year storm).", nZ), df = t9,
    bold = which(o$class_median == "HH"),
    note = sprintf("Class uses median OR and BR thresholds. Monte Carlo: share of %s curve-number draws in which the watershed keeps its class or is HH (OR is fixed; BR and its median are recomputed in each draw). Watershed bootstrap: share of %s resamples of the %d watersheds in which the watershed is above both resampled medians. Leave-one-out: number of the %d single-watershed removals after which its class (recomputed medians) is unchanged. Tercile: high means the top third. Efficiency: BR / OR in place of BR, which removes the dependence of BR on the area converted.",
      fmt(if (is.null(info$draws)) 1000 else info$draws, 0), fmt(1000, 0), nZ, nZ - 1))
}

# Table 10. curve numbers before and after conversion (main scenario), from 22_cn_before_after.csv
if (file.exists(file.path(RES, "22_cn_before_after.csv"))) {
  cc <- rd("22_cn_before_after.csv"); cc <- cc[cc$scenario == MAIN, ]; cc$source_code <- as.character(cc$source_code)
  cls <- cc[cc$soil_group == "all" & cc$source_code != "all", ]; cls <- cls[order(-cls$area_km2), ]
  per_soil <- function(code, col) { x <- cc[cc$source_code == code & cc$soil_group %in% c("A", "B", "C", "D"), ]
    paste(vapply(c("A", "B", "C", "D"), function(g) { v <- x[[col]][x$soil_group == g]; if (length(v)) fmt(v, 0) else "-" }, ""), collapse = " / ") }
  row10 <- function(x, name) data.frame(`Land cover before conversion` = name, `Area converted (km²)` = fmt(x$area_km2, 1),
    `Share of converted area (%)` = fmt(x$share_of_converted_pct, 1),
    `CN before, soil A / B / C / D` = if (x$source_code == "all") "-" else per_soil(x$source_code, "cn_before"),
    `Mean CN before` = fmt(x$cn_before, 1), `Mean CN after (table)` = fmt(x$cn_after, 1),
    `Mean CN after, halfway to grassland` = fmt(x$cn_after_f05, 1), `Mean CN after, grassland-like` = fmt(x$cn_after_grassland, 1), check.names = FALSE)
  tot <- cc[cc$source_code == "all" & cc$soil_group == "all", ]
  t10 <- do.call(rbind, c(lapply(seq_len(nrow(cls)), function(i) row10(cls[i, ], cls$source_name[i])), list(row10(tot, "All converted pixels"))))
  hs <- cc[cc$source_code == "all" & cc$soil_group %in% c("A", "B", "C", "D"), ]; hs <- hs[order(hs$soil_group), ]
  tabs$t10 <- list(title = sprintf("Table 10. Curve numbers before and after conversion to wetland (%s scenario).", if (UNDEV) "undeveloped-only" else "full"), df = t10, bold = nrow(t10),
    note = sprintf("Curve numbers are from the OpenNSPECT table used in the original study; dual hydrologic groups are resolved to the drained group (B/D to B, C/D to C, A/D to A). Means are over converted pixels (30 m). Restored wetlands take the wetland CN of the table on every soil group; the last two columns move it halfway and all the way to the grassland CN on the same soil group (Table 6). Converted pixels by soil group: %s. Mean CN after conversion by soil group, grassland-like: %s.",
      paste(sprintf("%s %s%%", hs$soil_group, fmt(hs$share_of_converted_pct, 0)), collapse = ", "),
      paste(sprintf("%s %s", hs$soil_group, fmt(hs$cn_after_grassland, 0)), collapse = ", ")))
}

# ================================================================== socioeconomic analogues
tabs$t3 <- list(title = "Table 3. Data sources used for the community-scale (socioeconomic) analysis.",
  df = data.frame(`Layer/Data` = c("Census geography", "Population and households", "Social vulnerability", "Flood insurance claims", "Buyouts (proxy)"),
    Source = c("U.S. Census Bureau TIGER/Line 2022 block groups", "American Community Survey 2018-2022 5-year estimates (tables B01003, B03002, B19013, B25003)",
               "CDC/ATSDR Social Vulnerability Index (SVI) 2022, Texas ranking", "FEMA OpenFEMA NFIP Redacted Claims (v3)", "Harris County Appraisal District parcels owned by HCFCD (subdivision lots)"),
    `Role in analysis` = c("Block groups rasterized onto the model grid; retention gain computed per block group from its pixels",
               "Residents, race/ethnicity, median household income and tenure for weighting and group comparisons",
               "Overall percentile (RPL_THEMES) of each tract assigned to its block groups; >= 0.75 = high vulnerability",
               sprintf("Past insured flood losses; %s claims located to a block group (2010 IDs split to 2020 by land area)", fmt(sum(expo$claims[expo$storm == ST[2]]), 0)),
               sprintf("%s lots as the locations of past buyouts; FEMA HMA acquisitions are located only by ZIP code", fmt(nrow(lots), 0))), check.names = FALSE),
  note = "Retention gain is local runoff generation, not flood depth or damage. Block-group values are averages; ACS margins of error are not propagated.")

# Table 4. watershed socioeconomic profile
p <- merge(prof, targ[, c("zone", "pop_share_svi_75", "claims_per_1000_res", "BR_pp", "class_median", "double_priority")], by = "zone")
p <- p[order(-p$BR_pp), ]
t4d <- data.frame(Name = short(p$zone), Residents = fmt(p$population, 0), `Median household income ($)` = fmt(p$income_mean, 0),
                  `Minority (%)` = fmt(p$minority_pct, 0), `Renters (%)` = fmt(p$renter_pct, 0), SVI = fmt(p$svi_mean, 2),
                  `Residents in high-SVI tracts (%)` = fmt(p$pop_share_svi_75, 0), `NFIP claims per 1,000 residents` = fmt(p$claims_per_1000_res, 1),
                  `Buyout lots` = fmt(p$buyout_lots, 0), `BR, 100-yr (pp)` = fmt(p$BR_pp, 1), `BR if wetlands act like grassland (pp)` = if (is.null(wr)) "" else fmt(wget(ST[2], 1, zone = p$zone), 1), `Priority class` = p$class_median, check.names = FALSE)
ms2 <- function(x, d = 1) sprintf("%s ± %s", fmt(mean(x, na.rm = TRUE), d), fmt(sd(x, na.rm = TRUE), d))
t4d <- rbind(t4d, data.frame(Name = "Average (± Standard Deviation)", Residents = ms2(p$population, 0), `Median household income ($)` = ms2(p$income_mean, 0),
  `Minority (%)` = ms2(p$minority_pct, 0), `Renters (%)` = ms2(p$renter_pct, 0), SVI = ms2(p$svi_mean, 2), `Residents in high-SVI tracts (%)` = ms2(p$pop_share_svi_75, 0),
  `NFIP claims per 1,000 residents` = ms2(p$claims_per_1000_res, 1), `Buyout lots` = ms2(p$buyout_lots, 0), `BR, 100-yr (pp)` = ms2(p$BR_pp, 1), `BR if wetlands act like grassland (pp)` = if (is.null(wr)) "" else ms2(wget(ST[2], 1, zone = p$zone), 1), `Priority class` = "", check.names = FALSE))
tabs$t4 <- list(title = sprintf("Table 4. Socioeconomic profile of the %d HCFCD watersheds, ordered by Benefit of Restoration for the 100-year storm.", nZ), df = t4d, bold = which(p$double_priority %in% c(TRUE, "TRUE")),
  note = "Population-weighted means of block-group values (income: mean of block-group medians). Minority = all residents except non-Hispanic White. Bold: high-priority (HH) watersheds with above-median SVI. BR if wetlands act like grassland: existing and restored wetlands retain no more than grassland on the same soil (upper end of the wetland curve-number range).")

# Figure 9. block-group maps
B100 <- bgd[bgd$storm == "1h_100yr", ]; bgv <- st_transform(bgg, crs(wmap)); bgv <- merge(bgv, B100, by = "GEOID")
bgv <- bgv[bgv$frac_in > 0 & !is.na(bgv$BR_pp), ]
bgv <- suppressWarnings(st_intersection(bgv, outline))
SVIP <- colorRampPalette(c("#fff5eb", "#fdd0a2", "#fd8d3c", "#d94801", "#7f2704"))(100)
CLP <- colorRampPalette(c("#f7f4f9", "#d4b9da", "#c994c7", "#dd1c77", "#67001f"))(100)
bgmap <- function(v, pal, lo, hi) { k <- pmin(pmax(round((v - lo) / (hi - lo) * 99) + 1, 1), 100); k[is.na(k)] <- NA
  map_frame(); plot(st_geometry(bgv), col = ifelse(is.na(k), "grey85", pal[k]), border = NA, add = TRUE); borders(col = "grey30", lwd = 0.5); box(col = "grey40") }
cl100 <- bgv$claims_n * bgv$frac_in / pmax(bgv$hh_in, 1) * 100; cl_hi <- ceiling(quantile(cl100, 0.95, na.rm = TRUE))
br_hi <- max(1, ceiling(quantile(bgv$BR_pp, 0.98, na.rm = TRUE) / 5) * 5)   # colour range follows the data
lxy <- st_as_sf(lots, coords = c("x", "y"), crs = st_crs(bgv))
figs$f9 <- list(file = PNG("fig09_community_maps", 7.5, 7.6, {
  layout(matrix(1:8, 4, byrow = TRUE), heights = c(4, 0.75, 4, 0.75))
  par(mar = c(0.2, 0.2, 1.4, 0.2)); bgmap(bgv$svi, SVIP, 0, 1); mtext("a. Social vulnerability (SVI)", 3, 0.2, adj = 0.02, cex = 0.8, font = 2); scalebar()
  par(mar = c(0.2, 0.2, 1.4, 0.2)); bgmap(bgv$BR_pp, YLGN, 0, br_hi); mtext("b. Local retention gain, 100-year (pp)", 3, 0.2, adj = 0.02, cex = 0.8, font = 2)
  colorbar(SVIP, "0 (least)", "1 (most)", "SVI percentile (Texas)", x = c(0.15, 0.85)); colorbar(YLGN, "0", paste0(br_hi, "+"), "BR (pp)", x = c(0.15, 0.85))
  par(mar = c(0.2, 0.2, 1.4, 0.2)); bgmap(cl100, CLP, 0, cl_hi); mtext("c. NFIP claims per 100 households", 3, 0.2, adj = 0.02, cex = 0.8, font = 2)
  par(mar = c(0.2, 0.2, 1.4, 0.2)); map_frame(); plot(outline, col = "grey95", border = NA, add = TRUE); borders(col = "grey30", lwd = 0.5)
  plot(st_geometry(lxy), add = TRUE, pch = 16, cex = 0.25, col = adjustcolor("#c0392b", 0.6)); box(col = "grey40"); mtext("d. Buyout lots (HCFCD-owned)", 3, 0.2, adj = 0.02, cex = 0.8, font = 2)
  colorbar(CLP, "0", paste0(cl_hi, "+"), "Claims per 100 households", x = c(0.15, 0.85))
  par(mar = c(0, 0, 0, 0)); plot.new(); legend("center", sprintf("%s lots", fmt(nrow(lots), 0)), pch = 16, col = "#c0392b", bty = "n", cex = 0.8)
}), caption = sprintf("Figure 9. Community context across the HCFCD watersheds by census block group: (a) CDC/ATSDR SVI 2022 (Texas percentile of the tract), (b) modeled local retention gain for the 100-year storm, (c) NFIP flood-insurance claims per 100 households, and (d) HCFCD-owned subdivision lots used as a proxy for buyouts. Grey lines are watershed boundaries."))

# Figure 10. distribution of local gain across residents by SVI quintile (KDE + ECDF)
wtile <- function(x, w, k = 5) { g <- rep(NA_integer_, length(x)); ok <- which(!is.na(x) & w > 0); o <- ok[order(x[ok])]
  cw <- cumsum(w[o]) / sum(w[o]); g[o] <- pmin(k, floor((cw - w[o] / (2 * sum(w[o]))) * k) + 1L); g }
QC <- c("#fdd49e", "#fc8d59", "#e34a33", "#b30000", "#4d0000"); QL <- c("Q1 least vulnerable", "Q2", "Q3", "Q4", "Q5 most vulnerable")
figs$f10 <- list(file = PNG("fig10_benefit_distribution_by_svi", 7.5, 5, {
  par(mfrow = c(2, 3), mar = c(3.2, 3.4, 1.8, 0.6), mgp = c(2, 0.6, 0))
  D <- lapply(ST, function(st) { s <- bgd[bgd$storm == st & bgd$w > 0 & !is.na(bgd$BR_pp) & !is.na(bgd$svi), ]; s$q <- wtile(s$svi, s$w); s })
  xm <- max(sapply(D, function(s) quantile(s$BR_pp, 0.995))); xm <- ceiling(xm / 10) * 10
  dd <- lapply(D, function(s) lapply(1:5, function(k) { i <- s$q == k; density(s$BR_pp[i], weights = s$w[i] / sum(s$w[i]), from = 0, to = xm, bw = 2.5) }))
  ym <- max(sapply(dd, function(z) max(sapply(z, function(q) max(q$y)))))
  for (i in 1:3) { plot(NA, xlim = c(0, xm), ylim = c(0, ym * 1.05), xlab = "", ylab = if (i == 1) "Density (residents)" else "", main = paste(SL[ST[i]], "design storm"), cex.main = 0.95)
    for (k in 1:5) { lines(dd[[i]][[k]], col = QC[k], lwd = 1.8); s <- D[[i]][D[[i]]$q == k, ]; o <- order(s$BR_pp); abline(v = s$BR_pp[o][which(cumsum(s$w[o]) / sum(s$w) >= .5)[1]], col = QC[k], lty = 2) }
    mtext(paste0(letters[i], "."), 3, line = -1.3, adj = 0.97, font = 2)
    if (i == 1) legend("topright", c(QL, "Median"), col = c(QC, "black"), lty = c(rep(1, 5), 2), lwd = c(rep(1.8, 5), 1), bty = "n", cex = 0.7, inset = c(0.02, 0.1)) }
  for (i in 1:3) { plot(NA, xlim = c(0, xm), ylim = c(0, 1), xlab = "Local retention gain (pp)", ylab = if (i == 1) "Proportion of residents" else "")
    abline(h = seq(0.2, 0.8, 0.2), col = "grey85", lty = 3)
    for (k in 1:5) { s <- D[[i]][D[[i]]$q == k, ]; o <- order(s$BR_pp); lines(s$BR_pp[o], cumsum(s$w[o]) / sum(s$w[o]), type = "s", col = QC[k], lwd = 1.8) }
    mtext(paste0(letters[i + 3], "."), 3, line = -1.3, adj = 0.03, font = 2) }
}))
q5 <- ben[ben$storm == "1h_100yr" & grepl("^SVI", ben$dimension), ]; allr <- ben[ben$storm == "1h_100yr" & ben$dimension == "All residents", ]
figs$f10$caption <- sprintf("Figure 10. Distribution of modeled local retention gain across residents by SVI quintile (equal-population fifths) for the 1-, 100- and 500-year storms. Panels a-c show population-weighted kernel densities with dashed lines at quintile medians; panels d-f show the cumulative proportion of residents. For the 100-year storm, mean gain was %s pp in the most vulnerable fifth and %s pp in the least, against %s pp for all residents.",
  fmt(q5$BR_pp[q5$level == 5]), fmt(q5$BR_pp[q5$level == 1]), fmt(allr$BR_pp))

# Figure 11. BR vs SVI (Fig 7 analogue)
sv <- setNames(prof$svi_mean, prof$zone)
figs$f11 <- list(file = PNG("fig11_BR_vs_SVI", 7.5, 4.8, {
  layout(matrix(1:2, 2), heights = c(6, 0.8)); par(mar = c(3.4, 3.6, 2, 1), mgp = c(2.2, 0.6, 0))
  r2s <- scatter_fit("svi", "Population-weighted social vulnerability (SVI, Texas percentile)", "Benefit of Restoration vs Social Vulnerability",
                      xget = function(s) sv[s$zone])
  s <- orbr[orbr$storm == "1h_100yr", ]; lab <- s$zone[s$BR_pp >= sort(s$BR_pp, TRUE)[4] | (sv[s$zone] > 0.75 & s$BR_pp < 10)]
  pp <- orbr[orbr$storm %in% ST, ]; place_labels(sv[lab], s$BR_pp[match(lab, s$zone)], short(lab), sv[pp$zone], pp$BR_pp)
  abline(v = median(sv), col = "grey50", lty = 3)
  par(mar = c(0, 0, 0, 0)); plot.new()
  legend("center", sprintf("%s rainfall   R² = %.3f", SL[rev(ST)], r2s[rev(ST)]), col = SCOL[rev(ST)], pch = 19, bty = "n", horiz = TRUE, cex = 0.8)
}))
figs$f11$caption <- sprintf("Figure 11. Modeled Benefit of Restoration against population-weighted social vulnerability across the %d HCFCD watersheds. Dashed lines show linear regressions (R² = %.3f, %.3f and %.3f); the dotted line marks the median SVI. Labels show the four highest-benefit watersheds and the highly vulnerable watersheds with little benefit.", nZ, r2s[1], r2s[2], r2s[3])

# Figure 12. combined hydrologic-social priority (Fig 8 analogue)
SPC <- c(A = "#08306b", B = "#6baed6", C = "#fdae6b", D = "#e0e0e0")
SPL <- c(A = "HH and above-median SVI", B = "HH and below-median SVI", C = "Other class, above-median SVI", D = "Other class, below-median SVI")
hiS <- sv[zones$zone] >= median(sv)
figs$f12 <- list(file = PNG("fig12_social_priority_maps", 7.5, 3.6, {
  layout(rbind(1:3, 4), heights = c(4, 1.3)); par(oma = c(0, 0, 1.4, 0))
  for (st in ST) { par(mar = c(0.2, 0.2, 0.2, 0.2)); s <- orbr[orbr$storm == st, ]; hh <- s$class_median[match(zones$zone, s$zone)] == "HH"
    k <- ifelse(hh & hiS, "A", ifelse(hh, "B", ifelse(hiS, "C", "D")))
    map_frame(); plot(st_geometry(zv), col = SPC[k], border = "grey35", lwd = 0.5, add = TRUE); plot(outline, add = TRUE, border = "grey20", lwd = 1); box(col = "grey40")
    mtext(SL[st], 3, line = 0.2, cex = 0.9); if (st == ST[1]) scalebar() }
  legend_cats(SPC, SPL, "Hydrologic and social priority")
}))
dp <- sapply(ST, function(st) { s <- orbr[orbr$storm == st, ]; sum(s$class_median == "HH" & sv[s$zone] >= median(sv)) })
nhh <- sapply(ST, function(st) sum(orbr$class_median[orbr$storm == st] == "HH"))
figs$f12$caption <- sprintf("Figure 12. Watersheds that are both hydrologic priorities (High OR / High BR) and socially vulnerable (population-weighted SVI above the median of the %d watersheds) for the 1-, 100- and 500-year storms: %d of %d, %d of %d and %d of %d HH watersheds respectively.", nZ, dp[1], nhh[1], dp[2], nhh[2], dp[3], nhh[3])

# Figure 13. benefit by group (bars)
figs$f13 <- list(file = PNG("fig13_benefit_by_group", 7.5, 3.6, {
  par(mfrow = c(1, 3), mar = c(6.2, 3.4, 2, 0.5), mgp = c(2.2, 0.6, 0)); g <- ben[ben$storm == "1h_100yr", ]
  cols <- c(BR_pp = "#1d2bd8", BR_shared = "#9aa3f0", BR_pp_grass = "#e69500")
  for (dm in c("SVI quintile (5 = most vulnerable)", "Income quintile (5 = lowest income)", "Race/ethnicity")) {
    s <- g[g$dimension == dm, ]; lab <- if (dm == "Race/ethnicity") sub(" \\(non-Hispanic\\)", "*", s$level) else c("Q1", "Q2", "Q3", "Q4", "Q5")
    m <- t(as.matrix(s[, names(cols)])); ym <- max(g[, names(cols)], na.rm = TRUE) * 1.15
    barplot(m, beside = TRUE, names.arg = lab, col = cols, border = NA, ylim = c(0, ym), las = 2, cex.names = 0.8, ylab = if (dm == g$dimension[1]) "Retention gain, 100-year (pp)" else "",
            main = c("a. SVI quintile", "b. Income quintile (Q5 lowest)", "c. Race/ethnicity")[match(dm, unique(g$dimension))], cex.main = 0.9, font.main = 1)
    abline(h = allr$BR_pp, lty = 2, col = "grey40")
    if (dm == "Race/ethnicity") legend("topright", c("Local", "Watershed", "Wetlands as grassland"), fill = cols, border = NA, bty = "n", cex = 0.75)
  }
}), caption = sprintf("Figure 13. Population-weighted modeled retention gain for the 100-year storm by SVI quintile, household-income quintile and race/ethnicity (*non-Hispanic). Local = gain on the residents' own block group; Watershed = gain of the watershed they live in; Wetlands as grassland = local gain if existing and restored wetlands retain no more than grassland. The dashed line is the mean for all residents (%s pp).", fmt(allr$BR_pp)))

# Table 5. concentration indices
cc <- conc[conc$storm %in% ST, ]; bl <- c(BR_pp = "Local retention gain", BR_shared = "Watershed retention gain", BR_pp_grass = "Local gain, wetlands as grassland", avoided_m3_pc = "Avoided runoff per resident")
t5 <- do.call(rbind, lapply(names(bl), function(b) { r <- data.frame(Measure = bl[[b]]); for (st in ST) for (rk in c("SVI", "income")) {
  x <- cc[cc$storm == st & cc$benefit == b & startsWith(cc$ranked_by, rk), ]
  r[[paste0(SL[st], ", ranked by ", rk)]] <- sprintf("%+.3f (%+.3f, %+.3f)", x$CI, x$CI_p05, x$CI_p95) }; r }))
tabs$t5 <- list(title = "Table 5. Concentration index of modeled benefits across residents ranked by social vulnerability and by household income.", df = t5,
  note = "Population-weighted concentration index with bootstrap 5-95% range over block groups. Positive: benefit concentrated among more disadvantaged residents (higher SVI, lower income); negative: among less disadvantaged; 0 = even.")

# ================================================================== Part 3: downstream cascade (optional)
if (!is.null(CASC)) {
  st <- system2("Rscript", c("tools/cascade_figures/make_cascade_figures.R", CASC, CASC_UP))
  if (st != 0) stop("tools/cascade_figures/make_cascade_figures.R failed")
  CF <- "analysis/cascade_figures"; rc <- function(d, f) read.csv(file.path(d, f), stringsAsFactors = FALSE)
  cz <- rc(CASC, "23_cascade_zones.csv"); crz <- rc(CASC, "24_cascade_restoration_zones.csv")
  crg <- if (file.exists(file.path(CASC, "25_cascade_cn_range.csv"))) rc(CASC, "25_cascade_cn_range.csv") else NULL
  t1c <- rc(CF, "tableC1_receiving_units.csv"); t3c <- rc(CF, "tableC3_communities.csv"); t4c <- rc(CF, "tableC4_restoration_units.csv")
  S100 <- "1h_100yr"; rcv <- t1c[t1c$domain == "HCFCD only" & t1c$storm == S100, ]; rst <- t4c[t4c$domain == "HCFCD only" & t4c$storm == S100, ]
  reg <- function(d, st) c(added = sum(d$dV_local_Mm3[d$storm == st]), base = sum(d$V1996_Mm3[d$storm == st]),
                           wet = sum(d$dV_local_wetland_loss_Mm3[d$storm == st]))
  rg <- reg(cz, S100); av <- sum(crz$avoided_local_Mm3[crz$storm == S100])
  cp <- function(src, dst) { f <- file.path(OUT, paste0(dst, ".png")); file.copy(file.path(CF, paste0(src, ".png")), f, overwrite = TRUE); f }
  main_share <- range(rcv$share_from_upstream_pct[rcv$type == "main stem"])
  figs$f14 <- list(file = cp("figC2_outlet_volume_increase", "fig14_cascade_outlet_increase"), caption = sprintf(
    "Figure 14. Increase since 1996 in the runoff volume passing each HUC12 subwatershed's outlet, for the 1-hour 100-year storm: runoff added by land-cover change in the unit and in every unit upstream of it, against the 1996 runoff of the same area. Land-cover change added %s million m3 (+%s%%) across the HCFCD watersheds, %s%% of it from wetland loss. Added runoff is passed downstream unchanged (no channel, floodplain or reservoir storage), so values are upper bounds on added volume, not changes in peak flow or flood depth. Arrows show where each unit drains; arrow width scales with the added volume at the outlet. Grey: bay and Gulf frontal units, treated as receiving waters. %s",
    fmt(rg[["added"]]), fmt(rg[["added"]] / rg[["base"]] * 100), fmt(rg[["wet"]] / rg[["added"]] * 100, 0),
    if (!is.null(CASC_UP)) "(a) HCFCD watersheds; (b) including the 34 HUC12s upstream on the San Jacinto." else ""))
  figs$f15 <- list(file = cp("figC7_restoration_offset", "fig15_cascade_restoration_offset"), caption = sprintf(
    "Figure 15. Runoff avoided by restoration on undeveloped land, passed downstream in the same way, as a percentage of the runoff added since 1996 at each unit's outlet (1-hour 100-year storm; restored wetlands CN = 1; upper bound). Restoration avoids %s million m3 across the HCFCD watersheds and fully offsets the added volume in %d of %d receiving units.%s",
    fmt(av), sum(rst$units_upstream > 0 & rst$offset_of_added_pct >= 100, na.rm = TRUE), sum(rst$units_upstream > 0),
    if (!is.null(CASC_UP)) " (a) HCFCD watersheds; (b) including the area upstream on the San Jacinto." else ""))
  if (file.exists(file.path(CF, "figC5_communities.png")))
    figs$f16 <- list(file = cp("figC5_communities", "fig16_cascade_communities"), caption = sprintf(
      "Figure 16. Receiving subwatersheds in the HCFCD watersheds: share of their added runoff that comes from units upstream, against population-weighted social vulnerability (CDC SVI 2022, Texas percentile). Circle area is proportional to residents; blue marks main-stem units (20 or more units upstream). %s of %s million residents live in units where most added runoff comes from upstream, %s million of them in units with above-median SVI.",
      fmt(t3c$value[2] / 1e6), fmt(t3c$value[1] / 1e6), fmt(t3c$value[3] / 1e6)))
  # key receiving points: the receiving units with the largest added volume at their outlet (not hard-coded, so the
  # table works for any study area); main-stem units first
  kz <- cz[cz$storm == S100 & cz$n_upstream_units > 0 & cz$in_study_core & as.character(cz$huc12) %in% as.character(rcv$huc12), ]
  kz <- kz[order(-kz$dV_at_outlet_Mm3), ]; kz <- head(kz[!duplicated(kz$group), ], 6)   # the outlet unit of the six largest watersheds
  key <- setNames(short(kz$zone), as.character(kz$huc12))
  gr <- function(h, f) { if (is.null(crg)) return(NA_real_); x <- crg[as.character(crg$huc12) == h & crg$storm == S100 & crg$f_to_anchor == f, ]; if (nrow(x)) x$offset_of_added_pct[1] else NA_real_ }
  t11 <- do.call(rbind, lapply(names(key), function(h) {
    a <- rcv[as.character(rcv$huc12) == h, ]; b <- rst[as.character(rst$huc12) == h, ]
    data.frame(`Receiving unit` = key[[h]], Watershed = kz$group[match(h, as.character(kz$huc12))], `Units upstream` = a$units_upstream, `Outlet volume increase since 1996 (%)` = fmt(a$outlet_increase_pct),
               `Share from upstream (%)` = fmt(a$share_from_upstream_pct, 0), `Restoration offset, CN = 1 (%)` = fmt(b$offset_of_added_pct, 0),
               `Offset, wetlands halfway to grassland (%)` = fmt(gr(h, 0.5), 0), `Offset, grassland-like (%)` = fmt(gr(h, 1), 0),
               check.names = FALSE)
  }))
  tg <- if (!is.null(crg)) { x <- crg[crg$storm == S100 & crg$in_study_core, ]; tapply(x$avoided_local_Mm3, x$f_to_anchor, sum) / tapply(x$added_local_Mm3, x$f_to_anchor, sum) * 100 } else NULL
  tabs$t11 <- list(title = "Table 11. Downstream cascade at the main receiving point of the six HCFCD watersheds with the largest added volume (the receiving subwatershed with the largest added volume in each), 1-hour 100-year storm.", df = t11,
    note = paste0("Upper bounds on volume: added and avoided runoff are passed downstream unchanged, with no storage or routing. Offset = runoff avoided by restoration upstream and in the unit, as a percentage of the runoff added there since 1996. The wetland CN range moves all wetland classes, existing and restored, toward grassland, so losses since 1996 shrink too.",
                  if (!is.null(tg)) sprintf(" Across the HCFCD watersheds restoration offsets %s%% of the added runoff at CN = 1, %s%% halfway to grassland and %s%% grassland-like.", fmt(tg[["0"]], 0), fmt(tg[["0.5"]], 0), fmt(tg[["1"]], 0)) else ""))
}

# ================================================================== Word document
for (n in names(tabs)) if (!is.null(tabs[[n]]$df)) write.csv(tabs[[n]]$df, file.path(OUT, paste0(sub("^t", "table", n), ".csv")), row.names = FALSE)
style_tab <- function(df, bold = NULL) {
  ft <- flextable(df); ft <- font(ft, fontname = "Times New Roman", part = "all"); ft <- fontsize(ft, size = 9, part = "all")
  ft <- border_remove(ft); ft <- hline_top(ft, border = fp_border(width = 1), part = "header"); ft <- hline_bottom(ft, border = fp_border(width = 0.75), part = "header")
  ft <- hline_bottom(ft, border = fp_border(width = 1), part = "body"); ft <- bold(ft, part = "header")
  if (!is.null(bold) && length(bold)) ft <- bold(ft, i = bold, j = 1)
  ft <- align(ft, j = 2:ncol(df), align = "center", part = "all"); set_table_properties(ft, layout = "autofit", width = 1)
}
doc <- read_docx()
cap <- function(doc, txt) { lab <- sub("^((Table|Figure) [0-9]+\\.).*", "\\1", txt); rest <- sub("^(Table|Figure) [0-9]+\\.", "", txt)
  body_add_fpar(doc, fpar(ftext(lab, fp_text(bold = TRUE, font.family = "Times New Roman", font.size = 10)), ftext(rest, fp_text(font.family = "Times New Roman", font.size = 10)))) }
note <- function(doc, txt) body_add_fpar(doc, fpar(ftext(txt, fp_text(italic = TRUE, font.family = "Times New Roman", font.size = 8.5))))
doc <- body_add_fpar(doc, fpar(ftext("Upstream wetland restoration: HCFCD watershed tables and figures", fp_text(bold = TRUE, font.size = 14, font.family = "Times New Roman"))))
doc <- body_add_par(doc, sprintf("Built from %s (%s; storms: %s). Unpublished results.", basename(RES), info$knit_time, paste(SL, collapse = ", ")), style = "Normal")
add_tab <- function(doc, t) { doc <- cap(doc, t$title); doc <- body_add_flextable(doc, style_tab(t$df, t$bold)); if (!is.null(t$note)) doc <- note(doc, t$note); body_add_par(doc, "") }
add_fig <- function(doc, f, w = 6.5) { d <- dim(png::readPNG(f$file, native = TRUE)); doc <- body_add_img(doc, f$file, width = w, height = w * d[1] / d[2]); doc <- cap(doc, f$caption); body_add_par(doc, "") }
doc <- body_add_fpar(doc, fpar(ftext("Part 1. Runoff model", fp_text(bold = TRUE, font.size = 12, font.family = "Times New Roman"))))
doc <- add_tab(doc, tabs$t1); for (k in c("f2", "f3", "f4", "f5")) doc <- add_fig(doc, figs[[k]])
doc <- add_tab(doc, tabs$t2); for (k in c("f6", "f7", "f8")) doc <- add_fig(doc, figs[[k]]); if (!is.null(tabs$t6)) doc <- add_tab(doc, tabs$t6); if (!is.null(tabs$t7)) doc <- add_tab(doc, tabs$t7); if (!is.null(tabs$t8)) doc <- add_tab(doc, tabs$t8); if (!is.null(tabs$t9)) doc <- add_tab(doc, tabs$t9); if (!is.null(tabs$t10)) doc <- add_tab(doc, tabs$t10)
doc <- body_add_break(doc)
doc <- body_add_fpar(doc, fpar(ftext("Part 2. Community scale", fp_text(bold = TRUE, font.size = 12, font.family = "Times New Roman"))))
doc <- add_tab(doc, tabs$t3); doc <- add_tab(doc, tabs$t4); for (k in c("f9", "f10", "f11", "f12", "f13")) doc <- add_fig(doc, figs[[k]]); doc <- add_tab(doc, tabs$t5)
if (!is.null(tabs$t11)) {
  doc <- body_add_break(doc)
  doc <- body_add_fpar(doc, fpar(ftext("Part 3. Downstream cascade", fp_text(bold = TRUE, font.size = 12, font.family = "Times New Roman"))))
  for (k in intersect(c("f14", "f15", "f16"), names(figs))) doc <- add_fig(doc, figs[[k]]); doc <- add_tab(doc, tabs$t11)
}
docx <- file.path(OUT, "wetland_hcfcd_tables_figures.docx"); print(doc, target = docx)
writeLines(vapply(figs, function(f) paste0(basename(f$file), "\t", f$caption), ""), file.path(OUT, "figure_captions.txt"))
cat("wrote", docx, "and", length(figs), "figures,", length(tabs), "tables to", OUT, "\n")
# Table titles, notes and bold rows, plus document order, for tools/manuscript_figures/build_html.py
meta <- lapply(tabs[intersect(c("t1", "t2", "t3", "t4", "t5", "t6", "t7", "t8", "t9", "t10", "t11"), names(tabs))], function(t) list(title = t$title, note = t$note, bold = if (length(t$bold)) as.integer(t$bold) else integer(0)))
names(meta) <- sub("^t", "table", names(meta))
jsonlite::write_json(list(tables = meta, order = list(
  part1 = c("table1", "fig02", "fig03", "fig04", "fig05", "table2", "fig06", "fig07", "fig08", if (!is.null(tabs$t6)) "table6", if (!is.null(tabs$t7)) "table7", if (!is.null(tabs$t8)) "table8", if (!is.null(tabs$t9)) "table9", if (!is.null(tabs$t10)) "table10"),
  part2 = c("table3", "table4", "fig09", "fig10", "fig11", "fig12", "fig13", "table5"),
  part3 = if (!is.null(tabs$t11)) c(intersect(c("fig14", "fig15", "fig16"), sub("^f", "fig", names(figs))), "table11") else list())),
  file.path(OUT, "tables_meta.json"), auto_unbox = TRUE, pretty = TRUE, null = "null")

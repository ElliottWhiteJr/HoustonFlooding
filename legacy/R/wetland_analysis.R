# wetland_analysis.R - Tier-1 robustness analyses for the upstream wetland-restoration paper.
#
#   Rscript wetland_analysis.R --check                 # 1. test every data endpoint first
#   Rscript wetland_analysis.R --write-cn-template     # 2. writes cn_table.csv; fill CN_A..CN_D from the
#                                                      #    SAME OpenNSPECT table used in the paper
#   Rscript wetland_analysis.R --cn-table cn_table.csv --restored-class 15 [--rain pfds]
#   Rscript wetland_analysis.R --selftest              # synthetic data, no downloads, no CN table
#   Rscript wetland_analysis.R --cn-table cn_table.csv --study hcfcd [--zone-level huc12|watershed] [--no-clip]
#                                                      # county scale: all HCFCD watersheds
#
# Everything runs from pixel-count tables (zone x land cover x soil), so 1000 Monte Carlo draws
# take seconds. Outputs: ./results/*.csv and 08_summary.json. Same outputs as the Python version.

.this_dir <- function() {
  a <- commandArgs(FALSE); f <- sub("^--file=", "", a[grep("^--file=", a)])
  if (length(f)) dirname(normalizePath(f)) else getwd()
}
source(file.path(.this_dir(), "ufrm.R"))

# ------------------------------------------------------------- C-CAP class codes
DEVELOPED <- 2:5
WETLAND <- 13:18
WATER <- 21L
RESTORED_CODE <- 100L            # restored wetland gets its OWN CN row / own Monte Carlo draw
WP_CLASSES <- 5:9
EQ_DEN <- 304.8                  # 1 ft in mm
PAPER_STORMS <- c(`1h_1yr` = 48.77, `1h_100yr` = 134.62, `1h_500yr` = 172.72)   # mm, from the paper
PAPER <- list(
  mean_retention = list(`1h_1yr` = c(62.2, 76.0), `1h_100yr` = c(39.5, 61.8), `1h_500yr` = c(35.3, 59.2)),
  n_pixels = 1596314,
  table2 = list(`Cedar Bayou Lake-Cedar Bayou` = c(17, 43), `Cedar Point Lateral-Cedar Bayou` = c(19, 35),
    `Ellis Branch-Cedar Bayou` = c(20, 42), `Goose Creek-Frontal Galveston Bay` = c(6, 49),
    `Halls Bayou` = c(3, 40), `Headwaters Greens Bayou` = c(4, 86),
    `Highlands Reservoir-San Jacinto River` = c(9, 57), `Hunting Bayou` = c(5, 14),
    `Little Whiteoak Bayou-Whiteoak Bayou` = c(0, 9), `Lower Greens Bayou` = c(7, 48),
    `Middle Greens Bayou` = c(25, 54), `North Dayton Oil Field-Cedar Bayou` = c(16, 72),
    `Red Bud Lake-Cedar Bayou` = c(20, 47), `Seaberg Reservoir-Cedar Bayou` = c(9, 40),
    `Upper Greens Bayou` = c(5, 73)))

# =============================================================== inputs & CN table
write_cn_template <- function(path = "cn_table.csv") {
  nm <- c(`2` = "Developed high intensity", `3` = "Developed medium intensity", `4` = "Developed low intensity",
          `5` = "Developed open space", `6` = "Cultivated land", `7` = "Pasture/hay", `8` = "Grassland",
          `9` = "Deciduous forest", `10` = "Evergreen forest", `11` = "Mixed forest", `12` = "Scrub/shrub",
          `13` = "Palustrine forested wetland", `14` = "Palustrine scrub/shrub wetland",
          `15` = "Palustrine emergent wetland", `16` = "Estuarine forested wetland",
          `17` = "Estuarine scrub/shrub wetland", `18` = "Estuarine emergent wetland",
          `19` = "Unconsolidated shore", `20` = "Bare land")
  write.csv(data.frame(lucode = as.integer(names(nm)), name = unname(nm), cn_a = NA, cn_b = NA, cn_c = NA, cn_d = NA),
            path, row.names = FALSE, na = "")
  cat("wrote", path, ": fill cn_a..cn_d from the OpenNSPECT Technical Guide v1.2 table used in the paper\n")
}

load_cn_table <- function(path, restored_class) {
  d <- read.csv(path); d <- d[stats::complete.cases(d[, c("cn_a", "cn_b", "cn_c", "cn_d")]), ]
  cn <- matrix(NA_real_, N_LU, 4)
  cn[d$lucode + 1L, ] <- as.matrix(d[, c("cn_a", "cn_b", "cn_c", "cn_d")])
  if (anyNA(cn[restored_class + 1L, ])) stop("CN row missing for restored class ", restored_class)
  cn[RESTORED_CODE + 1L, ] <- cn[restored_class + 1L, ]    # same CN by default; draws independently in MC
  cn
}

clean_lulc <- function(lulc) {
  out <- as.integer(lulc); out[is.na(out) | out %in% WATER | out <= 1L] <- -1L; out
}

check_cn_coverage <- function(lulc, cn) {
  present <- setdiff(unique(lulc[lulc >= 0]), which(!is.na(cn[, 1])) - 1L)
  if (length(present)) stop("no CN row for land-cover codes present in data: ", paste(sort(present), collapse = ", "))
}

# ===================================================================== scenarios
convertible <- function(lulc, wetpot, undeveloped_only = FALSE, wp_classes = WP_CLASSES) {
  m <- wetpot %in% wp_classes & lulc >= 0 & !(lulc %in% WETLAND)
  if (undeveloped_only) m <- m & !(lulc %in% DEVELOPED)
  m
}

apply_conversion <- function(lulc, mask, frac = 1, wetpot = NULL, order = "potential", seed = 0) {
  out <- lulc
  if (frac >= 1) { out[mask] <- RESTORED_CODE; return(out) }
  set.seed(seed)
  idx <- which(mask)
  key <- if (order == "random") runif(length(idx)) else -wetpot[idx] + 0.5 * runif(length(idx))
  out[idx[order(key)[seq_len(round(frac * length(idx)))]]] <- RESTORED_CODE
  out
}

wetland_share <- function(lulc, zones, soil, Z, base = "valid") {
  inz <- zones >= 1
  ok <- switch(base, all = inz, land = inz & lulc >= 0, valid = inz & lulc >= 0 & soil >= 1 & soil <= 7)
  wet <- (lulc %in% c(WETLAND, RESTORED_CODE)) & ok
  tabulate(zones[wet], Z) / pmax(tabulate(zones[ok], Z), 1) * 100
}

# =================================================================== core metrics
metrics <- function(cb, cw, cn, P, ...) {
  rb <- zone_retention(cb, cn, P, ...); rw <- zone_retention(cw, cn, P, ...)
  qb <- P * (1 - rb); qw <- P * (1 - rw)
  data.frame(R_bau = rb, R_wrs = rw, BR_pp = (rw - rb) * 100, Q_bau_mm = qb, Q_wrs_mm = qw,
             runoff_cut_pct = (qb - qw) / pmax(qb, 1e-12) * 100,
             eq1ft_bau_pct = qb / EQ_DEN * 100, eq1ft_wrs_pct = qw / EQ_DEN * 100)
}

pool_zones <- function(cnt) array(apply(cnt, c(2, 3), sum), dim = c(1, dim(cnt)[2], dim(cnt)[3]))

landscape <- function(cb, cw, cn, P, ...) {      # whole study area, pixel-weighted
  kw <- list(...); kw$p_drained <- NULL
  do.call(metrics, c(list(pool_zones(cb), pool_zones(cw), cn, P), kw))[1, ]
}

spearman <- function(a, b) if (length(a) > 2) suppressWarnings(cor(rank(a), rank(b))) else NA_real_

# ================================================================== A. scenarios
a_scenarios <- function(lulc_bau, wetpot, zones, soil, names, cn, storms, keep = c("WRS_full", "WRS_undeveloped")) {
  Z <- length(names)
  cb <- count_table(zones, lulc_bau, soil, Z)
  m_full <- convertible(lulc_bau, wetpot); m_und <- convertible(lulc_bau, wetpot, TRUE)
  # Scenario recipes are built one at a time and only `keep` rasters stay in memory: at county
  # scale each scenario raster is ~50 MB, and there are 18 of them.
  mk <- function(m, f = 1, order = "potential") { force(m); force(f); force(order)
    function() apply_conversion(lulc_bau, m, f, wetpot, order) }
  recipes <- list(WRS_full = mk(m_full), WRS_undeveloped = mk(m_und))
  for (b in c("undev", "full")) {
    m <- if (b == "undev") m_und else m_full
    for (f in c(0.10, 0.25, 0.50, 0.75)) recipes[[sprintf("grad_%s_%d", b, round(f * 100))]] <- mk(m, f)
    recipes[[sprintf("grad_%s_50_random", b)]] <- mk(m, 0.5, "random")
  }
  for (lo in 6:8) recipes[[sprintf("WRS_full_wp%dplus", lo)]] <- mk(convertible(lulc_bau, wetpot, wp_classes = lo:9))
  valid <- zones >= 1 & lulc_bau >= 0 & soil >= 1 & soil <= 7
  base_share <- wetland_share(lulc_bau, zones, soil, Z)
  rows <- list(); scen <- list(); conv_pct <- numeric(); counts <- list()
  for (sn in names(recipes)) {
    l <- recipes[[sn]]()
    cw <- count_table(zones, l, soil, Z)
    conv_pct[sn] <- sum(l != lulc_bau & valid) / max(sum(valid), 1) * 100
    or_pp <- wetland_share(l, zones, soil, Z) - base_share
    if (sn %in% keep) { scen[[sn]] <- l; counts[[sn]] <- cw }
    rm(l)
    for (st in names(storms)) {
      d <- metrics(cb, cw, cn, storms[[st]]); ls <- landscape(cb, cw, cn, storms[[st]])
      d$OR_pp <- or_pp; d$zone <- names; d$scenario <- sn; d$storm <- st
      d$landscape_BR_pp <- ls$BR_pp; d$landscape_cut_pct <- ls$runoff_cut_pct
      rows[[length(rows) + 1]] <- d
    }
  }
  invisible(gc())
  list(df = do.call(rbind, rows), cb = cb, scen = scen, counts = counts, conv_pct = conv_pct)
}

# ------------------------------------------------- aggregation to management units
# Sum zone count tables into groups (e.g. HUC12s -> HCFCD watersheds). Exact: pooled pixels.
group_counts <- function(cnt, gid, G) {
  d <- dim(cnt); m <- matrix(cnt, d[1], d[2] * d[3])
  g <- rowsum(m, factor(gid, levels = seq_len(G)), reorder = TRUE)
  array(g, dim = c(G, d[2], d[3]))
}
share_from_counts <- function(cnt) {
  wet <- c(WETLAND, RESTORED_CODE) + 1L
  apply(cnt[, wet, , drop = FALSE], 1, sum) / pmax(apply(cnt, 1, sum), 1) * 100
}
a_groups <- function(cb, counts, group, cn, storms) {
  gnames <- sort(unique(group)); gid <- match(group, gnames); G <- length(gnames)
  gb <- group_counts(cb, gid, G)
  do.call(rbind, lapply(names(counts), function(sn) {
    gw <- group_counts(counts[[sn]], gid, G)
    do.call(rbind, lapply(names(storms), function(st) {
      d <- metrics(gb, gw, cn, storms[[st]])
      d$OR_pp <- share_from_counts(gw) - share_from_counts(gb)
      d$n_zones <- as.integer(table(factor(gid, levels = seq_len(G))))
      d$valid_km2 <- apply(gb, 1, sum) * PIXEL_AREA / 1e6
      d$class_median <- if (G >= 4) classify(d$OR_pp, d$BR_pp) else NA
      cbind(group = gnames, scenario = sn, storm = st, d)
    }))
  }))
}

a_decomposition <- function(lulc_bau, lulc_wrs, soil, zones, cn, P, pixel_area) {
  ch <- lulc_bau != lulc_wrs & lulc_bau >= 0 & soil >= 1 & soil <= 7 & zones >= 1
  av <- runoff_depth(P, cn_pixel(lulc_bau[ch], soil[ch], cn)) - runoff_depth(P, cn_pixel(lulc_wrs[ch], soil[ch], cn))
  src <- lulc_bau[ch]; m3 <- av / 1000 * pixel_area
  g <- data.frame(source_code = sort(unique(src)))
  k <- as.character(g$source_code)
  g$n_pixels <- as.integer(tapply(av, src, length)[k]); g$mean_avoided_mm <- as.numeric(tapply(av, src, mean)[k])
  g$avoided_m3 <- as.numeric(tapply(m3, src, sum)[k])
  g$area_km2 <- g$n_pixels * pixel_area / 1e6
  g$share_of_avoided_pct <- g$avoided_m3 / sum(g$avoided_m3) * 100
  g$developed <- g$source_code %in% DEVELOPED
  g[order(-g$avoided_m3), ]
}

a_hindcast <- function(l96, l21, zones, soil, names, cn, storms) {
  ok <- l96 >= 0 & l21 >= 0
  Z <- length(names)
  ca <- count_table(zones, ifelse(ok, l96, -1L), soil, Z); cb <- count_table(zones, ifelse(ok, l21, -1L), soil, Z)
  do.call(rbind, lapply(names(storms), function(st) {
    d <- metrics(cb, ca, cn, storms[[st]])           # "BAU" slot = 2021, "WRS" slot = 1996
    data.frame(zone = names, storm = st, retention_1996 = d$R_wrs, retention_2021 = d$R_bau,
               loss_pp = -d$BR_pp, runoff_increase_pct = -d$runoff_cut_pct)
  }))
}

# ============================================================ B. uncertainty
a_oat <- function(cb, cw, cn, storms) {
  Z <- dim(cb)[1]
  V <- list(list("base", cn, list()))
  for (s in c(0.8, 0.9, 0.95, 1.05, 1.1, 1.2)) V[[length(V) + 1]] <- list(sprintf("cn_x%.2f", s), cn, list(cn_scale = rep(s, N_LU)))
  V <- c(V, list(list("dual_all_D", cn, list(p_drained = rep(0, Z))), list("dual_half", cn, list(p_drained = rep(.5, Z))),
                 list("dual_all_drained", cn, list(p_drained = rep(1, Z))),
                 list("lambda_0.05", cn, list(lam = 0.05)), list("lambda_0.10", cn, list(lam = 0.10)),
                 list("AMC_I_dry", amc_convert(cn, "I"), list()), list("AMC_III_wet", amc_convert(cn, "III"), list())))
  rows <- list()
  for (st in names(storms)) {
    P <- storms[[st]]; base <- NULL
    for (v in V) {
      d <- do.call(metrics, c(list(cb, cw, v[[2]], P), v[[3]]))
      if (v[[1]] == "base") base <- d
      rows[[length(rows) + 1]] <- data.frame(variant = v[[1]], storm = st,
        rank_rho_vs_base = spearman(d$BR_pp, base$BR_pp), zones_with_runoff_cut = sum(d$runoff_cut_pct > 0),
        landscape_BR_pp = do.call(landscape, c(list(cb, cw, v[[2]], P), v[[3]]))$BR_pp,
        min_zone_BR_pp = min(d$BR_pp), max_zone_BR_pp = max(d$BR_pp))
    }
  }
  do.call(rbind, rows)
}

a_mc <- function(cb, cw, names, cn, storms, n_draws, cn_rel, seed = 0) {
  rows <- list(); draws <- list()
  for (st in names(storms)) {
    P <- storms[[st]]
    mc <- monte_carlo(cb, cw, cn, P, n_draws, cn_rel, "random", seed)
    base <- metrics(cb, cw, cn, P)$BR_pp
    rho <- rank_stability(mc$BR, base); ptop <- p_top_k(mc$BR, 3)
    draws[[st]] <- mc$BR
    rows[[st]] <- data.frame(storm = st, zone = names, BR_base_pp = base,
      BR_median = apply(mc$BR, 2, median), BR_p05 = apply(mc$BR, 2, quantile, 0.05, names = FALSE),
      BR_p95 = apply(mc$BR, 2, quantile, 0.95, names = FALSE),
      P_runoff_reduced = colMeans(mc$rel_runoff_cut > 0), P_top3 = ptop,
      median_rank_rho = median(rho, na.rm = TRUE))
  }
  list(df = do.call(rbind, rows), draws = draws)
}

# ============================================================ C. OR-BR framework
classify <- function(OR, BR, mode = "median") {
  th <- switch(mode, median = c(median(OR), median(BR)), mean = c(mean(OR), mean(BR)),
               tercile = c(quantile(OR, 2/3, names = FALSE), quantile(BR, 2/3, names = FALSE)))
  hi_o <- OR >= th[1]; hi_b <- BR >= th[2]
  ifelse(hi_o & hi_b, "HH", ifelse(!hi_o & hi_b, "LH", ifelse(hi_o & !hi_b, "HL", "LL")))
}

a_orbr <- function(scn_df, names, draws, water_share, water_thresh = 0.2) {
  d <- scn_df[scn_df$scenario == "WRS_full", ]; Z <- length(names); rows <- list()
  for (st in unique(d$storm)) {
    s <- d[d$storm == st, ]; OR <- s$OR_pp; BR <- s$BR_pp; eff <- BR / pmax(OR, 1e-9)
    base <- classify(OR, BR)
    out <- data.frame(zone = names, storm = st, OR_pp = OR, BR_pp = BR, BR_per_OR = eff, class_median = base,
                      class_mean = classify(OR, BR, "mean"), class_tercile = classify(OR, BR, "tercile"),
                      class_efficiency = classify(OR, eff))
    flips <- numeric(Z)
    for (k in seq_len(Z)) { keep <- seq_len(Z) != k; flips[keep] <- flips[keep] + (classify(OR[keep], BR[keep]) != base[keep]) }
    out$LOO_changes <- flips
    keep <- water_share < water_thresh; lab <- rep("excl", Z); lab[keep] <- classify(OR[keep], BR[keep])
    out$class_no_openwater_zones <- lab
    set.seed(1); hh <- numeric(Z); n_b <- 1000
    for (b in seq_len(n_b)) { ix <- sample.int(Z, Z, TRUE); hh <- hh + (OR >= median(OR[ix]) & BR >= median(BR[ix])) }
    out$P_HH_bootstrap <- hh / n_b
    if (!is.null(draws[[st]])) {
      lab_d <- t(apply(draws[[st]], 1, function(b) classify(OR, b)))
      for (cl in c("HH", "LH", "HL", "LL")) out[[paste0("P_", cl, "_mc")]] <- colMeans(lab_d == cl)
    }
    rows[[st]] <- out
  }
  res <- do.call(rbind, rows); rownames(res) <- NULL
  cons <- sapply(names, function(z) { t <- sort(table(res$class_median[res$zone == z]), decreasing = TRUE)
                                      if (t[1] >= 2) names(t)[1] else "mixed" })
  res$consensus_2of3 <- cons[res$zone]
  res
}

# ========================================================= D. storms & response curve
a_response_curve <- function(cb, cw_by_scn, cn, grid = exp(seq(log(25), log(1000), length.out = 21))) {
  do.call(rbind, lapply(names(cw_by_scn), function(sn) do.call(rbind, lapply(grid, function(P) {
    ls <- landscape(cb, cw_by_scn[[sn]], cn, P)
    data.frame(scenario = sn, P_mm = P, landscape_BR_pp = ls$BR_pp, landscape_cut_pct = ls$runoff_cut_pct,
               R_bau = ls$R_bau, R_wrs = ls$R_wrs)
  }))))
}

# ========================================================== reproduction check
reproduction_check <- function(lulc_bau, zones, soil, names, storms) {
  cat("\n=== REPRODUCTION CHECK against the manuscript ===\n")
  n_valid <- sum(zones >= 1 & lulc_bau >= 0 & soil >= 1 & soil <= 7)
  cat(sprintf("valid pixels: ours %s vs paper %s\n", format(n_valid, big.mark = ","), format(PAPER$n_pixels, big.mark = ",")))
  err <- sapply(c("all", "land", "valid"), function(b) {
    ex <- wetland_share(lulc_bau, zones, soil, length(names), b)
    mean(sapply(seq_along(names), function(i) if (names[i] %in% names(PAPER$table2)) abs(ex[i] - PAPER$table2[[names[i]]][1]) else NA), na.rm = TRUE)
  })
  cat("Table-2 existing-wetland % mean abs error by denominator:", paste(names(err), round(err, 2), collapse = "  "), "\n")
  cat("(smallest error suggests which denominator the paper used; large errors everywhere suggest a different\n",
      "land-cover version/year - the 2021 file was re-issued in Dec 2024)\n")
}

# ================================================================== orchestration
run <- function(inp, cn, storms, outdir, n_draws = 1000, cn_rel = 0.10, real = FALSE) {
  dir.create(outdir, showWarnings = FALSE)
  zones <- inp$zones; names <- inp$names; soil <- inp$soil; Z <- length(names)
  lulc <- clean_lulc(inp$lulc21); check_cn_coverage(lulc, cn)
  inz <- zones >= 1; npx <- pmax(tabulate(zones[inz], Z), 1)
  cov <- data.frame(zone = names, pixels = tabulate(zones[inz], Z),
                    open_water_pct = tabulate(zones[inz & lulc < 0], Z) / npx * 100,
                    soil_nodata_pct = tabulate(zones[inz & lulc >= 0 & soil == 0], Z) / npx * 100)
  write.csv(cov, file.path(outdir, "00_coverage.csv"), row.names = FALSE)
  cat("coverage (open water / missing soil excluded from the model domain):\n"); print(format(cov, digits = 3), row.names = FALSE)

  sc <- a_scenarios(lulc, inp$wetpot, zones, soil, names, cn, storms)
  scn_df <- sc$df; cb <- sc$cb; scen <- sc$scen
  write.csv(scn_df, file.path(outdir, "01_scenarios.csv"), row.names = FALSE)
  cw <- sc$counts$WRS_full
  if (real) reproduction_check(lulc, zones, soil, names, storms)

  P_ref <- if ("1h_100yr" %in% names(storms)) storms[["1h_100yr"]] else storms[[1]]
  write.csv(a_decomposition(lulc, scen$WRS_full, soil, zones, cn, P_ref, inp$pixel_area), file.path(outdir, "02_decomposition_full.csv"), row.names = FALSE)
  write.csv(a_decomposition(lulc, scen$WRS_undeveloped, soil, zones, cn, P_ref, inp$pixel_area), file.path(outdir, "02_decomposition_undeveloped.csv"), row.names = FALSE)
  if (!is.null(inp$lulc96))
    write.csv(a_hindcast(clean_lulc(inp$lulc96), lulc, zones, soil, names, cn, storms), file.path(outdir, "03_hindcast_1996_2021.csv"), row.names = FALSE)
  oat <- a_oat(cb, cw, cn, storms); write.csv(oat, file.path(outdir, "04_sensitivity_oat.csv"), row.names = FALSE)
  mc <- a_mc(cb, cw, names, cn, storms, n_draws, cn_rel)
  write.csv(mc$df, file.path(outdir, "05_monte_carlo.csv"), row.names = FALSE)
  saveRDS(mc$draws, file.path(outdir, "05_monte_carlo_draws.rds"))
  orbr <- a_orbr(scn_df, names, mc$draws, cov$open_water_pct / 100)
  write.csv(orbr, file.path(outdir, "06_orbr_robustness.csv"), row.names = FALSE)
  write.csv(a_response_curve(cb, sc$counts, cn), file.path(outdir, "07_response_curve.csv"), row.names = FALSE)
  if (!is.null(inp$group))
    write.csv(a_groups(cb, sc$counts, inp$group, cn, storms), file.path(outdir, "10_groups.csv"), row.names = FALSE)

  summ <- list()
  for (st in names(storms)) {
    m <- mc$df[mc$df$storm == st, ]; o <- oat[oat$storm == st & oat$variant != "base", ]
    full <- scn_df[scn_df$scenario == "WRS_full" & scn_df$storm == st, ]
    und <- scn_df[scn_df$scenario == "WRS_undeveloped" & scn_df$storm == st, ]; r <- orbr[orbr$storm == st, ]
    summ[[st]] <- list(
      sign_min_P_runoff_reduced = min(m$P_runoff_reduced), median_rank_rho_mc = m$median_rank_rho[1],
      min_rank_rho_oat = min(o$rank_rho_vs_base, na.rm = TRUE),
      landscape_cut_full_pct = full$landscape_cut_pct[1], landscape_cut_undeveloped_pct = und$landscape_cut_pct[1],
      share_of_benefit_surviving_undeveloped = und$landscape_cut_pct[1] / full$landscape_cut_pct[1],
      share_zones_same_class_median_vs_tercile = mean(r$class_median == r$class_tercile),
      share_zones_same_class_median_vs_efficiency = mean(r$class_median == r$class_efficiency))
  }
  jsonlite::write_json(summ, file.path(outdir, "08_summary.json"), auto_unbox = TRUE, pretty = TRUE)
  cat("\nSUMMARY vs pre-specified criteria:\n"); print(jsonlite::toJSON(summ, auto_unbox = TRUE, pretty = TRUE))
  invisible(summ)
}

# ===================================================================== self-test
synthetic_inputs <- function(seed = 0, n = 240, Z = 6) {
  set.seed(seed)
  zones <- rep(rep(seq_len(Z), each = n / Z), times = n)               # column-major fill: zones by column band
  gradient <- seq(0.2, 0.8, length.out = Z)[zones]
  N <- n * n
  dev <- sample(DEVELOPED, N, TRUE); oth <- sample(c(6:13, 15, 21, 21), N, TRUE)
  lulc <- ifelse(runif(N) < gradient * 0.8, dev, oth)
  list(zones = as.integer(zones), names = paste0("zone_", seq_len(Z) - 1), lulc21 = as.integer(lulc),
       lulc96 = as.integer(ifelse(runif(N) < 0.15, sample(7:9, N, TRUE), lulc)),
       wetpot = as.integer(sample(0:9, N, TRUE)),
       soil = as.integer(sample(0:6, N, TRUE, prob = c(.05, .1, .2, .25, .2, .1, .1))), pixel_area = 900,
       group = rep(c("Watershed A", "Watershed B"), each = Z / 2))
}

SYNTH_CN <- local({
  cn <- matrix(NA_real_, N_LU, 4)
  v <- list(`2` = c(89, 92, 94, 95), `3` = c(77, 85, 90, 92), `4` = c(57, 72, 81, 86), `5` = c(39, 61, 74, 80),
            `6` = c(67, 78, 85, 89), `7` = c(49, 69, 79, 84), `8` = c(30, 58, 71, 78), `9` = c(36, 60, 73, 79),
            `10` = c(30, 55, 70, 77), `11` = c(32, 58, 72, 78), `12` = c(35, 56, 70, 77), `13` = c(30, 55, 70, 77),
            `14` = c(35, 56, 70, 77), `15` = c(30, 58, 71, 78), `16` = c(30, 55, 70, 77), `17` = c(35, 56, 70, 77),
            `18` = c(30, 58, 71, 78), `19` = c(50, 70, 80, 85), `20` = c(77, 86, 91, 94))   # ILLUSTRATIVE ONLY
  for (k in names(v)) cn[as.integer(k) + 1L, ] <- v[[k]]
  cn[RESTORED_CODE + 1L, ] <- cn[16, ]
  cn
})

selftest <- function() {
  inp <- synthetic_inputs()
  run(inp, SYNTH_CN, PAPER_STORMS, "results_selftest", n_draws = 300)
  res <- read.csv("results_selftest/01_scenarios.csv")
  f <- res[res$scenario == "WRS_full" & res$storm == "1h_100yr", ]
  u <- res[res$scenario == "WRS_undeveloped" & res$storm == "1h_100yr", ]
  stopifnot("restoration should never reduce retention" = all(f$BR_pp > 0))
  stopifnot("undeveloped-only must give less benefit" = f$landscape_cut_pct[1] > u$landscape_cut_pct[1])
  g <- res[res$storm == "1h_100yr" & grepl("^grad_full_(10|25|50|75)$", res$scenario), ]
  v <- sapply(c("grad_full_10", "grad_full_25", "grad_full_50", "grad_full_75"), function(s) g$landscape_cut_pct[g$scenario == s][1])
  stopifnot("dose-response must be monotone" = all(diff(c(v, f$landscape_cut_pct[1])) > 0))
  stopifnot("1-ft metric is a pure rescaling of runoff depth" =
              isTRUE(all.equal((f$eq1ft_bau_pct - f$eq1ft_wrs_pct) / f$eq1ft_bau_pct * 100, f$runoff_cut_pct)))
  cat("\nSELFTEST PASSED\n")
}

# ========================================================================= main
main <- function() {
  a <- commandArgs(TRUE)
  opt <- function(flag, default) { i <- match(flag, a); if (is.na(i)) default else a[i + 1] }
  if ("--selftest" %in% a) return(selftest())
  if ("--write-cn-template" %in% a) return(write_cn_template())
  source(file.path(.this_dir(), "wetland_data.R"))
  if ("--check" %in% a) return(check_endpoints())
  study <- opt("--study", "paper15")              # "paper15" (the paper's 15 HUC12s) or "hcfcd" (HCFCD watersheds)
  level <- opt("--zone-level", "huc12")           # hcfcd only: "huc12" (HUC12s grouped by watershed) or "watershed"
  group <- NULL
  if (study == "hcfcd") {
    ws <- fetch_hcfcd_watersheds()
    if (level == "watershed") gdf <- ws
    else {
      gdf <- fetch_huc12_in(ws, clip = !("--no-clip" %in% a), min_overlap_km2 = as.numeric(opt("--min-overlap", 2)))
    }
  } else gdf <- fetch_huc12()
  gdf <- gdf[order(gdf$name), ]
  if (study == "hcfcd" && level != "watershed") group <- gdf$group
  grid <- master_grid(gdf)
  v <- function(r, fill) { x <- as.integer(values(r, mat = FALSE)); x[is.na(x)] <- fill; x }
  inp <- list(zones = v(zones_raster(gdf, grid), 0L), names = gdf$name, lulc21 = v(grid, -1L),
              lulc96 = v(landcover(1996, grid), -1L), wetpot = v(wetland_potential(grid, opt("--wetpot-file", "")), 0L),
              soil = v(hsg_raster(gdf, grid), 0L), pixel_area = prod(res(grid)), group = group)
  storms <- PAPER_STORMS
  if (opt("--rain", "paper") == "pfds") {
    cen <- st_coordinates(st_centroid(st_union(gdf)))
    pf <- fetch_pfds(cen[2], cen[1])
    cat("PFDS 1h depths (mm) at study centroid:", unlist(pf[["1"]][c("1", "100", "500")]), "| paper used", PAPER_STORMS, "\n")
    storms <- c(`1h_1yr` = pf[["1"]][["1"]], `1h_100yr` = pf[["1"]][["100"]], `1h_500yr` = pf[["1"]][["500"]],
                `24h_100yr` = pf[["24"]][["100"]], `24h_500yr` = pf[["24"]][["500"]])
  }
  if (study == "hcfcd" && opt("--rain", "paper") == "pfds") {
    dir.create(opt("--outdir", "results"), showWarnings = FALSE)
    write.csv(pfds_spatial_check(ws), file.path(opt("--outdir", "results"), "11_pfds_spatial.csv"), row.names = FALSE)
  }
  cn <- load_cn_table(opt("--cn-table", "cn_table.csv"), as.integer(opt("--restored-class", 15)))
  run(inp, cn, storms, opt("--outdir", "results"), as.integer(opt("--draws", 1000)), as.numeric(opt("--cn-rel", 0.10)), real = (study == "paper15"))
}

if (sys.nframe() == 0) main()

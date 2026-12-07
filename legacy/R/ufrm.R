# ufrm.R - minimal re-implementation of the InVEST Urban Flood Risk Mitigation runoff-retention
# core, plus a fast tabulated Monte Carlo. Base R only (no package dependencies).
#
# Per pixel (SCS curve number):
#   S  = 25400/CN - 254                 [mm]
#   Ia = lam * S                        (lam = 0.2)
#   Q  = (P - Ia)^2 / (P + (1-lam) S)   if P > Ia, else 0        [mm]
#   Retention index R = 1 - Q/P
# Pixels do not interact, so R depends only on (land-cover code, soil group, P). Results are
# therefore computed from a count table [zone x land cover x soil] instead of millions of pixels.
#
# Conventions
#   land-cover codes are 0..N_LU-1 (row = code + 1 in CN matrices); -1 = excluded pixel
#   soil codes: 1=A 2=B 3=C 4=D 5=B/D 6=C/D 7=A/D, 0 = no data
#   zones are 1..Z, 0 = outside study area
#   CN matrix: N_LU x 4 (columns A, B, C, D), NA where a class has no curve number

LAM <- 0.2
PIXEL_AREA <- 900          # m2 (30 m C-CAP pixel)
N_LU <- 128L
DRAINED <- c(1L, 2L, 3L, 4L, 2L, 3L, 1L)   # soil code -> group used when a dual soil is "drained"
DUAL <- list(`5` = c(2L, 4L), `6` = c(3L, 4L), `7` = c(1L, 4L))   # code -> c(drained, undrained)

# ---------------------------------------------------------------- core model
runoff_depth <- function(P, cn, lam = LAM) {
  S <- 25400 / cn - 254
  Ia <- lam * S
  Q <- ifelse(P > Ia, (P - Ia)^2 / (P + (1 - lam) * S), 0)
  Q[is.na(cn)] <- NA
  Q
}

# per-pixel CN (dual soils resolved to the drained group, as in the paper: B/D->B, C/D->C, A/D->A)
cn_pixel <- function(lulc, soil, cn) {
  out <- rep(NA_real_, length(lulc))
  ok <- !is.na(lulc) & lulc >= 0 & lulc < N_LU & !is.na(soil) & soil >= 1 & soil <= 7
  out[ok] <- cn[cbind(lulc[ok] + 1L, DRAINED[soil[ok]])]
  out
}

amc_convert <- function(cn, condition) {
  # AMC-II table -> AMC I (dry) or III (wet), standard SCS relations
  if (condition == "I") 4.2 * cn / (10 - 0.058 * cn)
  else if (condition == "III") 23 * cn / (10 + 0.13 * cn)
  else cn
}

# ------------------------------------------------------- count-table machinery
count_table <- function(zones, lulc, soil, Z) {
  ok <- zones >= 1 & lulc >= 0 & lulc < N_LU & soil >= 1 & soil <= 7
  idx <- as.numeric(zones[ok]) + Z * (as.numeric(lulc[ok]) + N_LU * (as.numeric(soil[ok]) - 1))
  array(tabulate(as.integer(idx), nbins = Z * N_LU * 7L), dim = c(Z, N_LU, 7L))
}

make_lut <- function(cn, cn_scale = NULL) {
  if (is.null(cn_scale)) cn_scale <- rep(1, N_LU)
  lut <- cn * cn_scale                       # scale recycles down columns (one factor per class)
  lut[] <- pmin(pmax(lut, 30), 98)
  lut
}

# mean retention per zone. p_drained = per-zone fraction of dual-soil area behaving as the
# drained group (default 1 -> matches the paper's B/D->B, C/D->C rule)
zone_retention <- function(counts, cn, P, cn_scale = NULL, p_drained = NULL, lam = LAM) {
  Z <- dim(counts)[1]
  if (is.null(p_drained)) p_drained <- rep(1, Z)
  lut <- make_lut(cn, cn_scale)
  R <- 1 - runoff_depth(P, lut, lam) / P
  ok <- !is.na(R)
  R0 <- ifelse(ok, R, 0)
  num <- rep(0, Z); den <- rep(0, Z)
  for (s in 1:4) {
    m <- counts[, , s]
    num <- num + drop(m %*% (R0[, s] * ok[, s]))
    den <- den + drop(m %*% ok[, s])
  }
  for (code in 5:7) {
    g <- DUAL[[as.character(code)]]
    okd <- ok[, g[1]] & ok[, g[2]]
    m <- counts[, , code]
    num <- num + p_drained * drop(m %*% (R0[, g[1]] * okd)) +
      (1 - p_drained) * drop(m %*% (R0[, g[2]] * okd))
    den <- den + drop(m %*% okd)
  }
  num / pmax(den, 1)
}

# ------------------------------------------------------------- Monte Carlo
# Class-level multiplicative CN shifts (shared by BAU and WRS so errors stay correlated) and a
# random per-zone dual-soil fraction. Restored wetlands carry their own code, so they get an
# independent draw from existing wetlands.
monte_carlo <- function(cb, cw, cn, P, n_draws = 1000, cn_rel = 0.10,
                        dual_mode = "random", seed = 0) {
  set.seed(seed)
  Z <- dim(cb)[1]
  BR <- matrix(NA_real_, n_draws, Z); cut <- BR
  for (i in seq_len(n_draws)) {
    scale <- runif(N_LU, 1 - cn_rel, 1 + cn_rel)
    p <- if (dual_mode == "random") runif(Z) else rep(1, Z)
    rb <- zone_retention(cb, cn, P, scale, p)
    rw <- zone_retention(cw, cn, P, scale, p)
    BR[i, ] <- (rw - rb) * 100
    cut[i, ] <- ((1 - rb) - (1 - rw)) / (1 - rb) * 100
  }
  list(BR = BR, rel_runoff_cut = cut)
}

rank_stability <- function(draws, baseline) {
  apply(draws, 1, function(d) suppressWarnings(cor(rank(d), rank(baseline))))
}

p_top_k <- function(draws, k = 3) {
  tops <- apply(draws, 1, function(d) order(-d)[seq_len(k)])
  tabulate(as.integer(tops), nbins = ncol(draws)) / nrow(draws)
}

# ---------------------------------------------------------------- self-test
if (sys.nframe() == 0 && "--selftest-core" %in% commandArgs(TRUE)) {
  for (a in list(c(48.77, 0.267), c(134.62, 0.110), c(172.72, 0.087)))
    cat(a[1], round(1 - runoff_depth(a[1], 95) / a[1], 3), "reported", a[2], "\n")
}

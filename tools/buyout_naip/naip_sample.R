# NAIP check of a sample of HCFCD buyout-proxy lots: what does aerial imagery show before and after acquisition?
#
# Usage (from the repository root):
#   Rscript tools/buyout_naip/naip_sample.R [results_dir] [out_dir]
#     results_dir  default analysis/results_hcfcd_watershed_pfds_zonal_undev (reads 26_buyout_lots.csv)
#     out_dir      default analysis/buyout_naip/ (gitignored)
#   Lot polygons come from analysis/data/socio/hcfcd_lots.gpkg (written by the notebook's socio section).
#
# Imagery: USDA NAIP via Microsoft Planetary Computer (STAC search + SAS-signed cloud-optimized GeoTIFFs).
# Needs network access to planetarycomputer.microsoft.com and naipeuwest.blob.core.windows.net.
# PC_BASE (environment variable) overrides the API base URL, for testing against a local mock server.
#
# Sample (seed 42), stratified by analysis unit in proportion to its lots:
#   A "before_after": 40 lots acquired 2013-2023 -> latest NAIP year before the acquisition year and latest NAIP year
#                     (Planetary Computer NAIP for Texas covers 2012-2024, every second year)
#   B "long_after":   20 lots acquired 2001-2005 -> earliest and latest NAIP year (both after acquisition)
# Per lot and image: mean NDVI inside the lot and the share of lot pixels with NDVI < NDVI_BARE (default 0.15;
# an analyst choice for "not vegetated": roofs, pavement, bare soil), plus image chips for visual review.
#
# NDVI is SUPPLEMENTARY only: NAIP is not radiometrically calibrated between years and the 2024 flight shows dry,
# brown grass, so the "bare" share rises after acquisition even where a house was replaced by grass. The evidence
# is the visual coding of the chips in tools/buyout_naip/naip_visual_codes.csv (one row per sampled lot, coded by
# eye on 2026-12-10: structure in the first/last image, cover in the last image, note). Re-code it if the sample changes.
suppressMessages({ library(sf); library(terra); library(httr); library(jsonlite) })
Sys.setenv(PROJ_NETWORK = "OFF"); sf_proj_network(FALSE)
args <- commandArgs(TRUE)
res_dir <- if (length(args) >= 1) args[1] else "analysis/results_hcfcd_watershed_pfds_zonal_undev"
out_dir <- if (length(args) >= 2) args[2] else "analysis/buyout_naip"
PC_BASE <- Sys.getenv("PC_BASE", "https://planetarycomputer.microsoft.com")
NDVI_BARE <- as.numeric(Sys.getenv("NDVI_BARE", "0.15"))
N_A <- 40; N_B <- 20; SEED <- 42; BUF_M <- 40
dir.create(file.path(out_dir, "chips"), recursive = TRUE, showWarnings = FALSE)

# ---- HTTP: report the server's reply on failure (status and the first characters), 4 tries
http_json <- function(url, query = list()) {
  last <- NULL
  for (k in 1:4) {
    r <- tryCatch(GET(url, query = query, timeout(120)), error = function(e) e)
    if (inherits(r, "error")) last <- conditionMessage(r)
    else {
      txt <- content(r, "text", encoding = "UTF-8")
      if (status_code(r) < 400) {
        j <- tryCatch(fromJSON(txt, simplifyVector = FALSE), error = function(e) NULL)
        if (!is.null(j)) return(j)
        last <- sprintf("HTTP %d but not JSON; reply starts: %s", status_code(r), substr(txt, 1, 300))
      } else last <- sprintf("HTTP %d; reply starts: %s", status_code(r), substr(txt, 1, 300))
    }
    if (k < 4) Sys.sleep(2^k)
  }
  stop(sprintf("request failed after 4 tries: %s\n  %s", url, last), call. = FALSE)
}

# NAIP items intersecting a lon/lat bbox: id, year, image href
stac_naip <- function(bb) {
  j <- http_json(paste0(PC_BASE, "/api/stac/v1/search"),
                 list(collections = "naip", bbox = paste(round(bb, 6), collapse = ","), limit = 100))
  if (is.null(j$features)) stop("STAC reply has no 'features': ", substr(toJSON(j, auto_unbox = TRUE), 1, 300), call. = FALSE)
  if (!length(j$features)) return(data.frame(id = character(), year = integer(), href = character()))
  do.call(rbind, lapply(j$features, function(f) data.frame(id = f$id, year = as.integer(substr(f$properties$datetime, 1, 4)),
                                                           href = f$assets$image$href, stringsAsFactors = FALSE)))
}

.tok <- new.env()
sas_token <- function() {
  if (!is.null(.tok$t) && Sys.time() < .tok$exp) return(.tok$t)
  j <- http_json(paste0(PC_BASE, "/api/sas/v1/token/naip"))
  if (is.null(j$token)) stop("SAS reply has no token: ", substr(toJSON(j, auto_unbox = TRUE), 1, 300), call. = FALSE)
  .tok$t <- j$token; .tok$exp <- Sys.time() + 30 * 60; j$token
}

# chip of one image around a lot (lot buffered by BUF_M), NDVI metrics inside the lot
read_chip <- function(href, lot) {
  r <- rast(paste0("/vsicurl/", href, if (grepl("^http", href) && !grepl("127\\.0\\.0\\.1|localhost", href)) paste0("?", sas_token()) else ""))
  lp <- st_transform(lot, crs(r)); box <- ext(vect(st_buffer(lp, BUF_M)))
  x <- crop(r, box)
  if (nlyr(x) < 4) stop("NAIP image has ", nlyr(x), " bands; NIR (band 4) is needed for NDVI: ", href)
  ndvi <- (x[[4]] - x[[1]]) / (x[[4]] + x[[1]])
  v <- terra::extract(ndvi, vect(lp), ID = FALSE)[[1]]; v <- v[is.finite(v)]
  list(img = x, lot = lp, ndvi_mean = if (length(v)) mean(v) else NA, bare_pct = if (length(v)) 100 * mean(v < NDVI_BARE) else NA, n = length(v))
}

# ---- sample
lots <- read.csv(file.path(res_dir, "26_buyout_lots.csv"), stringsAsFactors = FALSE, colClasses = c(HCAD_NUM = "character"))   # keep leading zeros
poly <- st_read("analysis/data/socio/hcfcd_lots.gpkg", quiet = TRUE)
lots <- lots[!is.na(lots$zone), ]
strat <- function(d, n) {
  set.seed(SEED); k <- pmax(round(n * table(d$zone) / nrow(d)), 0)
  while (sum(k) > n) { i <- which.max(k); k[i] <- k[i] - 1 }
  while (sum(k) < n) { i <- which.max(table(d$zone) - k); k[i] <- k[i] + 1 }
  do.call(rbind, lapply(names(k)[k > 0], function(z) { e <- d[d$zone == z, ]; e[sample(nrow(e), min(k[[z]], nrow(e))), ] }))
}
sa <- strat(lots[lots$year >= 2013 & lots$year <= 2023, ], N_A); sa$group <- "before_after"
sb <- strat(lots[lots$year >= 2001 & lots$year <= 2005, ], N_B); sb$group <- "long_after"
smp <- rbind(sa, sb)
write.csv(smp[, c("group", "lot", "HCAD_NUM", "legal", "year", "zone", "lon", "lat", "cat_before", "cat_last")],
          file.path(out_dir, "naip_sample_lots.csv"), row.names = FALSE)
cat(sprintf("sample: %d lots (%d before/after, %d long after) in %d units\n", nrow(smp), nrow(sa), nrow(sb), length(unique(smp$zone))))

# ---- imagery
rows <- list(); chips <- list()
for (i in seq_len(nrow(smp))) {
  s <- smp[i, ]; lot <- poly[poly$HCAD_NUM == s$HCAD_NUM, ][1, ]
  if (is.na(lot$HCAD_NUM)) stop("lot ", s$HCAD_NUM, " not found in hcfcd_lots.gpkg", call. = FALSE)
  bb <- st_bbox(st_transform(st_buffer(st_transform(lot, 3857), BUF_M), 4326))
  it <- stac_naip(bb); it <- it[order(it$year), ]; it <- it[!duplicated(it$year, fromLast = TRUE), ]
  pick <- if (s$group == "before_after") c(before = max(c(NA, it$year[it$year < s$year]), na.rm = TRUE), after = max(it$year))
          else c(first = min(it$year), last = max(it$year))
  pick <- pick[is.finite(pick)]
  for (nm in names(pick)) {
    h <- it$href[it$year == pick[[nm]]][1]
    ch <- tryCatch(read_chip(h, lot), error = function(e) { message("lot ", s$HCAD_NUM, " ", pick[[nm]], ": ", conditionMessage(e)); NULL })
    rows[[length(rows) + 1]] <- data.frame(group = s$group, HCAD_NUM = s$HCAD_NUM, acquired = s$year, zone = s$zone, image = nm,
                                           naip_year = pick[[nm]], ndvi_mean = if (is.null(ch)) NA else ch$ndvi_mean,
                                           bare_pct = if (is.null(ch)) NA else ch$bare_pct, lot_pixels = if (is.null(ch)) NA else ch$n)
    if (!is.null(ch)) chips[[paste(s$HCAD_NUM, nm)]] <- list(img = ch$img, lot = ch$lot, title = sprintf("%s %s (NAIP %d)\nacq. %d, %s", s$HCAD_NUM, nm, pick[[nm]], s$year, sub(" \\(.*", "", s$zone)))
  }
  cat(sprintf("  %d/%d %s: NAIP %s\n", i, nrow(smp), s$HCAD_NUM, paste(sprintf("%s %d", names(pick), pick), collapse = ", ")))
}
m <- do.call(rbind, rows); write.csv(m, file.path(out_dir, "naip_lot_metrics.csv"), row.names = FALSE)

# ---- chips: 4 lots (8 images) per page
keys <- names(chips); per <- 8
for (p in seq_len(ceiling(length(keys) / per))) {
  png(file.path(out_dir, "chips", sprintf("chips_%02d.png", p)), width = 2400, height = 1300, res = 160)
  par(mfrow = c(2, 4), mar = c(.5, .5, 3, .5))
  for (k in keys[((p - 1) * per + 1):min(p * per, length(keys))]) {
    c <- chips[[k]]; plotRGB(c$img, 1, 2, 3, stretch = "lin", axes = FALSE, mar = c(.5, .5, 3, .5))
    plot(vect(c$lot), add = TRUE, border = "yellow", lwd = 2); title(c$title, cex.main = .8)
  }
  dev.off()
}

# ---- summary: bare share before vs after (before/after group), first vs last (long-after group)
w <- reshape(m[, c("group", "HCAD_NUM", "image", "bare_pct")], idvar = c("group", "HCAD_NUM"), timevar = "image", direction = "wide")
summ <- rbind(
  data.frame(group = "before_after", n = sum(complete.cases(w[w$group == "before_after", c("bare_pct.before", "bare_pct.after")])),
             first = median(w$bare_pct.before, na.rm = TRUE), last = median(w$bare_pct.after, na.rm = TRUE),
             lots_bare_fell_by_20pp = sum(w$bare_pct.before - w$bare_pct.after >= 20, na.rm = TRUE)),
  data.frame(group = "long_after", n = sum(complete.cases(w[w$group == "long_after", c("bare_pct.first", "bare_pct.last")])),
             first = median(w$bare_pct.first, na.rm = TRUE), last = median(w$bare_pct.last, na.rm = TRUE),
             lots_bare_fell_by_20pp = sum(w$bare_pct.first - w$bare_pct.last >= 20, na.rm = TRUE)))
names(summ)[3:4] <- c("median_bare_pct_first_image", "median_bare_pct_last_image")
write.csv(summ, file.path(out_dir, "naip_summary.csv"), row.names = FALSE); print(summ)
cat("outputs in", out_dir, "\n")

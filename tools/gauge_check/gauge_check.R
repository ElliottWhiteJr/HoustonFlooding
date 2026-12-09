#!/usr/bin/env Rscript
# Gauge check of the cascade's volume upper bound (notebook section "Downstream cascade").
# The cascade passes every unit's added runoff, unchanged, to every unit downstream. This script asks whether observed storm
# volumes behave that way: for nested USGS gauge pairs (upstream gauges -> downstream gauge), is the event quickflow volume at
# the downstream gauge at least the sum of the upstream volumes, and how does that depend on the time window (timing,
# reservoir storage)? It also reports how much event peaks shrink compared with volumes.
#   Rscript tools/gauge_check/gauge_check.R            (run from the repo root)
# Daily mean discharge (USGS NWIS, parameter 00060, statistic 00003) is cached in analysis/data/usgs/ (gitignored); outputs go to
# analysis/gauge_check/ (gitignored).
invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "C.UTF-8")))
DATA <- "analysis/data/usgs"; OUT <- "analysis/gauge_check"
dir.create(DATA, showWarnings = FALSE, recursive = TRUE); dir.create(OUT, showWarnings = FALSE, recursive = TRUE)
START <- "2015-01-01"; END <- "2025-12-31"
CFS_DAY_TO_MM3 <- 0.0283168466 * 86400 / 1e6          # one cfs for one day, in million m3
SQMI_KM2 <- 2.58998811

# Reaches: upstream gauge(s) -> downstream gauge, chosen so the upstream gauges are nested in the downstream drainage area.
REACHES <- list(
  list(id = "cypress_1", name = "Cypress Ck: Katy-Hockley -> House-Hahl", up = "08068720", down = "08068740", kind = "channel"),
  list(id = "cypress_2", name = "Cypress Ck: House-Hahl -> Grant Rd", up = "08068740", down = "08068800", kind = "channel"),
  list(id = "cypress_3", name = "Cypress Ck: Grant Rd -> Westfield", up = "08068800", down = "08069000", kind = "channel"),
  list(id = "spring", name = "Spring Ck: Tomball -> Spring", up = "08068275", down = "08068500", kind = "channel"),
  list(id = "wfork_1", name = "W Fk San Jacinto: Conroe -> Porter", up = "08068000", down = "08068090", kind = "channel"),
  list(id = "wfork_2", name = "W Fk San Jacinto: Porter + Spring + Cypress -> Humble", up = c("08068090", "08068500", "08069000"),
       down = "08069500", kind = "confluence"),
  list(id = "efork", name = "E Fk San Jacinto: Cleveland -> New Caney", up = "08070000", down = "08070200", kind = "channel"),
  list(id = "buffalo_res", name = "Buffalo: inflows to Addicks and Barker -> below the dams", up = c("08072600", "08072680", "08072730", "08072760"),
       down = "08073500", kind = "reservoir"),
  list(id = "buffalo_1", name = "Buffalo: Katy -> SH 6 (Barker pool)", up = "08072300", down = "08072600", kind = "reservoir"),
  list(id = "buffalo_2", name = "Buffalo: below the dams -> Piney Point", up = "08073500", down = "08073700", kind = "channel"),
  list(id = "whiteoak", name = "White Oak: Alabonson -> Houston", up = "08074020", down = "08074500", kind = "channel"),
  list(id = "brays_1", name = "Brays: Alief -> Gessner", up = "08074760", down = "08074810", kind = "channel"),
  list(id = "brays_2", name = "Brays: Gessner -> Houston", up = "08074810", down = "08075000", kind = "channel"),
  list(id = "sims", name = "Sims: Hiram Clarke -> Houston", up = "08075400", down = "08075500", kind = "channel"),
  list(id = "greens", name = "Greens: US 75 -> Houston", up = "08075900", down = "08076000", kind = "channel"))
WINDOWS <- c(7, 14, 30)         # days from the event start (the trough before the rise); 30 days lets the Addicks/Barker releases pass
N_EVENTS <- 12                  # largest independent events per reach (by the summed peak daily flow of the upstream gauges,
                                # i.e. the storm, not the downstream response, which below Addicks and Barker is a controlled release)
SEP <- 21                       # days between events
NAMED <- c(`2015-05-26` = "Memorial Day 2015", `2016-04-18` = "Tax Day 2016", `2017-08-27` = "Harvey 2017",
           `2019-09-19` = "Imelda 2019", `2024-05-02` = "May 2024", `2024-07-08` = "Beryl 2024")

# ------------------------------------------------------------------ download (cached; report the server's reply on failure)
fetch <- function(url, dest) {
  if (file.exists(dest) && file.size(dest) > 0) return(dest)
  tmp <- paste0(dest, ".part")
  st <- tryCatch(utils::download.file(url, tmp, quiet = TRUE, mode = "wb"), error = function(e) conditionMessage(e))
  if (!identical(st, 0L)) stop("download failed: ", url, "\n  ", st)
  head <- readChar(tmp, min(400, file.size(tmp)), useBytes = TRUE)
  if (!grepl("^#|agency_cd", head)) { unlink(tmp); stop("unexpected reply from ", url, ":\n  ", substr(head, 1, 300)) }
  file.rename(tmp, dest); dest
}
sites <- unique(unlist(lapply(REACHES, function(r) c(r$up, r$down))))
site_file <- fetch(paste0("https://waterservices.usgs.gov/nwis/site/?format=rdb&siteOutput=expanded&sites=", paste(sites, collapse = ",")),
                   file.path(DATA, "gauge_check_sites.rdb"))
dv_file <- fetch(paste0("https://waterservices.usgs.gov/nwis/dv/?format=rdb&parameterCd=00060&statCd=00003&startDT=", START,
                        "&endDT=", END, "&sites=", paste(sites, collapse = ",")), file.path(DATA, "gauge_check_dv.rdb"))

read_rdb <- function(f) {
  l <- readLines(f, warn = FALSE); l <- l[!startsWith(l, "#")]
  hdr <- which(startsWith(l, "agency_cd")); out <- list()
  for (k in seq_along(hdr)) {               # one block per site in a multi-site reply
    end <- if (k < length(hdr)) hdr[k + 1] - 1 else length(l)
    if (end <= hdr[k] + 1) next
    d <- utils::read.delim(text = paste(l[c(hdr[k], (hdr[k] + 2):end)], collapse = "\n"), colClasses = "character")
    out[[k]] <- d
  }
  out
}
si <- read_rdb(site_file)[[1]]
area_km2 <- setNames(as.numeric(si$drain_area_va) * SQMI_KM2, si$site_no); sname <- setNames(si$station_nm, si$site_no)
Q <- list()
for (d in read_rdb(dv_file)) {
  vc <- grep("_00060_00003$", names(d), value = TRUE)[1]; if (is.na(vc)) next
  q <- suppressWarnings(as.numeric(d[[vc]])); q[q < 0] <- NA
  Q[[d$site_no[1]]] <- setNames(q, d$datetime)
}
days <- as.character(seq(as.Date(START), as.Date(END), by = "day"))
QM <- sapply(sites, function(s) if (is.null(Q[[s]])) rep(NA_real_, length(days)) else unname(Q[[s]][days]))
rownames(QM) <- days
missing <- setdiff(sites, names(Q)); if (length(missing)) cat("No daily mean discharge for:", missing, "\n")

# ------------------------------------------------------------------ events and volumes
pick_events <- function(q) {
  ev <- integer(); o <- order(q, decreasing = TRUE, na.last = NA)
  for (i in o) { if (all(abs(i - ev) > SEP)) ev <- c(ev, i); if (length(ev) >= N_EVENTS) break }
  ev
}
# quickflow volume: flow above a constant baseflow (the gauge's lowest daily flow in the window, so a recession from an
# earlier event is not counted as negative), summed over L days
quick <- function(q, s, L) {
  if (s < 1 || s + L - 1 > length(q)) return(NA_real_)
  w <- q[s:(s + L - 1)]; b <- suppressWarnings(min(w, na.rm = TRUE))
  if (!is.finite(b) || mean(is.na(w)) > 0.1) return(NA_real_)
  sum(pmax(w - b, 0), na.rm = TRUE) * CFS_DAY_TO_MM3
}
rows <- list()
for (r in REACHES) {
  if (!all(c(r$up, r$down) %in% names(Q))) next
  A_up <- sum(area_km2[r$up]); A_dn <- area_km2[[r$down]]
  ok <- rowSums(is.na(QM[, c(r$up, r$down), drop = FALSE])) == 0
  qu <- ifelse(ok, rowSums(QM[, r$up, drop = FALSE]), NA)
  for (pk in pick_events(qu)) {
    # event start: the day of lowest combined flow of the reach's gauges in the 3 days before the upstream peak (these
    # basins rise within a day or two; a longer look-back can put the start, and a short window, before the storm)
    if (pk <= 8) next
    s <- (pk - 3) + which.min(rowSums(QM[(pk - 3):(pk - 1), c(r$up, r$down), drop = FALSE])) - 1
    for (L in WINDOWS) {
      vu <- sum(vapply(r$up, function(g) quick(QM[, g], s, L), 0)); vd <- quick(QM[, r$down], s, L)
      rows[[length(rows) + 1]] <- data.frame(
        reach = r$id, reach_name = r$name, kind = r$kind, up = paste(r$up, collapse = "+"), down = r$down,
        area_up_km2 = A_up, area_down_km2 = A_dn, local_area_pct = (A_dn - A_up) / A_dn * 100,
        peak_date = days[pk], event = if (days[pk] %in% names(NAMED)) NAMED[[days[pk]]] else
          { nm <- names(NAMED)[abs(as.Date(names(NAMED)) - as.Date(days[pk])) <= 5]; if (length(nm)) NAMED[[nm[1]]] else "" },
        window_days = L, V_up_Mm3 = vu, V_down_Mm3 = vd, continuity_ratio = vd / vu,
        depth_up_mm = vu / A_up * 1e3, depth_down_mm = vd / A_dn * 1e3,
        incremental_depth_mm = (vd - vu) / (A_dn - A_up) * 1e3,
        peak_up_cfs = sum(apply(QM[s:min(s + 10, nrow(QM)), r$up, drop = FALSE], 2, max)),
        peak_down_cfs = max(QM[s:min(s + 10, nrow(QM)), r$down]),
        stringsAsFactors = FALSE)
    }
  }
}
ev <- do.call(rbind, rows)
ev$peak_ratio <- ev$peak_down_cfs / ev$peak_up_cfs
ev$volume_kept <- ev$V_down_Mm3 >= ev$V_up_Mm3
write.csv(ev, file.path(OUT, "gauge_events.csv"), row.names = FALSE)

# ------------------------------------------------------------------ summary per reach and window
sm <- do.call(rbind, lapply(split(ev, list(ev$reach, ev$window_days), drop = TRUE), function(d) data.frame(
  reach = d$reach[1], reach_name = d$reach_name[1], kind = d$kind[1], window_days = d$window_days[1], events = sum(is.finite(d$continuity_ratio)),
  local_area_pct = round(d$local_area_pct[1], 1),
  median_continuity_ratio = round(median(d$continuity_ratio, na.rm = TRUE), 2),
  min_continuity_ratio = round(min(d$continuity_ratio, na.rm = TRUE), 2),
  events_volume_kept = sum(d$volume_kept, na.rm = TRUE),
  median_depth_up_mm = round(median(d$depth_up_mm, na.rm = TRUE), 1),
  median_incremental_depth_mm = round(median(d$incremental_depth_mm, na.rm = TRUE), 1),
  median_peak_ratio = round(median(d$peak_ratio, na.rm = TRUE), 2),
  area_ratio = round(d$area_down_km2[1] / d$area_up_km2[1], 2),
  # < 1: the downstream peak grows less than the drainage area does (peaks attenuate); volumes are compared directly above
  median_peak_per_area_ratio = round(median(d$peak_ratio, na.rm = TRUE) / (d$area_down_km2[1] / d$area_up_km2[1]), 2),
  median_volume_per_area_ratio = round(median(d$continuity_ratio, na.rm = TRUE) / (d$area_down_km2[1] / d$area_up_km2[1]), 2))))
sm <- sm[order(match(sm$reach, vapply(REACHES, `[[`, "", "id")), sm$window_days), ]
write.csv(sm, file.path(OUT, "gauge_reach_summary.csv"), row.names = FALSE)
print(sm[, c("reach", "window_days", "events", "local_area_pct", "median_continuity_ratio", "min_continuity_ratio",
             "events_volume_kept", "median_depth_up_mm", "median_incremental_depth_mm", "median_peak_ratio", "area_ratio",
             "median_peak_per_area_ratio", "median_volume_per_area_ratio")], row.names = FALSE)
# ------------------------------------------------------------------ figure: volume and peak continuity per event
# Each dot is one event. Volume: downstream quickflow / upstream quickflow, divided by the drainage-area ratio, so 1 means the
# downstream gauge yields the same depth as the upstream gauges (no loss, no extra yield). A ratio below 1/area ratio (the
# grey tick) would mean the downstream gauge passed less volume than arrived from upstream.
png(file.path(OUT, "figG1_gauge_continuity.png"), width = 11, height = 6.2, units = "in", res = 300, pointsize = 10,
    type = if (capabilities("cairo")) "cairo" else "Xlib")
ord <- vapply(REACHES, `[[`, "", "id"); ord <- ord[ord %in% ev$reach]; nm <- setNames(vapply(REACHES, `[[`, "", "name"), vapply(REACHES, `[[`, "", "id"))
kd <- setNames(vapply(REACHES, `[[`, "", "kind"), vapply(REACHES, `[[`, "", "id"))
par(mfrow = c(1, 2), mar = c(4.2, 17, 2.5, 1), oma = c(3, 0, 0, 0), cex.lab = .9, cex.axis = .85, cex.main = 1)
y <- rev(seq_along(ord)); wcol <- c(`7` = "#fdae61", `14` = "#2c7bb6", `30` = "#1a9641")
plot(NA, xlim = c(0, 2.5), ylim = c(.5, length(ord) + .5), yaxt = "n", xlab = "Volume ratio / drainage-area ratio",
     ylab = "", main = "(a) Event volume, downstream vs upstream")
axis(2, y, paste0(nm[ord], ifelse(kd[ord] == "reservoir", " *", "")), las = 1, cex.axis = .72)
abline(v = 1, lty = 2, col = "grey40")
for (i in seq_along(ord)) {
  ar <- ev$area_down_km2[ev$reach == ord[i]][1] / ev$area_up_km2[ev$reach == ord[i]][1]
  segments(1 / ar, y[i] - .4, 1 / ar, y[i] + .4, col = "grey55", lwd = 2)
  for (L in WINDOWS) { d <- ev[ev$reach == ord[i] & ev$window_days == L, ]
    points(pmin(d$continuity_ratio / ar, 2.5), y[i] + c(`7` = .22, `14` = 0, `30` = -.22)[[as.character(L)]] + runif(nrow(d), -.06, .06),
           pch = 16, cex = .6, col = adjustcolor(wcol[[as.character(L)]], .8)) }
}
plot(NA, xlim = c(0, 2.5), ylim = c(.5, length(ord) + .5), yaxt = "n", xlab = "Peak ratio / drainage-area ratio",
     ylab = "", main = "(b) Event peak (daily mean flow)")
axis(2, y, paste0(nm[ord], ifelse(kd[ord] == "reservoir", " *", "")), las = 1, cex.axis = .72); abline(v = 1, lty = 2, col = "grey40")
for (i in seq_along(ord)) { d <- ev[ev$reach == ord[i] & ev$window_days == WINDOWS[1], ]
  ar <- d$area_down_km2[1] / d$area_up_km2[1]
  points(pmin(d$peak_ratio / ar, 2.5), y[i] + runif(nrow(d), -.1, .1), pch = 16, cex = .6, col = adjustcolor("grey20", .7)) }
par(fig = c(0, 1, 0, 1), oma = c(0, 0, 0, 0), mar = c(0, 0, 0, 0), new = TRUE); plot.new()
legend("bottom", c("volume over 7 days", "over 14 days", "over 30 days", "grey tick: downstream volume = upstream volume",
                   "dashed line: same depth per unit area", "* reservoir-affected"),
       pch = c(16, 16, 16, NA, NA, NA), col = c(wcol, NA, NA, NA), bty = "n", ncol = 3, cex = .85)
invisible(dev.off())
cat("wrote", file.path(OUT, "gauge_events.csv"), ", gauge_reach_summary.csv and figG1_gauge_continuity.png\n")

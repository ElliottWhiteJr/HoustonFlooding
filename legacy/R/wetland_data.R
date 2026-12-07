# wetland_data.R - download and align every input for the NE Houston / Baytown wetland analysis.
# Packages: terra, sf, httr, jsonlite.   Everything is cached under ./data.
#
# Sources (public, no keys): USGS WBD (HUC12), NOAA C-CAP 30 m land cover, NOAA C-CAP wetland
# potential, USDA-NRCS Soil Data Access (SSURGO), NOAA Atlas 14 (PFDS).
# The 2021 C-CAP raster, clipped to the study area, defines the master grid; everything else is
# projected onto it (nearest neighbour), so all vectors line up pixel for pixel.
#
# NOTE: written from the endpoints' documentation. The network calls were NOT executed by the
# author; run  Rscript wetland_analysis.R --check  first to see which endpoints respond.

# PROJ network grids OFF: if cdn.proj.org is unreachable (firewall, offline), PROJ can silently mangle the
# first coordinate transformation of a session. The grids only shift NAD83/WGS84 by ~1-2 m (< 30 m pixel).
Sys.setenv(PROJ_NETWORK = "OFF")
suppressPackageStartupMessages({library(terra); library(sf); library(httr); library(jsonlite)})
invisible(sf::sf_proj_network(FALSE))

DATA <- "data"
UA <- user_agent("wetland-restoration-analysis/1.0 (research)")
WBD_URL <- "https://hydro.nationalmap.gov/arcgis/rest/services/wbd/MapServer/6/query"
CCAP_BASE <- paste0("https://coastalimagery.blob.core.windows.net/ccap-landcover/",
                    "CCAP_bulk_download/Regional_30meter_Land_Cover/")
CCAP_FILES <- c(`1996` = "conus_1996_ccap_landcover_20200311.tif",
                `2001` = "conus_2001_ccap_landcover_20200311.tif",
                `2006` = "conus_2006_ccap_landcover_20200311.tif",
                `2010` = "conus_2010_ccap_landcover_20200311.tif",
                `2016` = "conus_2016_ccap_landcover_20200311.tif",
                `2021` = "conus_2021_ccap_landcover_20241217.tif")   # re-check names if NOAA re-versions
# The wetland-potential zip is listed under the same name on three NOAA hosts; they are tried in order
# (index pages are also read, so a renamed file is still found).
WETPOT_FILE <- "conus_ccap_wetland_potential_clean_20201030.zip"
WETPOT_DIRS <- c("https://coast.noaa.gov/htdata/raster1/landcover/bulkdownload/wetlandpotential/",
                 "https://ocmgeodatastor1.blob.core.windows.net/ccap/bulk_download/C-CAP_Regional_30-meter_Data/Wetland_Potential_Layer/",
                 "https://coastalimagery.blob.core.windows.net/ccap-landcover/CCAP_bulk_download/Regional_30meter_Wetland_Potential_Layer/")
WETPOT_ZIP <- paste0(WETPOT_DIRS[1], WETPOT_FILE)
SDA_URL <- "https://sdmdataaccess.sc.egov.usda.gov/Tabular/post.rest"
# Harris County Flood Control District watersheds (Harris County GIS; fields WTSHNAME, WTSHUNIT)
HCFCD_URL <- "https://www.gis.hctx.net/arcgishcpid/rest/services/HCFCD/Watershed/MapServer/1/query"
PFDS_URL <- "https://hdsc.nws.noaa.gov/cgi-bin/hdsc/new/fe_text_mean.csv"

HUC12_NAMES <- c("Headwaters Greens Bayou", "Upper Greens Bayou", "Halls Bayou",
  "Little Whiteoak Bayou-Whiteoak Bayou", "Middle Greens Bayou", "Lower Greens Bayou",
  "Hunting Bayou", "North Dayton Oil Field-Cedar Bayou", "Seaberg Reservoir-Cedar Bayou",
  "Red Bud Lake-Cedar Bayou", "Cedar Bayou Lake-Cedar Bayou",
  "Highlands Reservoir-San Jacinto River", "Ellis Branch-Cedar Bayou",
  "Goose Creek-Frontal Galveston Bay", "Cedar Point Lateral-Cedar Bayou")
# Names as written in the paper -> other names accepted from the current WBD. The paper's names are
# kept as labels everywhere (tables, figures, the Table-2 check); the WBD name is kept as `wbd_name`.
# Add an entry here if fetch_huc12() reports a missing name and lists the WBD candidate.
HUC12_ALIASES <- list(`Seaberg Reservoir-Cedar Bayou` = "Seaberg Reservoir Number 1-Cedar Bayou")
HSG_CODE <- c(A = 1L, B = 2L, C = 3L, D = 4L, `B/D` = 5L, `C/D` = 6L, `A/D` = 7L)

http_get <- function(url, query = NULL, tries = 4) {
  for (k in seq_len(tries)) {
    r <- tryCatch(GET(url, UA, query = query, timeout(180)), error = function(e) NULL)
    if (!is.null(r) && status_code(r) < 400) return(r)
    if (k == tries) stop(sprintf("GET failed: %s (status %s)", url, if (is.null(r)) "none" else status_code(r)))
    Sys.sleep(2^k)
  }
}

# ------------------------------------------------------------ 1. subwatersheds
# Candidate WBD names for subwatersheds that did not match (searches all Texas HUC12s by keyword)
huc12_candidates <- function(missing) {
  keys <- unique(unlist(lapply(missing, function(n) {
    first <- strsplit(n, "-", fixed = TRUE)[[1]][1]; c(first, strsplit(first, " ")[[1]][1]) })))
  where <- sprintf("states LIKE '%%TX%%' AND (%s)",
                   paste(sprintf("name LIKE '%%%s%%'", gsub("'", "''", keys)), collapse = " OR "))
  r <- http_get(WBD_URL, query = list(where = where, outFields = "huc12,name", returnGeometry = "false", f = "json"))
  f <- fromJSON(content(r, "text", encoding = "UTF-8"))$features
  if (is.null(f) || !length(f)) return(data.frame(huc12 = character(), name = character()))
  a <- f$attributes; a[order(a$name), c("huc12", "name")]
}

# HUC12 subwatersheds as an sf object (EPSG:4326), with `name` = the paper's name.
#   codes : optional named character vector c(`paper name` = "120402030101", ...) - the most reliable
#           route; selects by HUC12 code instead of by name.
#   where : optional ArcGIS SQL for other selections (e.g. scale-up: "huc12 LIKE '12040104%'").
fetch_huc12 <- function(names = HUC12_NAMES, aliases = HUC12_ALIASES, codes = NULL, where = NULL,
                        out = file.path(DATA, "huc12.gpkg")) {
  dir.create(DATA, showWarnings = FALSE)
  if (file.exists(out)) return(st_read(out, quiet = TRUE))
  accepted <- lapply(setNames(names, names), function(n) unique(c(n, aliases[[n]])))
  mode <- if (!is.null(codes)) "codes" else if (is.null(where)) "names" else "where"
  if (mode == "codes")
    where <- sprintf("huc12 IN (%s)", paste(sprintf("'%s'", codes), collapse = ","))
  if (mode == "names")
    where <- sprintf("huc12 LIKE '1204%%' AND name IN (%s)",          # 1204 = Galveston Bay-San Jacinto
                     paste(sprintf("'%s'", gsub("'", "''", unlist(accepted))), collapse = ","))
  r <- http_get(WBD_URL, query = list(where = where, outFields = "huc12,name,areasqkm,states",
                                      outSR = 4326, returnGeometry = "true", f = "geojson"))
  gdf <- st_read(content(r, "text", encoding = "UTF-8"), quiet = TRUE)
  if (mode != "where") {
    gdf$wbd_name <- gdf$name
    gdf$name <- if (mode == "codes") {
      if (is.null(base::names(codes))) gdf$wbd_name else base::names(codes)[match(gdf$huc12, codes)]
    } else vapply(gdf$wbd_name, function(w) {
      k <- which(vapply(accepted, function(a) w %in% a, logical(1))); if (length(k)) base::names(accepted)[k[1]] else NA_character_
    }, character(1))
    want <- if (mode == "codes") (if (is.null(base::names(codes))) gdf$wbd_name else base::names(codes)) else names
    missing <- setdiff(want, gdf$name)
    dups <- unique(gdf$name[duplicated(gdf$name)])
    if (length(dups)) stop("More than one WBD unit matched: ", paste(dups, collapse = "; "),
                           ". Select by HUC12 code instead: fetch_huc12(codes = ...).")
    if (length(missing)) {
      msg <- sprintf("Expected %d HUC12s, got %d; not found: %s.", length(want), nrow(gdf), paste(missing, collapse = "; "))
      if (mode == "names") {
        cand <- tryCatch(huc12_candidates(missing), error = function(e) NULL)
        if (!is.null(cand) && nrow(cand)) {
          cat("\nWBD subwatersheds whose names contain the missing keywords:\n"); print(cand, row.names = FALSE)
          msg <- paste0(msg, "\nPick the right one(s) from the list printed above, then either add an alias, e.g.\n",
                        "  HUC12_ALIASES[[\"", missing[1], "\"]] <- \"<WBD name from the list>\"\n",
                        "or select every subwatershed by HUC12 code: fetch_huc12(codes = c(`paper name` = \"<huc12>\", ...)).")
        } else msg <- paste0(msg, "\nNo similar WBD names found. Use the HUC12 codes from the original study-area shapefile: ",
                             "fetch_huc12(codes = c(`paper name` = \"<huc12>\", ...)).")
      }
      stop(msg, call. = FALSE)
    }
  }
  st_write(gdf, out, quiet = TRUE)
  gdf
}

# ------------------------------------------------------ 1b. HCFCD watersheds (county scale)
# ArcGIS REST helpers. Every server reply is checked: an ArcGIS error message, or a reply that is not
# JSON (e.g. an HTML block page), is reported verbatim instead of being swallowed.
arcgis_text <- function(url, query) content(http_get(url, query), "text", encoding = "UTF-8")
arcgis_check <- function(txt, what) {
  j <- tryCatch(fromJSON(txt, simplifyVector = TRUE), error = function(e) NULL)
  if (is.null(j)) stop(what, ": server reply is not JSON. First 300 characters:\n", substr(txt, 1, 300), call. = FALSE)
  if (!is.null(j$error))
    stop(sprintf("%s: ArcGIS error %s: %s %s", what, j$error$code, j$error$message,
                 paste(unlist(j$error$details), collapse = " ")), call. = FALSE)
  j
}
arcgis_layer_info <- function(url) {
  j <- tryCatch(arcgis_check(arcgis_text(sub("/query$", "", url), list(f = "json")), "layer info"),
                error = function(e) list(error_text = conditionMessage(e)))
  if (!is.null(j$error_text)) return(paste("layer info unavailable:", j$error_text))
  flds <- if (is.data.frame(j$fields)) paste(j$fields$name, collapse = ", ") else "?"
  sprintf("layer '%s' (type %s); capabilities: %s; maxRecordCount: %s; fields: %s",
          j$name, j$type, j$capabilities, j$maxRecordCount, flds)
}
read_geojson <- function(txt, what) {
  if (grepl('^\\s*\\{\\s*"error"', txt)) arcgis_check(txt, what)          # ArcGIS error in place of GeoJSON
  tryCatch(st_read(txt, quiet = TRUE), error = function(e)
    stop(what, ": could not read GeoJSON. First 300 characters:\n", substr(txt, 1, 300), call. = FALSE))
}

# Download all features of a layer as sf (EPSG:4326). Strategy, most robust first:
#   1. ask for the object IDs, then fetch features in batches with "<OID field> IN (...)"
#      (avoids returnCountOnly and resultOffset paging, which some servers do not support);
#   2. if the ID request fails, one unpaged request (warns if it may be truncated);
#   3. if that fails too, stop with the server's own messages, a layer summary, and a test URL.
arcgis_geojson <- function(url, where = "1=1", fields = "*", extra = list(), batch = 500) {
  geo_q <- function(w) c(list(where = w, outFields = fields, outSR = 4326, returnGeometry = "true", f = "geojson"), extra)
  ids <- tryCatch({
    j <- arcgis_check(arcgis_text(url, c(list(where = where, returnIdsOnly = "true", f = "json"), extra)), "object-ID request")
    if (is.null(j$objectIdFieldName)) stop("object-ID request: reply has no objectIdFieldName", call. = FALSE)
    list(field = j$objectIdFieldName, ids = sort(as.numeric(unlist(j$objectIds))))
  }, error = function(e) e)
  if (!inherits(ids, "error")) {
    if (!length(ids$ids)) stop("no features match where = ", where, " at ", url, call. = FALSE)
    parts <- lapply(split(ids$ids, ceiling(seq_along(ids$ids) / batch)), function(b)
      read_geojson(arcgis_text(url, geo_q(sprintf("%s IN (%s)", ids$field, paste(format(b, scientific = FALSE, trim = TRUE), collapse = ",")))),
                   "feature request"))
    out <- do.call(rbind, parts)
    if (nrow(out) != length(ids$ids)) warning(sprintf("expected %d features from %s, received %d", length(ids$ids), url, nrow(out)))
    return(out)
  }
  message("Object-ID request failed (", conditionMessage(ids), "); trying one unpaged request.")
  info <- arcgis_layer_info(url)
  out <- tryCatch(read_geojson(arcgis_text(url, geo_q(where)), "unpaged request"), error = function(e) e)
  if (inherits(out, "error") || !nrow(out)) {
    test <- paste0(url, "?where=1%3D1&outFields=*&returnGeometry=false&f=json")
    stop("Could not download ", url, "\n  1) ", conditionMessage(ids), "\n  2) ",
         if (inherits(out, "error")) conditionMessage(out) else "no features returned",
         "\n  Layer: ", info, "\n  Open this in a browser to see what the server returns:\n  ", test, call. = FALSE)
  }
  mrc <- suppressWarnings(as.numeric(sub(".*maxRecordCount: ([0-9]+).*", "\\1", info)))
  if (!is.na(mrc) && nrow(out) >= mrc) warning("received ", nrow(out), " features = the server maximum; the download may be truncated")
  out
}

# The HCFCD watershed layer, dissolved to one polygon per watershed (unit letter + name).
# HCFCD lists 23 major watersheds; the count found is printed so it can be checked.
# local_file: optional path to an HCFCD watershed file you downloaded yourself (shapefile, GeoPackage,
# GeoJSON), for when the county GIS server cannot be reached from your network.
fetch_hcfcd_watersheds <- function(out = file.path(DATA, "hcfcd_watersheds.gpkg"),
                                   name_field = "WTSHNAME", unit_field = "WTSHUNIT", local_file = "") {
  dir.create(DATA, showWarnings = FALSE)
  if (file.exists(out)) return(st_read(out, quiet = TRUE))
  w <- if (nzchar(local_file)) st_transform(st_read(local_file, quiet = TRUE), 4326) else arcgis_geojson(HCFCD_URL)
  if (!all(c(name_field, unit_field) %in% names(w)))
    stop("HCFCD layer fields have changed. Fields found: ", paste(setdiff(names(w), "geometry"), collapse = ", "),
         ". Pass the right ones: fetch_hcfcd_watersheds(name_field = ..., unit_field = ...)")
  w <- st_make_valid(w)
  key <- paste(w[[unit_field]], w[[name_field]], sep = "|")
  ws <- do.call(rbind, lapply(split(seq_len(nrow(w)), key), function(i)
    st_sf(unit = w[[unit_field]][i[1]], wtsh = w[[name_field]][i[1]], n_parts = length(i),
          geometry = st_union(st_geometry(w)[i]))))
  ws$name <- sprintf("%s (%s)", tools::toTitleCase(tolower(trimws(ws$wtsh))), ws$unit)
  ws$area_km2 <- as.numeric(st_area(st_transform(ws, 5070))) / 1e6
  ws <- ws[order(ws$unit), ]
  cat(sprintf("HCFCD watershed layer: %d features dissolved to %d watersheds (HCFCD lists 23)\n", nrow(w), nrow(ws)))
  print(st_drop_geometry(ws)[, c("unit", "name", "n_parts", "area_km2")], row.names = FALSE, digits = 4)
  st_write(ws, out, quiet = TRUE)
  ws
}

# HUC12s that intersect an area (e.g. the HCFCD watersheds), each assigned to the area polygon it
# overlaps most (`group`). clip = TRUE trims HUC12s to the area so the domain equals the HCFCD
# footprint; HUC12s overlapping less than min_overlap_km2 (boundary slivers) are dropped.
fetch_huc12_in <- function(area, clip = TRUE, min_overlap_km2 = 2,
                           out = file.path(DATA, sprintf("huc12_in_area_%s.gpkg", if (clip) "clipped" else "whole"))) {
  dir.create(DATA, showWarnings = FALSE)
  if (file.exists(out)) return(st_read(out, quiet = TRUE))
  bb <- st_bbox(st_transform(area, 4326))
  env <- list(geometry = paste(bb[c("xmin", "ymin", "xmax", "ymax")], collapse = ","),
              geometryType = "esriGeometryEnvelope", inSR = 4326, spatialRel = "esriSpatialRelIntersects")
  h <- arcgis_geojson(WBD_URL, fields = "huc12,name,areasqkm,states", extra = env)
  ha <- st_transform(st_make_valid(h), 5070); aa <- st_transform(st_make_valid(area), 5070)
  ov <- suppressWarnings(st_intersection(ha[, c("huc12")], aa[, c("name")]))
  ov$a_km2 <- as.numeric(st_area(ov)) / 1e6
  tot <- tapply(ov$a_km2, ov$huc12, sum)
  best <- ov[order(-ov$a_km2), ]; best <- best[!duplicated(best$huc12), ]
  ha <- ha[ha$huc12 %in% names(tot)[tot >= min_overlap_km2], ]
  ha$group <- best$name[match(ha$huc12, best$huc12)]
  ha$overlap_km2 <- as.numeric(tot[ha$huc12])
  ha$wbd_name <- ha$name
  ha$name <- sprintf("%s (%s)", ha$wbd_name, ha$huc12)
  if (clip) ha <- suppressWarnings(st_intersection(ha, st_union(aa)))
  ha <- st_transform(ha, 4326)
  cat(sprintf("%d HUC12s kept (%s to the area; slivers < %g km2 dropped) across %d groups\n",
              nrow(ha), if (clip) "clipped" else "whole units, not clipped", min_overlap_km2, length(unique(ha$group))))
  st_write(ha, out, quiet = TRUE)
  ha
}

# ------------------------------------------------------ 2/3. master grid + rasters
padded_extent <- function(gdf, crs_target, pad = 90) {
  e <- ext(project(vect(gdf), crs_target))
  ext(e[1] - pad, e[2] + pad, e[3] - pad, e[4] + pad)
}

master_grid <- function(gdf, year = 2021) {
  r <- rast(paste0("/vsicurl/", CCAP_BASE, CCAP_FILES[as.character(year)]))
  crop(r, padded_extent(gdf, crs(r)), snap = "out")        # reads only the window
}

# crop the source to the grid's footprint (in the source CRS), then project
warp_to_grid <- function(src, grid, method = "near") {
  if (is.character(src)) src <- rast(src)
  fp <- st_transform(st_as_sf(as.polygons(ext(grid), crs = crs(grid))), crs(src))
  e <- ext(vect(fp))
  src <- crop(src, ext(e[1] - 300, e[2] + 300, e[3] - 300, e[4] + 300), snap = "out")
  project(src, grid, method = method)
}

landcover <- function(year, grid) warp_to_grid(paste0("/vsicurl/", CCAP_BASE, CCAP_FILES[as.character(year)]), grid)

# Candidate download URLs: links to wetland-potential zips found on each host's listing page, then the
# known file name on each host.
wetpot_candidates <- function(dirs = WETPOT_DIRS, file = WETPOT_FILE) {
  found <- unlist(lapply(dirs, function(d) {
    txt <- tryCatch(content(GET(paste0(d, if (grepl("blob.core", d)) "index.html" else ""), UA, timeout(60)),
                            "text", encoding = "UTF-8"), error = function(e) "")
    h <- regmatches(txt, gregexpr('href="[^"]*wetland_potential[^"]*\\.zip"', txt, ignore.case = TRUE))[[1]]
    h <- sub('^href="', "", sub('"$', "", h))
    ifelse(grepl("^https?://", h), h, paste0(d, sub("^\\./", "", h)))
  }))
  unique(c(found, paste0(dirs, file)))
}

# Download to a temporary file; accept it only if the HTTP status is OK, it is big enough, and it is a
# readable zip. Returns TRUE or a one-line reason.
download_verified <- function(url, dest, min_bytes = 50e6) {
  tmp <- paste0(dest, ".part"); on.exit(unlink(tmp), add = TRUE)
  cat("  trying", url, "\n")
  r <- tryCatch(GET(url, UA, write_disk(tmp, overwrite = TRUE), timeout(3600), if (interactive()) progress()),
                error = function(e) e)
  if (inherits(r, "error")) return(paste("connection failed:", conditionMessage(r)))
  if (status_code(r) >= 400) return(paste("HTTP", status_code(r)))
  sz <- file.size(tmp)
  if (is.na(sz) || sz < min_bytes) return(sprintf("file too small (%s bytes); probably an error page", sz))
  ok <- tryCatch(nrow(utils::unzip(tmp, list = TRUE)) > 0, error = function(e) FALSE)
  if (!ok) return("downloaded file is not a valid zip")
  file.rename(tmp, dest)
  TRUE
}

# local_file: optional path to the wetland-potential zip, .tif or .img downloaded by hand.
wetland_potential <- function(grid, local_file = "", min_bytes = 50e6) {
  raw <- file.path(DATA, "wetpot"); dir.create(raw, recursive = TRUE, showWarnings = FALSE)
  rasters <- function() list.files(raw, pattern = "\\.(tif|img)$", recursive = TRUE, full.names = TRUE)
  if (nzchar(local_file)) {
    if (grepl("\\.(tif|img)$", local_file, ignore.case = TRUE)) return(warp_to_grid(local_file, grid))
    if (!length(rasters())) unzip(local_file, exdir = raw)
  }
  if (!length(rasters())) {                          # decided by extracted rasters, not by the folder existing
    zf <- file.path(raw, WETPOT_FILE)
    if (!file.exists(zf)) {
      cat("downloading the C-CAP wetland potential layer (~370 MB) ...\n")
      tried <- character()
      for (u in wetpot_candidates()) {
        res <- download_verified(u, zf, min_bytes)
        if (isTRUE(res)) break
        tried <- c(tried, sprintf("  %s -> %s", u, res))
      }
      if (!file.exists(zf))
        stop("Could not download the wetland potential layer. Attempts:\n", paste(tried, collapse = "\n"),
             "\nDownload it manually (", WETPOT_DIRS[1], ") and pass the file: wetland_potential(grid, local_file = \"<path>\")",
             " or the wetpot_file parameter of the notebook.", call. = FALSE)
    }
    unzip(zf, exdir = raw)
  }
  f <- rasters(); f <- c(f[grepl("\\.tif$", f)], f[grepl("\\.img$", f)])
  if (!length(f)) stop("the wetland potential zip contained no .tif or .img raster (", raw, ")", call. = FALSE)
  warp_to_grid(f[1], grid)
}

# integer zone id per pixel: 1..Z inside HUC12s, NA outside
zones_raster <- function(gdf, grid) {
  g <- st_transform(gdf, crs(grid)); g$zid <- seq_len(nrow(g))
  rasterize(vect(g), grid, field = "zid", background = NA)
}

# --------------------------------------------------------------- 4. soils (HSG)
sda_query <- function(query) {
  r <- POST(SDA_URL, UA, body = list(format = "JSON+COLUMNNAME", query = query),
            encode = "json", timeout(300))
  stop_for_status(r)
  t <- fromJSON(content(r, "text", encoding = "UTF-8"), simplifyVector = FALSE)$Table
  if (is.null(t) || length(t) < 2) return(data.frame())
  cols <- unlist(t[[1]])
  rows <- lapply(t[-1], function(x) setNames(lapply(x, function(v) if (is.null(v)) NA_character_ else as.character(v)), cols))
  do.call(rbind, lapply(rows, as.data.frame, stringsAsFactors = FALSE))
}

sda_tile <- function(xmin, ymin, xmax, ymax, depth = 0) {
  wkt <- sprintf("POLYGON((%s %s,%s %s,%s %s,%s %s,%s %s))", xmin, ymin, xmax, ymin, xmax, ymax, xmin, ymax, xmin, ymin)
  q <- paste0("SELECT mp.mupolygonkey, mp.mukey, ma.hydgrpdcd, mp.mupolygongeo.STAsText() AS wkt ",
              "FROM mupolygon mp INNER JOIN muaggatt ma ON ma.mukey = mp.mukey ",
              sprintf("WHERE mp.mupolygongeo.STIntersects(geometry::STGeomFromText('%s', 4326)) = 1", wkt))
  tryCatch(sda_query(q), error = function(e) {
    if (depth >= 3) stop(e)
    xm <- (xmin + xmax) / 2; ym <- (ymin + ymax) / 2          # split into 4 and retry
    do.call(rbind, list(sda_tile(xmin, ymin, xm, ym, depth + 1), sda_tile(xm, ymin, xmax, ym, depth + 1),
                        sda_tile(xmin, ym, xm, ymax, depth + 1), sda_tile(xm, ym, xmax, ymax, depth + 1)))
  })
}

# SSURGO dominant-condition hydrologic soil group on the master grid; 0 = no data
hsg_raster <- function(gdf, grid, tile_deg = 0.05,
                       cache = file.path(DATA, sprintf("ssurgo_%s.gpkg", paste(round(st_bbox(gdf), 3), collapse = "_")))) {
  if (file.exists(cache)) {
    polys <- st_read(cache, quiet = TRUE)
  } else {
    bb <- st_bbox(gdf); union <- st_union(gdf)
    seen <- character(); recs <- list()
    xs <- seq(bb["xmin"], bb["xmax"], by = tile_deg); ys <- seq(bb["ymin"], bb["ymax"], by = tile_deg)
    for (i in seq_along(xs)) {
      for (y in ys) {
        tile <- st_as_sfc(st_bbox(c(xmin = xs[i], ymin = y, xmax = xs[i] + tile_deg, ymax = y + tile_deg), crs = st_crs(4326)))
        if (!any(st_intersects(tile, union, sparse = FALSE))) next
        d <- sda_tile(round(xs[i], 5), round(y, 5), round(xs[i] + tile_deg, 5), round(y + tile_deg, 5))
        if (!nrow(d)) next
        d <- d[!d$mupolygonkey %in% seen, , drop = FALSE]
        seen <- c(seen, d$mupolygonkey); recs[[length(recs) + 1]] <- d
      }
      cat(sprintf("  SSURGO tiles: column %d/%d, %d polygons\n", i, length(xs), length(seen)))
    }
    d <- do.call(rbind, recs)
    polys <- st_sf(mukey = d$mukey, hsg = d$hydgrpdcd, geometry = st_as_sfc(d$wkt, crs = 4326))
    dir.create(DATA, showWarnings = FALSE); st_write(polys, cache, quiet = TRUE)
  }
  polys <- st_transform(polys, crs(grid))
  polys$code <- ifelse(polys$hsg %in% names(HSG_CODE), HSG_CODE[as.character(polys$hsg)], 0L)
  r <- rasterize(vect(polys), grid, field = "code", background = 0)
  r
}

# --------------------------------------------------------------- 5. rainfall
.DUR_HOURS <- c(`5-min` = 5/60, `10-min` = 10/60, `15-min` = 15/60, `30-min` = .5, `60-min` = 1,
                `2-hr` = 2, `3-hr` = 3, `6-hr` = 6, `12-hr` = 12, `24-hr` = 24, `2-day` = 48,
                `3-day` = 72, `4-day` = 96, `7-day` = 168)

# -> named list keyed by duration in hours; each element is a named numeric vector by ARI (years)
parse_pfds <- function(text) {
  ari <- NULL; out <- list()
  for (line in strsplit(text, "\n")[[1]]) {
    if (!grepl(":,", line, fixed = TRUE)) next
    head <- trimws(sub(":,.*$", "", line)); vals <- sub("^[^:]*:,", "", line)
    nums <- suppressWarnings(as.numeric(trimws(strsplit(vals, ",")[[1]])))
    nums <- nums[!is.na(nums)]
    if (!length(nums)) next
    if (grepl("ARI", head)) ari <- as.integer(nums)
    else if (head %in% names(.DUR_HOURS) && !is.null(ari)) out[[as.character(.DUR_HOURS[[head]])]] <- setNames(nums, ari)
  }
  if (!length(out)) stop("no depth table found in PFDS response")
  out
}

fetch_pfds <- function(lat, lon, units = "metric") {
  r <- http_get(PFDS_URL, query = list(lat = sprintf("%.4f", lat), lon = sprintf("%.4f", lon),
                                       data = "depth", units = units, series = "pds"))
  parse_pfds(content(r, "text", encoding = "UTF-8"))
}

# Design depths vary in space; at county scale a single depth is an assumption worth checking.
pfds_spatial_check <- function(polys, durations = c("1", "24"), aris = c("100", "500")) {
  pts <- st_transform(st_point_on_surface(st_transform(polys, 5070)), 4326); xy <- st_coordinates(pts)
  rows <- lapply(seq_len(nrow(xy)), function(i) {
    pf <- tryCatch(fetch_pfds(xy[i, 2], xy[i, 1]), error = function(e) NULL)
    if (is.null(pf)) return(NULL)
    v <- unlist(lapply(durations, function(d) pf[[d]][aris])); names(v) <- paste0(rep(durations, each = length(aris)), "h_", aris, "yr")
    data.frame(name = polys$name[i], t(v), check.names = FALSE)
  })
  d <- do.call(rbind, rows)
  if (!is.null(d)) {
    rng <- sapply(d[-1], function(x) diff(range(x)) / median(x) * 100)
    cat("PFDS depth range across", nrow(d), "polygons (% of median):", paste(names(rng), round(rng, 1), sep = " ", collapse = "; "), "\n")
  }
  d
}

# ------------------------------------------------------------ connectivity check
check_endpoints <- function() {
  tests <- list(
    "WBD HUC12 layer" = function() http_get(sub("/query", "", WBD_URL, fixed = TRUE), list(f = "json")),
    "C-CAP 2021 raster header" = function() stopifnot(status_code(HEAD(paste0(CCAP_BASE, CCAP_FILES[["2021"]]), UA)) < 400),
    "C-CAP 1996 raster header" = function() stopifnot(status_code(HEAD(paste0(CCAP_BASE, CCAP_FILES[["1996"]]), UA)) < 400),
    "Wetland potential zip (any host)" = function() {
      st <- vapply(paste0(WETPOT_DIRS, WETPOT_FILE), function(u) tryCatch(status_code(HEAD(u, UA, timeout(60))), error = function(e) NA_integer_), integer(1))
      print(st); stopifnot(any(st < 400, na.rm = TRUE)) },
    "HCFCD watershed layer" = function() http_get(sub("/query", "", HCFCD_URL, fixed = TRUE), list(f = "json")),
    "SDA query" = function() sda_query("SELECT TOP 1 mukey FROM mapunit"),
    "PFDS CSV" = function() cat("    1h/100yr (mm):", fetch_pfds(29.80, -95.30)[["1"]][["100"]], "\n"))
  for (n in names(tests)) {
    res <- tryCatch({tests[[n]](); NULL}, error = function(e) conditionMessage(e))
    cat(if (is.null(res)) "[ ok ] " else "[FAIL] ", n, if (!is.null(res)) paste0(": ", substr(res, 1, 120)), "\n", sep = "")
  }
}

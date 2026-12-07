"""
wetland_data.py - download and align every input needed for the NE Houston / Baytown
wetland-restoration analysis. Everything is cached under ./data so each download happens once.

Sources (all public, no API keys):
  * Subwatersheds : USGS Watershed Boundary Dataset (WBD) REST service, HUC12 layer
  * Land cover    : NOAA C-CAP Regional 30 m land cover (CONUS GeoTIFFs, Azure blob)
  * Wetland pot.  : NOAA C-CAP National Wetland Potential layer (zip, Azure blob)
  * Soils (HSG)   : USDA-NRCS Soil Data Access (SSURGO map-unit polygons + muaggatt.hydgrpdcd)
  * Rainfall      : NOAA Atlas 14 point estimates (PFDS CSV endpoint)

Master grid = the 2021 C-CAP raster clipped to the study area. Every other raster is warped
(nearest-neighbour) onto it, so all arrays have identical shape and alignment.

NOTE: written against the endpoints' documentation; the network calls were NOT executed by the
author of this file. Run `python wetland_data.py --check` first: it tests each endpoint and
reports what works before you commit to the large downloads.
"""
import io, sys, time, zipfile, argparse
from pathlib import Path
import numpy as np
import requests

DATA = Path("data")
UA = {"User-Agent": "wetland-restoration-analysis/1.0 (research)"}

# ----------------------------------------------------------------- endpoints
WBD_URL = "https://hydro.nationalmap.gov/arcgis/rest/services/wbd/MapServer/6/query"
CCAP_BASE = ("https://coastalimagery.blob.core.windows.net/ccap-landcover/"
             "CCAP_bulk_download/Regional_30meter_Land_Cover/")
CCAP_FILES = {  # names as listed on the NOAA bulk-download index; re-check if NOAA re-versions them
    1996: "conus_1996_ccap_landcover_20200311.tif",
    2001: "conus_2001_ccap_landcover_20200311.tif",
    2006: "conus_2006_ccap_landcover_20200311.tif",
    2010: "conus_2010_ccap_landcover_20200311.tif",
    2016: "conus_2016_ccap_landcover_20200311.tif",
    2021: "conus_2021_ccap_landcover_20241217.tif",
}
WETPOT_ZIP = ("https://coastalimagery.blob.core.windows.net/ccap-landcover/CCAP_bulk_download/"
              "Regional_30meter_Wetland_Potential_Layer/conus_ccap_wetland_potential_clean_20201030.zip")
SDA_URL = "https://sdmdataaccess.sc.egov.usda.gov/Tabular/post.rest"
PFDS_URL = "https://hdsc.nws.noaa.gov/cgi-bin/hdsc/new/fe_text_mean.csv"

# The 15 HUC12 subwatersheds in the paper's Figure 1 (WBD uses plain hyphens in names)
HUC12_NAMES = [
    "Headwaters Greens Bayou", "Upper Greens Bayou", "Halls Bayou",
    "Little Whiteoak Bayou-Whiteoak Bayou", "Middle Greens Bayou", "Lower Greens Bayou",
    "Hunting Bayou", "North Dayton Oil Field-Cedar Bayou", "Seaberg Reservoir-Cedar Bayou",
    "Red Bud Lake-Cedar Bayou", "Cedar Bayou Lake-Cedar Bayou",
    "Highlands Reservoir-San Jacinto River", "Ellis Branch-Cedar Bayou",
    "Goose Creek-Frontal Galveston Bay", "Cedar Point Lateral-Cedar Bayou",
]
# Paper name -> other names accepted from the current WBD (paper names stay the labels; WBD name kept as wbd_name)
HUC12_ALIASES = {"Seaberg Reservoir-Cedar Bayou": ["Seaberg Reservoir Number 1-Cedar Bayou"]}
# soil codes shared with ufrm_python: 1=A 2=B 3=C 4=D 5=B/D 6=C/D 7=A/D, 0=no data
HSG_CODE = {"A": 1, "B": 2, "C": 3, "D": 4, "B/D": 5, "C/D": 6, "A/D": 7}


def _get(url, **kw):
    for attempt in range(4):
        try:
            r = requests.get(url, headers=UA, timeout=kw.pop("timeout", 180), **kw)
            r.raise_for_status()
            return r
        except requests.RequestException as e:
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


# ------------------------------------------------------------ 1. subwatersheds
def huc12_candidates(missing):
    keys = set()
    for n in missing:
        first = n.split("-")[0]; keys |= {first, first.split(" ")[0]}
    like = " OR ".join("name LIKE '%%%s%%'" % k.replace("'", "''") for k in sorted(keys))
    r = _get(WBD_URL, params=dict(where=f"states LIKE '%TX%' AND ({like})", outFields="huc12,name",
                                  returnGeometry="false", f="json"))
    return sorted((f["attributes"]["huc12"], f["attributes"]["name"]) for f in r.json().get("features", []))


def fetch_huc12(names=HUC12_NAMES, aliases=HUC12_ALIASES, codes=None, where=None, out=DATA / "huc12.gpkg"):
    """HUC12s as a GeoDataFrame (EPSG:4326) with `name` = the paper's name.
    codes: optional {paper name: huc12 code} - the most reliable selection.
    where: optional ArcGIS SQL, e.g. "huc12 LIKE '12040104%'" for scale-up to a whole HUC8."""
    import geopandas as gpd
    DATA.mkdir(exist_ok=True)
    if out.exists():
        return gpd.read_file(out)
    accepted = {n: [n] + list(aliases.get(n, [])) for n in names}
    mode = "codes" if codes else ("names" if where is None else "where")
    if mode == "codes":
        where = "huc12 IN (%s)" % ",".join("'%s'" % c for c in codes.values())
    if mode == "names":
        q = ",".join("'%s'" % a.replace("'", "''") for v in accepted.values() for a in v)
        where = f"huc12 LIKE '1204%' AND name IN ({q})"       # 1204 = Galveston Bay-San Jacinto
    r = _get(WBD_URL, params=dict(where=where, outFields="huc12,name,areasqkm,states",
                                  outSR=4326, returnGeometry="true", f="geojson"))
    gdf = gpd.GeoDataFrame.from_features(r.json()["features"], crs=4326)
    if mode != "where":
        gdf["wbd_name"] = gdf["name"]
        if mode == "codes":
            inv = {v: k for k, v in codes.items()}
            gdf["name"] = gdf["huc12"].map(inv)
            want = list(codes)
        else:
            lookup = {a: n for n, v in accepted.items() for a in v}
            gdf["name"] = gdf["wbd_name"].map(lookup)
            want = list(names)
        dups = gdf["name"][gdf["name"].duplicated()].unique().tolist()
        if dups:
            raise RuntimeError(f"More than one WBD unit matched {dups}; select by HUC12 code: fetch_huc12(codes={{...}})")
        missing = sorted(set(want) - set(gdf["name"].dropna()))
        if missing:
            msg = f"Expected {len(want)} HUC12s, got {len(gdf)}; not found: {missing}."
            if mode == "names":
                try:
                    cand = huc12_candidates(missing)
                except Exception:
                    cand = []
                if cand:
                    print("\nWBD subwatersheds whose names contain the missing keywords:")
                    for c in cand:
                        print("  ", *c)
                    msg += ("\nPick the right one(s) from the list above, then add an alias, e.g. "
                            f"HUC12_ALIASES[{missing[0]!r}] = ['<WBD name>'], or select by code: "
                            "fetch_huc12(codes={'paper name': '<huc12>', ...}).")
                else:
                    msg += "\nNo similar WBD names found; use HUC12 codes from the original study-area shapefile."
            raise RuntimeError(msg)
    gdf.to_file(out, driver="GPKG")
    return gdf


# ------------------------------------------------------ 2/3. master grid + rasters
def master_grid(gdf, year=2021, pad_px=2):
    """Window the C-CAP raster to the study area; returns dict(crs, transform, shape) and array."""
    import rasterio
    from rasterio.windows import from_bounds
    from rasterio.warp import transform_bounds
    url = "/vsicurl/" + CCAP_BASE + CCAP_FILES[year]
    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_MAX_RETRY="5",
                      GDAL_HTTP_RETRY_DELAY="3", CPL_VSIL_CURL_ALLOWED_EXTENSIONS=".tif"):
        with rasterio.open(url) as ds:
            b = transform_bounds("EPSG:4326", ds.crs, *gdf.total_bounds, densify_pts=21)
            win = from_bounds(*b, transform=ds.transform).round_offsets().round_lengths()
            win = win.__class__(win.col_off - pad_px, win.row_off - pad_px,
                                win.width + 2 * pad_px, win.height + 2 * pad_px)
            arr = ds.read(1, window=win)
            grid = dict(crs=ds.crs, transform=ds.window_transform(win), shape=arr.shape,
                        pixel_area=abs(ds.transform.a * ds.transform.e))
    return grid, arr


def warp_to_grid(src_path, grid, resampling="nearest"):
    """Read any raster (local path or /vsicurl/ URL) onto the master grid."""
    import rasterio
    from rasterio.enums import Resampling
    from rasterio.vrt import WarpedVRT
    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_MAX_RETRY="5"):
        with rasterio.open(src_path) as ds:
            with WarpedVRT(ds, crs=grid["crs"], transform=grid["transform"],
                           width=grid["shape"][1], height=grid["shape"][0],
                           resampling=getattr(Resampling, resampling)) as vrt:
                return vrt.read(1)


def landcover(year, grid):
    return warp_to_grid("/vsicurl/" + CCAP_BASE + CCAP_FILES[year], grid)


def wetland_potential(grid):
    """Download the ~370 MB zip once, unzip, warp onto the master grid."""
    raw = DATA / "wetpot"
    if not raw.exists():
        raw.mkdir(parents=True)
        print("downloading wetland potential zip (~370 MB) ...")
        with requests.get(WETPOT_ZIP, headers=UA, stream=True, timeout=300) as r:
            r.raise_for_status()
            buf = io.BytesIO()
            for chunk in r.iter_content(1 << 20):
                buf.write(chunk)
        zipfile.ZipFile(buf).extractall(raw)
    cands = sorted(list(raw.rglob("*.tif")) + list(raw.rglob("*.img")))
    if not cands:
        raise FileNotFoundError(f"no .tif/.img found in {raw}")
    return warp_to_grid(str(cands[0]), grid)


def zones_raster(gdf, grid):
    """Integer zone id (0..n-1) per pixel, -1 outside the study area."""
    from rasterio.features import rasterize
    g = gdf.to_crs(grid["crs"])
    shapes = [(geom, i) for i, geom in enumerate(g.geometry)]
    return rasterize(shapes, out_shape=grid["shape"], transform=grid["transform"],
                     fill=-1, dtype="int32")


# --------------------------------------------------------------- 4. soils (HSG)
def _sda(query):
    r = requests.post(SDA_URL, json={"format": "JSON+COLUMNNAME", "query": query},
                      headers=UA, timeout=300)
    r.raise_for_status()
    t = r.json().get("Table")
    if not t:
        return []
    cols, rows = t[0], t[1:]
    return [dict(zip(cols, row)) for row in rows]


def _sda_tile(xmin, ymin, xmax, ymax, depth=0):
    wkt = (f"POLYGON(({xmin} {ymin},{xmax} {ymin},{xmax} {ymax},{xmin} {ymax},{xmin} {ymin}))")
    q = ("SELECT mp.mupolygonkey, mp.mukey, ma.hydgrpdcd, mp.mupolygongeo.STAsText() AS wkt "
         "FROM mupolygon mp INNER JOIN muaggatt ma ON ma.mukey = mp.mukey "
         f"WHERE mp.mupolygongeo.STIntersects(geometry::STGeomFromText('{wkt}', 4326)) = 1")
    try:
        return _sda(q)
    except (requests.RequestException, ValueError):
        if depth >= 3:
            raise
        xm, ym = (xmin + xmax) / 2, (ymin + ymax) / 2          # split into 4 and retry
        out = []
        for a, b, c, d in [(xmin, ymin, xm, ym), (xm, ymin, xmax, ym),
                           (xmin, ym, xm, ymax), (xm, ym, xmax, ymax)]:
            out += _sda_tile(a, b, c, d, depth + 1)
        return out


def hsg_raster(gdf, grid, tile_deg=0.05, cache=DATA / "ssurgo_polys.gpkg"):
    """SSURGO dominant-condition hydrologic soil group rasterized onto the master grid.
    Unmapped / 'urban land' polygons with no group stay 0 (NoData), as in the paper."""
    import geopandas as gpd
    from shapely import wkt as shp_wkt
    from rasterio.features import rasterize
    if cache.exists():
        polys = gpd.read_file(cache)
    else:
        xmin, ymin, xmax, ymax = gdf.total_bounds
        union = gdf.union_all() if hasattr(gdf, "union_all") else gdf.unary_union
        seen, recs = set(), []
        xs = np.arange(xmin, xmax, tile_deg); ys = np.arange(ymin, ymax, tile_deg)
        from shapely.geometry import box
        for i, x in enumerate(xs):
            for y in ys:
                tile = box(x, y, x + tile_deg, y + tile_deg)
                if not tile.intersects(union):
                    continue
                for row in _sda_tile(round(x, 5), round(y, 5), round(x + tile_deg, 5), round(y + tile_deg, 5)):
                    if row["mupolygonkey"] in seen:
                        continue
                    seen.add(row["mupolygonkey"])
                    recs.append((row["mukey"], row["hydgrpdcd"], shp_wkt.loads(row["wkt"])))
            print(f"  SSURGO tiles: column {i + 1}/{len(xs)}, {len(recs)} polygons", flush=True)
        polys = gpd.GeoDataFrame(recs, columns=["mukey", "hsg", "geometry"], crs=4326)
        DATA.mkdir(exist_ok=True)
        polys.to_file(cache, driver="GPKG")
    polys = polys.to_crs(grid["crs"])
    code = polys["hsg"].map(HSG_CODE).fillna(0).astype("uint8")
    return rasterize(list(zip(polys.geometry, code)), out_shape=grid["shape"],
                     transform=grid["transform"], fill=0, dtype="uint8")


# --------------------------------------------------------------- 5. rainfall
_DUR_HOURS = {"5-min": 5 / 60, "10-min": 10 / 60, "15-min": 15 / 60, "30-min": .5, "60-min": 1,
              "2-hr": 2, "3-hr": 3, "6-hr": 6, "12-hr": 12, "24-hr": 24, "2-day": 48,
              "3-day": 72, "4-day": 96, "7-day": 168}


def parse_pfds(text):
    """Parse the PFDS CSV into {duration_hours: {ARI_years: depth}} (units as requested)."""
    ari, out = None, {}
    for line in text.splitlines():
        if ":," not in line:
            continue
        head, vals = line.split(":,", 1)
        head = head.strip()
        try:
            nums = [float(v) for v in vals.split(",") if v.strip()]
        except ValueError:
            continue
        if "ARI" in head:
            ari = [int(v) for v in nums]
        elif head in _DUR_HOURS and ari:
            out[_DUR_HOURS[head]] = dict(zip(ari, nums))
    if not out:
        raise ValueError("no depth table found in PFDS response")
    return out


def fetch_pfds(lat, lon, units="metric"):
    r = _get(PFDS_URL, params=dict(lat=f"{lat:.4f}", lon=f"{lon:.4f}", data="depth",
                                   units=units, series="pds"))
    return parse_pfds(r.text)


# --------------------------------------------------------------- connectivity check
def check():
    tests = {
        "WBD HUC12 layer": lambda: _get(WBD_URL.replace("/query", ""), params={"f": "json"}),
        "C-CAP 2021 raster header": lambda: requests.head(CCAP_BASE + CCAP_FILES[2021], headers=UA, timeout=60).raise_for_status(),
        "C-CAP 1996 raster header": lambda: requests.head(CCAP_BASE + CCAP_FILES[1996], headers=UA, timeout=60).raise_for_status(),
        "Wetland potential zip header": lambda: requests.head(WETPOT_ZIP, headers=UA, timeout=60).raise_for_status(),
        "SDA query": lambda: _sda("SELECT TOP 1 mukey FROM mapunit"),
        "PFDS CSV": lambda: print("    1h/100yr (mm):", fetch_pfds(29.80, -95.30)[1][100]),
    }
    for name, fn in tests.items():
        try:
            fn(); print(f"[ ok ] {name}")
        except Exception as e:
            print(f"[FAIL] {name}: {type(e).__name__}: {str(e)[:120]}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="test every endpoint")
    if ap.parse_args().check:
        check()

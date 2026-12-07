"""
Minimal re-implementation of the InVEST Urban Flood Risk Mitigation (UFRM)
runoff-retention core, plus a fast tabulated Monte Carlo for uncertainty analysis.

Model (SCS curve number, per pixel):
    S  = 25400 / CN - 254                      [mm]
    Ia = lam * S                               (lam = 0.2)
    Q  = (P - Ia)^2 / (P + (1 - lam) * S)  if P > Ia else 0      [mm]
    Retention index R = 1 - Q / P
    Runoff volume  (m3) = Q / 1000 * pixel_area
    Retention vol. (m3) = (P - Q) / 1000 * pixel_area

Pixels do not interact, so R depends only on (land-cover code, soil group, P).
That means a watershed's results can be computed from a table of pixel counts
per (zone, lulc, soil) instead of from millions of pixels. Each Monte Carlo
draw then costs microseconds.

Soil codes used here: 1=A, 2=B, 3=C, 4=D, 5=B/D, 6=C/D, 7=A/D. 0 / nodata = invalid.
To give *restored* wetlands their own CN (separate from existing wetlands),
recode them in the WRS raster to a new lulc code with its own row in the CN table.
"""
import numpy as np

LAM = 0.2
PIXEL_AREA = 900.0  # m2 (30 m C-CAP)
# dual soils: code -> (drained group, undrained group); undrained is always D
DUAL = {5: (2, 4), 6: (3, 4), 7: (1, 4)}


# ---------------------------------------------------------------- core model
def runoff_depth(P, cn, lam=LAM):
    """Runoff depth Q (mm). cn may be an array; NaN CN -> NaN Q."""
    cn = np.asarray(cn, dtype=float)
    with np.errstate(divide="ignore", invalid="ignore"):
        S = 25400.0 / cn - 254.0
        Ia = lam * S
        Q = np.where(P > Ia, (P - Ia) ** 2 / (P + (1.0 - lam) * S), 0.0)
    return np.where(np.isnan(cn), np.nan, Q)


def cn_raster(lulc, soil, cn_table):
    """cn_table: {lucode: (CN_A, CN_B, CN_C, CN_D)}. Dual soils resolved as the
    InVEST-style simplification used in the paper: B/D -> B, C/D -> C, A/D -> A."""
    n = max(cn_table) + 1
    lut = np.full((n, 8), np.nan)
    for lu, (a, b, c, d) in cn_table.items():
        lut[lu, 1:5] = (a, b, c, d)
        lut[lu, 5], lut[lu, 6], lut[lu, 7] = b, c, a
    ok = (lulc >= 0) & (lulc < n) & (soil > 0) & (soil < 8)
    out = np.full(lulc.shape, np.nan)
    out[ok] = lut[lulc[ok], soil[ok]]
    return out


def retention_rasters(P, cn, pixel_area=PIXEL_AREA):
    Q = runoff_depth(P, cn)
    return {"Q_mm": Q, "R": 1 - Q / P,
            "runoff_m3": Q / 1000 * pixel_area,
            "retention_m3": (P - Q) / 1000 * pixel_area}


def zonal_summary(zones, rasters, n_zones, pixel_area=PIXEL_AREA):
    """zones: int array, 0..n_zones-1, -1 outside. Returns per-zone dict."""
    valid = (zones >= 0) & ~np.isnan(rasters["R"])
    z = zones[valid]
    cnt = np.bincount(z, minlength=n_zones)
    s = lambda k: np.bincount(z, weights=rasters[k][valid], minlength=n_zones)
    area = cnt * pixel_area
    return {"n_pixels": cnt, "area_m2": area,
            "mean_retention": s("R") / np.maximum(cnt, 1),
            "runoff_m3": s("runoff_m3"), "retention_m3": s("retention_m3"),
            "equiv_1ft_area_pct": s("runoff_m3") / (0.3048 * np.maximum(area, 1)) * 100}


def compare_to_invest(my_R, invest_R, atol=1e-4):
    """Validation: read InVEST Runoff_retention.tif with rasterio, align, then call."""
    m = ~np.isnan(my_R) & ~np.isnan(invest_R)
    d = np.abs(my_R[m] - invest_R[m])
    return {"n": int(m.sum()), "max_abs_diff": float(d.max()),
            "share_within_atol": float((d <= atol).mean())}


def amc_convert(cn_table, condition):
    """Convert an AMC-II CN table to AMC 'I' (dry) or 'III' (wet) (SCS relations)."""
    def f(cn):
        if condition == "I":
            return 4.2 * cn / (10 - 0.058 * cn)
        if condition == "III":
            return 23 * cn / (10 + 0.13 * cn)
        return cn
    return {k: tuple(f(c) for c in v) for k, v in cn_table.items()}


# -------------------------------------------------- tabulated Monte Carlo
def tabulate(zones, lulc, soil, n_zones, n_lu):
    """Counts[zone, lulc, soil(0-7)] for valid pixels."""
    ok = (zones >= 0) & (lulc >= 0) & (lulc < n_lu) & (soil > 0) & (soil < 8)
    idx = (zones[ok] * n_lu + lulc[ok]) * 8 + soil[ok]
    return np.bincount(idx, minlength=n_zones * n_lu * 8).reshape(n_zones, n_lu, 8)


def _lut(cn_table, n_lu, cn_scale):
    """CN lookup (n_lu, 8) with per-class multiplicative factors cn_scale[n_lu]."""
    lut = np.full((n_lu, 8), np.nan)
    for lu, (a, b, c, d) in cn_table.items():
        lut[lu, 1:5] = (a, b, c, d)
    lut = np.clip(lut * cn_scale[:, None], 30, 98)
    return lut


def zone_retention(counts, cn_table, P, cn_scale=None, p_drained=None, lam=LAM):
    """Mean retention per zone from a count table.
    p_drained: array (n_zones,) = fraction of dual-soil area behaving as the
    drained group (default 1.0 -> B/D acts as B, matching the paper)."""
    Z, n_lu, _ = counts.shape
    cn_scale = np.ones(n_lu) if cn_scale is None else cn_scale
    p = np.ones(Z) if p_drained is None else p_drained
    R = 1 - runoff_depth(P, _lut(cn_table, n_lu, cn_scale), lam) / P  # (n_lu, 8)
    R = np.nan_to_num(R, nan=0.0)
    ok = np.isfinite(_lut(cn_table, n_lu, cn_scale))
    num = (counts[:, :, 1:5] * R[None, :, 1:5] * ok[None, :, 1:5]).sum((1, 2))
    den = (counts[:, :, 1:5] * ok[None, :, 1:5]).sum((1, 2))
    for code, (wet, dry) in DUAL.items():
        c = counts[:, :, code] * (ok[:, wet] & ok[:, dry])[None, :]
        num += (c * (p[:, None] * R[None, :, wet] + (1 - p[:, None]) * R[None, :, dry])).sum(1)
        den += c.sum(1)
    return num / np.maximum(den, 1)


def monte_carlo(counts_bau, counts_wrs, cn_table, P, n_draws=1000, cn_rel=0.10,
                dual_mode="random", seed=0):
    """Returns dict of arrays (n_draws, n_zones): BR (retention gain, points),
    rel_runoff_cut (% reduction in runoff depth)."""
    rng = np.random.default_rng(seed)
    Z, n_lu, _ = counts_bau.shape
    BR = np.empty((n_draws, Z)); cut = np.empty((n_draws, Z))
    for i in range(n_draws):
        scale = rng.uniform(1 - cn_rel, 1 + cn_rel, n_lu)   # class-level, shared by BAU & WRS
        p = rng.uniform(0, 1, Z) if dual_mode == "random" else np.ones(Z)
        rb = zone_retention(counts_bau, cn_table, P, scale, p)
        rw = zone_retention(counts_wrs, cn_table, P, scale, p)
        BR[i] = (rw - rb) * 100
        cut[i] = ((1 - rb) - (1 - rw)) / (1 - rb) * 100
    return {"BR": BR, "rel_runoff_cut": cut}


def rank_stability(draws, baseline):
    """Spearman rho of each draw's zone ranking vs the baseline ranking, and
    the probability each zone is in the top-k."""
    rk = lambda a: np.argsort(np.argsort(a))
    rho = np.array([np.corrcoef(rk(d), rk(baseline))[0, 1] for d in draws])
    return rho


def p_top_k(draws, k=3):
    top = np.argsort(-draws, axis=1)[:, :k]
    return np.bincount(top.ravel(), minlength=draws.shape[1]) / len(draws)


# ------------------------------------------------------------- self-test
if __name__ == "__main__":
    # 1) CN=95 reproduces the minimum retention values in the manuscript's Fig. 4
    for P, rep in [(48.77, 0.267), (134.62, 0.110), (172.72, 0.087)]:
        print(P, round(float(1 - runoff_depth(P, 95.0) / P), 3), "reported", rep)

    # 2) synthetic landscape: 3 zones, 3 classes (1=developed, 2=pasture, 3=wetland)
    rng = np.random.default_rng(1)
    shape = (300, 300)
    zones = np.repeat(np.arange(3), 100)[None, :].repeat(300, 0)
    lulc_bau = rng.choice([1, 2, 3], size=shape, p=[0.5, 0.3, 0.2])
    soil = rng.choice([1, 2, 3, 4, 5, 6], size=shape)
    lulc_wrs = np.where(rng.random(shape) < 0.4, 3, lulc_bau)   # convert 40% to wetland
    cn_table = {1: (89, 92, 94, 95), 2: (49, 69, 79, 84), 3: (30, 55, 70, 77)}
    P = 134.62

    # pixel-level vs tabulated must agree exactly (dual soils -> drained group)
    zs = {s: zonal_summary(zones, retention_rasters(P, cn_raster(l, soil, cn_table)), 3)
          for s, l in [("BAU", lulc_bau), ("WRS", lulc_wrs)]}
    cb = tabulate(zones, lulc_bau, soil, 3, 4)
    cw = tabulate(zones, lulc_wrs, soil, 3, 4)
    print("pixel vs table max diff:",
          np.abs(zs["BAU"]["mean_retention"] - zone_retention(cb, cn_table, P)).max())

    base = (zs["WRS"]["mean_retention"] - zs["BAU"]["mean_retention"]) * 100
    mc = monte_carlo(cb, cw, cn_table, P, n_draws=1000)
    print("baseline BR (pts):", base.round(2))
    print("MC BR 5-95%:", np.percentile(mc["BR"], 5, 0).round(2), np.percentile(mc["BR"], 95, 0).round(2))
    print("P(WRS reduces runoff):", (mc["rel_runoff_cut"] > 0).mean(0))
    print("median Spearman vs baseline:", np.median(rank_stability(mc["BR"], base)).round(2))

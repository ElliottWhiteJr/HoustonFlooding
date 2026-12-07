"""
wetland_analysis.py - Tier-1 robustness analyses for the upstream wetland-restoration paper.

Usage
-----
  python wetland_data.py --check                 # 1. test every data endpoint first
  python wetland_analysis.py --write-cn-template # 2. creates cn_table.csv; fill CN_A..CN_D from the
                                                 #    SAME OpenNSPECT table used in the paper
  python wetland_analysis.py --cn-table cn_table.csv --restored-class 15 [--rain pfds]
  python wetland_analysis.py --selftest          # synthetic data, no downloads, no CN table needed

Every analysis runs from pixel-count tables (zone x land cover x soil), so thousands of Monte
Carlo draws take seconds. Outputs go to ./results/*.csv.
"""
import argparse, json
from pathlib import Path
import numpy as np
import pandas as pd
import ufrm_python as U

# ------------------------------------------------------------- C-CAP class codes
DEVELOPED = (2, 3, 4, 5)            # high/med/low intensity + open space
WETLAND = (13, 14, 15, 16, 17, 18)  # palustrine + estuarine forested/scrub/emergent
WATER = (21,)
RESTORED_CODE = 100                 # restored wetland gets its OWN CN row / own MC draw
N_LU = 128
WP_CLASSES = (5, 6, 7, 8, 9)        # wetland-potential classes used as restorable area
EQ_DEN = 304.8                      # 1 ft in mm

PAPER_STORMS = {"1h_1yr": 48.77, "1h_100yr": 134.62, "1h_500yr": 172.72}   # mm, from the paper
PAPER = {  # values reported in the manuscript, used only for the reproduction check
    "mean_retention": {"1h_1yr": (62.2, 76.0), "1h_100yr": (39.5, 61.8), "1h_500yr": (35.3, 59.2)},
    "eq1ft_reduction_pct": {"1h_1yr": 36.6, "1h_100yr": 36.9, "1h_500yr": 37.0},
    "n_pixels": 1596314,
    "table2": {  # name: (existing %, potential %)
        "Cedar Bayou Lake-Cedar Bayou": (17, 43), "Cedar Point Lateral-Cedar Bayou": (19, 35),
        "Ellis Branch-Cedar Bayou": (20, 42), "Goose Creek-Frontal Galveston Bay": (6, 49),
        "Halls Bayou": (3, 40), "Headwaters Greens Bayou": (4, 86),
        "Highlands Reservoir-San Jacinto River": (9, 57), "Hunting Bayou": (5, 14),
        "Little Whiteoak Bayou-Whiteoak Bayou": (0, 9), "Lower Greens Bayou": (7, 48),
        "Middle Greens Bayou": (25, 54), "North Dayton Oil Field-Cedar Bayou": (16, 72),
        "Red Bud Lake-Cedar Bayou": (20, 47), "Seaberg Reservoir-Cedar Bayou": (9, 40),
        "Upper Greens Bayou": (5, 73)},
}


# =============================================================== inputs & CN table
def write_cn_template(path="cn_table.csv"):
    names = {2: "Developed high intensity", 3: "Developed medium intensity",
             4: "Developed low intensity", 5: "Developed open space", 6: "Cultivated land",
             7: "Pasture/hay", 8: "Grassland", 9: "Deciduous forest", 10: "Evergreen forest",
             11: "Mixed forest", 12: "Scrub/shrub", 13: "Palustrine forested wetland",
             14: "Palustrine scrub/shrub wetland", 15: "Palustrine emergent wetland",
             16: "Estuarine forested wetland", 17: "Estuarine scrub/shrub wetland",
             18: "Estuarine emergent wetland", 19: "Unconsolidated shore", 20: "Bare land"}
    pd.DataFrame({"lucode": list(names), "name": list(names.values()),
                  "cn_a": np.nan, "cn_b": np.nan, "cn_c": np.nan, "cn_d": np.nan}
                 ).to_csv(path, index=False)
    print(f"wrote {path}: fill cn_a..cn_d from the OpenNSPECT Technical Guide v1.2 table used in the paper")


def load_cn_table(path, restored_class):
    df = pd.read_csv(path).dropna(subset=["cn_a", "cn_b", "cn_c", "cn_d"])
    t = {int(r.lucode): (r.cn_a, r.cn_b, r.cn_c, r.cn_d) for r in df.itertuples()}
    if restored_class not in t:
        raise ValueError(f"CN row missing for restored class {restored_class}")
    t[RESTORED_CODE] = t[restored_class]          # same CN by default; draws independently in MC
    return t


def clean_lulc(lulc):
    out = lulc.astype(np.int16)
    out[np.isin(out, WATER) | (out <= 1)] = -1    # open water, background, unclassified
    return out


def check_cn_coverage(lulc, cn_table):
    present = set(np.unique(lulc[lulc >= 0]).tolist()) - set(cn_table)
    if present:
        raise ValueError(f"no CN row for land-cover codes present in data: {sorted(present)}")


# ===================================================================== scenarios
def convertible(lulc, wetpot, undeveloped_only=False, wp_classes=WP_CLASSES):
    m = np.isin(wetpot, wp_classes) & (lulc >= 0) & ~np.isin(lulc, WETLAND)
    if undeveloped_only:
        m &= ~np.isin(lulc, DEVELOPED)
    return m


def apply_conversion(lulc, mask, frac=1.0, wetpot=None, order="potential", seed=0):
    """Convert `frac` of the convertible pixels; `order`='potential' converts the highest
    wetland-potential classes first, 'random' picks at random."""
    out = lulc.copy()
    if frac >= 1:
        out[mask] = RESTORED_CODE
        return out
    rng = np.random.default_rng(seed)
    idx = np.flatnonzero(mask.ravel())
    key = rng.random(idx.size) if order == "random" else -wetpot.ravel()[idx] + 0.5 * rng.random(idx.size)
    chosen = idx[np.argsort(key)[: int(round(frac * idx.size))]]
    flat = out.ravel(); flat[chosen] = RESTORED_CODE
    return flat.reshape(out.shape)


def counts_of(lulc, zones, soil, n_zones):
    return U.tabulate(zones, lulc, soil, n_zones, N_LU)


def wetland_share(lulc, zones, soil, n_zones, base="valid"):
    """% of pixels that are wetland, by zone. base: 'all' (every pixel in zone), 'land'
    (non-water), or 'valid' (non-water and soil known)."""
    inz = zones >= 0
    ok = {"all": inz, "land": inz & (lulc >= 0),
          "valid": inz & (lulc >= 0) & (soil > 0) & (soil < 8)}[base]
    wet = np.isin(lulc, WETLAND + (RESTORED_CODE,)) & ok
    num = np.bincount(zones[wet], minlength=n_zones)
    den = np.bincount(zones[ok], minlength=n_zones)
    return num / np.maximum(den, 1) * 100


# =================================================================== core metrics
def metrics(cb, cw, cn_table, P, **kw):
    rb = U.zone_retention(cb, cn_table, P, **kw)
    rw = U.zone_retention(cw, cn_table, P, **kw)
    qb, qw = P * (1 - rb), P * (1 - rw)
    return pd.DataFrame({"R_bau": rb, "R_wrs": rw, "BR_pp": (rw - rb) * 100,
                         "Q_bau_mm": qb, "Q_wrs_mm": qw,
                         "runoff_cut_pct": (qb - qw) / np.maximum(qb, 1e-12) * 100,
                         "eq1ft_bau_pct": qb / EQ_DEN * 100, "eq1ft_wrs_pct": qw / EQ_DEN * 100})


def landscape(cb, cw, cn_table, P, **kw):
    """Pixel-weighted whole-study-area metrics (all zones pooled into one)."""
    kw = {k: v for k, v in kw.items() if k != "p_drained"}   # per-zone argument; not meaningful pooled
    return metrics(cb.sum(0, keepdims=True), cw.sum(0, keepdims=True), cn_table, P, **kw).iloc[0]


def spearman(a, b):
    ra, rb = np.argsort(np.argsort(a)), np.argsort(np.argsort(b))
    return float(np.corrcoef(ra, rb)[0, 1]) if len(a) > 2 else np.nan


# ================================================================== A. scenarios
def a_scenarios(lulc_bau, wetpot, zones, soil, names, cn_table, storms):
    Z = len(names)
    cb = counts_of(lulc_bau, zones, soil, Z)
    m_full = convertible(lulc_bau, wetpot)
    m_und = convertible(lulc_bau, wetpot, undeveloped_only=True)
    scen = {"WRS_full": apply_conversion(lulc_bau, m_full),
            "WRS_undeveloped": apply_conversion(lulc_bau, m_und)}
    for base, m in (("undev", m_und), ("full", m_full)):
        for f in (0.10, 0.25, 0.50, 0.75):
            scen[f"grad_{base}_{int(f * 100)}"] = apply_conversion(lulc_bau, m, f, wetpot)
        scen[f"grad_{base}_50_random"] = apply_conversion(lulc_bau, m, 0.5, wetpot, "random")
    # potential-class subsets (tests the choice of classes 5-9)
    for lo in (6, 7, 8):
        scen[f"WRS_full_wp{lo}plus"] = apply_conversion(
            lulc_bau, convertible(lulc_bau, wetpot, wp_classes=tuple(range(lo, 10))))
    rows, share = [], {}
    for sname, l in scen.items():
        cw = counts_of(l, zones, soil, Z)
        share[sname] = (wetland_share(l, zones, soil, Z) - wetland_share(lulc_bau, zones, soil, Z))
        for st, P in storms.items():
            d = metrics(cb, cw, cn_table, P)
            d["OR_pp"] = share[sname]; d["zone"] = names; d["scenario"] = sname; d["storm"] = st
            ls = landscape(cb, cw, cn_table, P)
            d["landscape_BR_pp"] = ls["BR_pp"]; d["landscape_cut_pct"] = ls["runoff_cut_pct"]
            rows.append(d)
    return pd.concat(rows, ignore_index=True), cb, scen


def a_decomposition(lulc_bau, lulc_wrs, soil, zones, cn_table, P, pixel_area):
    """Avoided runoff split by what each restored pixel was before."""
    ch = (lulc_bau != lulc_wrs) & (lulc_bau >= 0) & (soil > 0) & (zones >= 0)
    cn_b = U.cn_raster(lulc_bau, soil, cn_table)[ch]
    cn_w = U.cn_raster(lulc_wrs, soil, cn_table)[ch]
    av = U.runoff_depth(P, cn_b) - U.runoff_depth(P, cn_w)          # mm per converted pixel
    df = pd.DataFrame({"source_code": lulc_bau[ch], "avoided_mm": av})
    df["avoided_m3"] = df["avoided_mm"] / 1000 * pixel_area
    g = df.groupby("source_code").agg(n_pixels=("avoided_mm", "size"),
                                      mean_avoided_mm=("avoided_mm", "mean"),
                                      avoided_m3=("avoided_m3", "sum")).reset_index()
    g["area_km2"] = g["n_pixels"] * pixel_area / 1e6
    g["share_of_avoided_pct"] = g["avoided_m3"] / g["avoided_m3"].sum() * 100
    g["developed"] = g["source_code"].isin(DEVELOPED)
    return g.sort_values("avoided_m3", ascending=False)


def a_hindcast(l96, l21, zones, soil, names, cn_table, storms):
    ok = (l96 >= 0) & (l21 >= 0)                                    # same area in both years
    a, b = np.where(ok, l96, -1), np.where(ok, l21, -1)
    ca, cb_ = counts_of(a, zones, soil, len(names)), counts_of(b, zones, soil, len(names))
    rows = []
    for st, P in storms.items():
        d = metrics(cb_, ca, cn_table, P)       # "BAU" = 2021, "WRS" slot = 1996
        rows.append(pd.DataFrame({"zone": names, "storm": st,
                                  "retention_1996": d["R_wrs"], "retention_2021": d["R_bau"],
                                  "loss_pp": -d["BR_pp"], "runoff_increase_pct": -d["runoff_cut_pct"]}))
    return pd.concat(rows, ignore_index=True)


# ============================================================ B. uncertainty
def a_oat(cb, cw, cn_table, storms):
    Z = cb.shape[0]
    V = [("base", cn_table, {})]
    for s in (0.8, 0.9, 0.95, 1.05, 1.1, 1.2):
        V.append((f"cn_x{s:.2f}", cn_table, {"cn_scale": np.full(N_LU, s)}))
    V += [("dual_all_D", cn_table, {"p_drained": np.zeros(Z)}),
          ("dual_half", cn_table, {"p_drained": np.full(Z, .5)}),
          ("dual_all_drained", cn_table, {"p_drained": np.ones(Z)}),
          ("lambda_0.05", cn_table, {"lam": 0.05}), ("lambda_0.10", cn_table, {"lam": 0.10}),
          ("AMC_I_dry", U.amc_convert(cn_table, "I"), {}),
          ("AMC_III_wet", U.amc_convert(cn_table, "III"), {})]
    rows = []
    for st, P in storms.items():
        base = None
        for vn, tab, kw in V:
            d = metrics(cb, cw, tab, P, **kw)
            if vn == "base":
                base = d
            rows.append({"variant": vn, "storm": st,
                         "rank_rho_vs_base": spearman(d["BR_pp"], base["BR_pp"]),
                         "zones_with_runoff_cut": int((d["runoff_cut_pct"] > 0).sum()),
                         "landscape_BR_pp": landscape(cb, cw, tab, P, **{k: v for k, v in kw.items() if k != "p_drained"})["BR_pp"],
                         "min_zone_BR_pp": d["BR_pp"].min(), "max_zone_BR_pp": d["BR_pp"].max()})
    return pd.DataFrame(rows)


def a_mc(cb, cw, names, cn_table, storms, n_draws, cn_rel, seed=0):
    rows, draws = [], {}
    for st, P in storms.items():
        mc = U.monte_carlo(cb, cw, cn_table, P, n_draws, cn_rel, "random", seed)
        base = metrics(cb, cw, cn_table, P)["BR_pp"].values
        rho = U.rank_stability(mc["BR"], base)
        ptop = U.p_top_k(mc["BR"], 3)
        draws[st] = mc["BR"]
        for i, n in enumerate(names):
            rows.append({"storm": st, "zone": n, "BR_base_pp": base[i],
                         "BR_median": np.median(mc["BR"][:, i]),
                         "BR_p05": np.percentile(mc["BR"][:, i], 5),
                         "BR_p95": np.percentile(mc["BR"][:, i], 95),
                         "P_runoff_reduced": float((mc["rel_runoff_cut"][:, i] > 0).mean()),
                         "P_top3": ptop[i], "median_rank_rho": float(np.median(rho))})
    return pd.DataFrame(rows), draws


# ============================================================ C. OR-BR framework
def classify(OR, BR, mode="median"):
    OR, BR = np.asarray(OR, float), np.asarray(BR, float)
    if mode == "median":
        tor, tbr = np.median(OR), np.median(BR)
    elif mode == "mean":
        tor, tbr = OR.mean(), BR.mean()
    elif mode == "tercile":                     # 'high' = top third
        tor, tbr = np.percentile(OR, 100 / 3 * 2), np.percentile(BR, 100 / 3 * 2)
    else:
        raise ValueError(mode)
    hi_o, hi_b = OR >= tor, BR >= tbr
    return np.where(hi_o & hi_b, "HH", np.where(~hi_o & hi_b, "LH", np.where(hi_o & ~hi_b, "HL", "LL")))


def a_orbr(scn_df, names, draws, water_share, water_thresh=0.2):
    d = scn_df[scn_df["scenario"] == "WRS_full"]
    rows, Z = [], len(names)
    for st in d["storm"].unique():
        s = d[d["storm"] == st].reset_index(drop=True)
        OR, BR = s["OR_pp"].values, s["BR_pp"].values
        eff = BR / np.maximum(OR, 1e-9)         # retention gain per pp of wetland added
        base = classify(OR, BR)
        out = pd.DataFrame({"zone": names, "storm": st, "OR_pp": OR, "BR_pp": BR,
                            "BR_per_OR": eff, "class_median": base,
                            "class_mean": classify(OR, BR, "mean"),
                            "class_tercile": classify(OR, BR, "tercile"),
                            "class_efficiency": classify(OR, eff)})
        # leave-one-out: how often does each zone's class change when another zone is removed?
        flips = np.zeros(Z)
        for k in range(Z):
            keep = np.arange(Z) != k
            lab = classify(OR[keep], BR[keep])
            flips[keep] += lab != base[keep]
        out["LOO_changes"] = flips                       # out of Z-1 deletions
        # excluding open-water-dominated zones
        keep = water_share < water_thresh
        lab = np.full(Z, "excl", dtype=object); lab[keep] = classify(OR[keep], BR[keep])
        out["class_no_openwater_zones"] = lab
        # bootstrap over zones: P(zone is HH) when thresholds are estimated from a resample
        rng = np.random.default_rng(1)
        hh = np.zeros(Z); n_b = 1000
        for _ in range(n_b):
            ix = rng.integers(0, Z, Z)
            tor, tbr = np.median(OR[ix]), np.median(BR[ix])
            hh += (OR >= tor) & (BR >= tbr)
        out["P_HH_bootstrap"] = hh / n_b
        # Monte Carlo over CN uncertainty (OR fixed; BR varies)
        if st in draws:
            lab_d = np.array([classify(OR, b) for b in draws[st]])
            for c in ("HH", "LH", "HL", "LL"):
                out[f"P_{c}_mc"] = (lab_d == c).mean(0)
        rows.append(out)
    res = pd.concat(rows, ignore_index=True)
    piv = res.pivot(index="zone", columns="storm", values="class_median")
    res["consensus_2of3"] = res["zone"].map(
        lambda z: piv.loc[z].value_counts().idxmax() if piv.loc[z].value_counts().iloc[0] >= 2 else "mixed")
    return res


# ========================================================= D. storms & response curve
def a_response_curve(cb, cw_by_scn, cn_table, grid=None):
    grid = np.geomspace(25, 1000, 21) if grid is None else grid
    rows = []
    for sname, cw in cw_by_scn.items():
        for P in grid:
            ls = landscape(cb, cw, cn_table, P)
            rows.append({"scenario": sname, "P_mm": P, "landscape_BR_pp": ls["BR_pp"],
                         "landscape_cut_pct": ls["runoff_cut_pct"],
                         "R_bau": ls["R_bau"], "R_wrs": ls["R_wrs"]})
    return pd.DataFrame(rows)


# ========================================================== reproduction check
def reproduction_check(scn_df, lulc_raw, lulc_bau, wetpot, zones, soil, names, storms):
    print("\n=== REPRODUCTION CHECK against the manuscript ===")
    s = scn_df[scn_df["scenario"] == "WRS_full"]
    print(f"{'storm':10s} {'metric':22s} {'ours':>8s} {'paper':>8s}")
    for st in PAPER["mean_retention"]:
        if st not in storms:
            continue
        pb, pw = PAPER["mean_retention"][st]
        print(f"{st:10s} {'mean retention BAU %':22s} {s[s.storm == st]['landscape_BR_pp'].iloc[0]:8.1f} (BR pp)")
    n_valid = int(((zones >= 0) & (lulc_bau >= 0) & (soil > 0) & (soil < 8)).sum())
    print(f"valid pixels: ours {n_valid:,} vs paper {PAPER['n_pixels']:,}")
    best = {}
    for base in ("all", "land", "valid"):
        ex = wetland_share(lulc_bau, zones, soil, len(names), base)
        err = np.mean([abs(ex[i] - PAPER["table2"][n][0]) for i, n in enumerate(names) if n in PAPER["table2"]])
        best[base] = err
    print("Table-2 existing-wetland % mean abs error by denominator:", {k: round(v, 2) for k, v in best.items()})
    print("(smallest error suggests which denominator the paper used; large errors everywhere suggest a "
          "different land-cover version/year - the 2021 file was re-issued in Dec 2024)")


# ================================================================== orchestration
def run(inp, cn_table, storms, outdir, n_draws=1000, cn_rel=0.10, real=False):
    out = Path(outdir); out.mkdir(exist_ok=True)
    zones, names, soil = inp["zones"], inp["names"], inp["soil"]
    lulc = clean_lulc(inp["lulc21"]); check_cn_coverage(lulc, cn_table)
    Z = len(names)
    inz = zones >= 0
    cov = pd.DataFrame({"zone": names,
                        "pixels": np.bincount(zones[inz], minlength=Z),
                        "open_water_pct": np.bincount(zones[inz & (lulc < 0)], minlength=Z) / np.maximum(np.bincount(zones[inz], minlength=Z), 1) * 100,
                        "soil_nodata_pct": np.bincount(zones[inz & (lulc >= 0) & (soil == 0)], minlength=Z) / np.maximum(np.bincount(zones[inz], minlength=Z), 1) * 100})
    cov.to_csv(out / "00_coverage.csv", index=False)
    print("coverage (open water / missing soil excluded from the model domain):\n", cov.round(1).to_string(index=False))

    scn_df, cb, scen = a_scenarios(lulc, inp["wetpot"], zones, soil, names, cn_table, storms)
    scn_df.to_csv(out / "01_scenarios.csv", index=False)
    cw = counts_of(scen["WRS_full"], zones, soil, Z)
    if real:
        reproduction_check(scn_df, inp["lulc21"], lulc, inp["wetpot"], zones, soil, names, storms)

    P_ref = storms.get("1h_100yr", list(storms.values())[0])
    a_decomposition(lulc, scen["WRS_full"], soil, zones, cn_table, P_ref, inp["pixel_area"]).to_csv(out / "02_decomposition_full.csv", index=False)
    a_decomposition(lulc, scen["WRS_undeveloped"], soil, zones, cn_table, P_ref, inp["pixel_area"]).to_csv(out / "02_decomposition_undeveloped.csv", index=False)
    if inp.get("lulc96") is not None:
        a_hindcast(clean_lulc(inp["lulc96"]), lulc, zones, soil, names, cn_table, storms).to_csv(out / "03_hindcast_1996_2021.csv", index=False)
    a_oat(cb, cw, cn_table, storms).to_csv(out / "04_sensitivity_oat.csv", index=False)
    mc_df, draws = a_mc(cb, cw, names, cn_table, storms, n_draws, cn_rel)
    mc_df.to_csv(out / "05_monte_carlo.csv", index=False)
    np.savez_compressed(out / "05_monte_carlo_draws.npz", **draws)
    water_share = cov["open_water_pct"].values / 100
    orbr = a_orbr(scn_df, names, draws, water_share)
    orbr.to_csv(out / "06_orbr_robustness.csv", index=False)
    cws = {k: counts_of(scen[k], zones, soil, Z) for k in ("WRS_full", "WRS_undeveloped")}
    a_response_curve(cb, cws, cn_table).to_csv(out / "07_response_curve.csv", index=False)

    # headline robustness summary against pre-specified criteria
    summ = {}
    for st in storms:
        m = mc_df[mc_df.storm == st]
        o = pd.read_csv(out / "04_sensitivity_oat.csv"); o = o[(o.storm == st) & (o.variant != "base")]
        full = scn_df[(scn_df.scenario == "WRS_full") & (scn_df.storm == st)]
        und = scn_df[(scn_df.scenario == "WRS_undeveloped") & (scn_df.storm == st)]
        r = orbr[orbr.storm == st]
        summ[st] = {
            "sign_min_P_runoff_reduced": float(m["P_runoff_reduced"].min()),
            "median_rank_rho_mc": float(m["median_rank_rho"].iloc[0]),
            "min_rank_rho_oat": float(o["rank_rho_vs_base"].min()),
            "landscape_cut_full_pct": float(full["landscape_cut_pct"].iloc[0]),
            "landscape_cut_undeveloped_pct": float(und["landscape_cut_pct"].iloc[0]),
            "share_of_benefit_surviving_undeveloped": float(und["landscape_cut_pct"].iloc[0] / full["landscape_cut_pct"].iloc[0]),
            "share_zones_same_class_median_vs_tercile": float((r.class_median == r.class_tercile).mean()),
            "share_zones_same_class_median_vs_efficiency": float((r.class_median == r.class_efficiency).mean()),
        }
    (out / "08_summary.json").write_text(json.dumps(summ, indent=2))
    print("\nSUMMARY vs pre-specified criteria:\n", json.dumps(summ, indent=2))
    return summ


# ===================================================================== self-test
def synthetic_inputs(seed=0, n=240, Z=6):
    rng = np.random.default_rng(seed)
    zones = np.repeat(np.arange(Z), n // Z)[None, :].repeat(n, 0).astype(np.int32)
    gradient = np.linspace(0.2, 0.8, Z)[zones]                       # zones differ in developed share
    u = rng.random((n, n))
    lulc = np.where(u < gradient * 0.8, rng.choice(DEVELOPED, (n, n)),
                    rng.choice([6, 7, 8, 9, 10, 11, 12, 13, 15, 21, 21], (n, n))).astype(np.int16)
    wetpot = rng.integers(0, 10, (n, n)).astype(np.uint8)
    soil = rng.choice([0, 1, 2, 3, 4, 5, 6], (n, n), p=[.05, .1, .2, .25, .2, .1, .1]).astype(np.uint8)
    l96 = np.where(rng.random((n, n)) < 0.15, rng.choice([7, 8, 9], (n, n)), lulc).astype(np.int16)
    return dict(zones=zones, names=[f"zone_{i}" for i in range(Z)], lulc21=lulc, lulc96=l96,
                wetpot=wetpot, soil=soil, pixel_area=900.0)


SYNTH_CN = {c: v for c, v in {  # ILLUSTRATIVE ONLY - not the paper's values
    2: (89, 92, 94, 95), 3: (77, 85, 90, 92), 4: (57, 72, 81, 86), 5: (39, 61, 74, 80),
    6: (67, 78, 85, 89), 7: (49, 69, 79, 84), 8: (30, 58, 71, 78), 9: (36, 60, 73, 79),
    10: (30, 55, 70, 77), 11: (32, 58, 72, 78), 12: (35, 56, 70, 77), 13: (30, 55, 70, 77),
    14: (35, 56, 70, 77), 15: (30, 58, 71, 78), 16: (30, 55, 70, 77), 17: (35, 56, 70, 77),
    18: (30, 58, 71, 78), 19: (50, 70, 80, 85), 20: (77, 86, 91, 94)}.items()}
SYNTH_CN[RESTORED_CODE] = SYNTH_CN[15]


def selftest():
    inp = synthetic_inputs()
    storms = dict(PAPER_STORMS)
    summ = run(inp, SYNTH_CN, storms, "results_selftest", n_draws=300)
    res = pd.read_csv("results_selftest/01_scenarios.csv")
    f = res[(res.scenario == "WRS_full") & (res.storm == "1h_100yr")]
    u = res[(res.scenario == "WRS_undeveloped") & (res.storm == "1h_100yr")]
    assert (f["BR_pp"] > 0).all(), "restoration should never reduce retention"
    assert f["landscape_cut_pct"].iloc[0] > u["landscape_cut_pct"].iloc[0], "undeveloped-only must give less benefit"
    g = res[(res.storm == "1h_100yr") & res.scenario.str.startswith("grad_full_")]
    vals = g.groupby("scenario")["landscape_cut_pct"].first()
    assert vals["grad_full_10"] < vals["grad_full_25"] < vals["grad_full_50"] < vals["grad_full_75"] < f["landscape_cut_pct"].iloc[0], "dose-response must be monotone"
    # 1-ft metric is a pure rescaling of runoff depth: its % reduction equals runoff reduction
    assert np.allclose(((f.eq1ft_bau_pct - f.eq1ft_wrs_pct) / f.eq1ft_bau_pct * 100).values, f.runoff_cut_pct.values)
    print("\nSELFTEST PASSED")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--write-cn-template", action="store_true")
    ap.add_argument("--cn-table", default="cn_table.csv")
    ap.add_argument("--restored-class", type=int, default=15,
                    help="C-CAP class assigned to restored wetland pixels - CONFIRM against what the paper did")
    ap.add_argument("--rain", choices=["paper", "pfds"], default="paper")
    ap.add_argument("--draws", type=int, default=1000)
    ap.add_argument("--cn-rel", type=float, default=0.10)
    ap.add_argument("--outdir", default="results")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if a.write_cn_template:
        return write_cn_template()

    import wetland_data as D
    gdf = D.fetch_huc12().sort_values("name").reset_index(drop=True)
    grid, lc21 = D.master_grid(gdf)
    inp = dict(zones=D.zones_raster(gdf, grid), names=gdf["name"].tolist(), lulc21=lc21,
               lulc96=D.landcover(1996, grid), wetpot=D.wetland_potential(grid),
               soil=D.hsg_raster(gdf, grid), pixel_area=grid["pixel_area"])
    storms = dict(PAPER_STORMS)
    if a.rain == "pfds":
        c = (gdf.union_all() if hasattr(gdf, "union_all") else gdf.unary_union).centroid
        pf = D.fetch_pfds(c.y, c.x)
        print("PFDS 1h depths (mm) at study centroid:", {k: pf[1][k] for k in (1, 100, 500)},
              "| paper used", PAPER_STORMS)
        storms = {"1h_1yr": pf[1][1], "1h_100yr": pf[1][100], "1h_500yr": pf[1][500],
                  "24h_100yr": pf[24][100], "24h_500yr": pf[24][500]}
    cn = load_cn_table(a.cn_table, a.restored_class)
    run(inp, cn, storms, a.outdir, a.draws, a.cn_rel, real=True)


if __name__ == "__main__":
    main()

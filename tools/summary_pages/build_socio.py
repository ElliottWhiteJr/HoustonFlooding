# Builds a standalone HTML summary page from the notebook's results folders.
# Run from anywhere:  python3 tools/summary_pages/build_socio.py
# Reads analysis/results*/ (produce them first with run.R) and writes to analysis/summary_pages/ (gitignored).
# The page text states specific findings: re-read it against the numbers whenever results change.
import os
ROOT=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HERE=os.path.dirname(os.path.abspath(__file__))
OUTDIR=os.path.join(ROOT,'analysis','summary_pages')+'/'; os.makedirs(OUTDIR,exist_ok=True)
STYLE='<style>\n'+open(os.path.join(HERE,'style.css')).read()+'</style>'
import csv,json,re,html as H
A=os.path.join(ROOT,'analysis','archive_superseded')+'/'  # frozen snapshot of the 2026-12-08 runs
D=A+'results_hcfcd_watershed_pfds_zonal/'; DH=A+'results_hcfcd/'
OUT=OUTDIR+'wetland_community_impacts.html'
rd=lambda p:list(csv.DictReader(open(p)))
short=lambda z:re.sub(r' \(.*','',z)
ST='1h_100yr'
G=[r for r in rd(D+'14_socio_benefit_groups.csv') if r['storm']==ST]
GH=[r for r in rd(DH+'14_socio_benefit_groups.csv') if r['storm']==ST]
C=[r for r in rd(D+'14_socio_concentration.csv') if r['storm']==ST]
CH=[r for r in rd(DH+'14_socio_concentration.csv') if r['storm']==ST]
E=[r for r in rd(D+'14_socio_exposure.csv') if r['storm']==ST][0]
EH=[r for r in rd(DH+'14_socio_exposure.csv') if r['storm']==ST][0]
T=rd(D+'14_socio_targeting_units.csv'); TH=rd(DH+'14_socio_targeting_units.csv')
BY=json.load(open(D+'14_socio_buyouts_summary.json'))
cov=rd(D+'14_socio_buyouts_cover.csv'); bcl=rd(D+'14_socio_buyouts_by_class.csv'); bsv=rd(D+'14_socio_buyouts_by_svi.csv')
f=float; f0=lambda x:f'{f(x):,.0f}'; f1=lambda x:f'{f(x):.1f}'
allr=[r for r in G if r['dimension']=='All residents'][0]
sq=[r for r in G if r['dimension'].startswith('SVI')]; iq=[r for r in G if r['dimension'].startswith('Income')]; rc=[r for r in G if r['dimension']=='Race/ethnicity']
ci=lambda L,rk,b:[r for r in L if r['ranked_by'].startswith(rk) and r['benefit']==b][0]
hh=[t for t in T if t['class_median']=='HH']; dp=[t for t in hh if t['double_priority']=='TRUE']
lots=BY['n_lots']; lots_hh=sum(int(r['Freq']) for r in bcl if r['class_median']=='HH')
covd={r['land_cover_2021']:f(r['share_pct']) for r in cov}
q5=sq[-1]; q1=sq[0]
lotq={int(r['svi_quintile']):r for r in bsv}
# --- charts
def bars(rows, lab):
  mx=max(max(f(r['BR_pp']),f(r['BR_shared'])) for r in rows); mx=(int(mx/5)+1)*5
  out=''
  for r in rows:
    out+=f'<div class="lab">{lab(r)}<small>{f0(r["population"])} residents</small></div><div class="track">'
    out+=f'<div class="full" style="width:{f(r["BR_pp"])/mx*100:.2f}%"></div><div class="uline" style="width:{f(r["BR_pp_grass"])/mx*100:.2f}%"></div><div class="one" style="left:{f(r["BR_shared"])/mx*100:.2f}%"></div></div><div class="val">{f1(r["BR_pp"])} pp</div>'
  return out+f'<div class="axis"><span>0</span><span>{mx/2:g}</span><span>{mx} pp</span></div>'
svilab=lambda r:['Least vulnerable fifth','Second','Middle','Fourth','Most vulnerable fifth'][int(r['level'])-1]
inclab=lambda r:['Highest-income fifth','Second','Middle','Fourth','Lowest-income fifth'][int(r['level'])-1]
# scatter svg
W,Hh,ml,mb,mt,mr=640,380,48,40,14,14
xs=[f(t['svi_mean']) for t in T]; ys=[f(t['BR_pp']) for t in T]; ps=[f(t['population']) for t in T]
xmax=1; ymax=(int(max(ys)/10)+1)*10; pm=max(ps)
X=lambda v:ml+v/xmax*(W-ml-mr); Y=lambda v:Hh-mb-v/ymax*(Hh-mb-mt)
col={'HH':'var(--acc)','HL':'#7d86e8','LH':'var(--flag)','LL':'#9aa0a6'}
svg=f'<svg viewBox="0 0 {W} {Hh}" role="img" aria-label="Watershed retention gain against population-weighted social vulnerability" style="width:100%;height:auto;display:block">'
for v in [0,.25,.5,.75,1]: svg+=f'<line x1="{X(v)}" x2="{X(v)}" y1="{mt}" y2="{Hh-mb}" stroke="var(--rule)"/><text x="{X(v)}" y="{Hh-mb+16}" text-anchor="middle" class="t">{v:g}</text>'
for v in range(0,ymax+1,10): svg+=f'<line x1="{ml}" x2="{W-mr}" y1="{Y(v)}" y2="{Y(v)}" stroke="var(--rule)"/><text x="{ml-6}" y="{Y(v)+4}" text-anchor="end" class="t">{v}</text>'
med=sorted(f(t['svi_mean']) for t in T if f(t['population'])>0); med=(med[len(med)//2]+med[(len(med)-1)//2])/2
svg+=f'<line x1="{X(med)}" x2="{X(med)}" y1="{mt}" y2="{Hh-mb}" stroke="var(--ink)" stroke-dasharray="3 3" opacity=".5"/>'
svg+=f'<text x="{(ml+W-mr)/2}" y="{Hh-6}" text-anchor="middle" class="t">population-weighted SVI (Texas ranking)</text><text transform="translate(12 {(mt+Hh-mb)/2}) rotate(-90)" text-anchor="middle" class="t">BR, pp</text>'
for t in sorted(T,key=lambda t:-f(t['population'])):
  r=4+18*(f(t['population'])/pm)**.5
  svg+=f'<circle cx="{X(f(t["svi_mean"])):.1f}" cy="{Y(f(t["BR_pp"])):.1f}" r="{r:.1f}" fill="{col[t["class_median"]]}" fill-opacity=".75" stroke="#fff"><title>{H.escape(t["zone"])}: SVI {f(t["svi_mean"]):.2f}, BR {f(t["BR_pp"]):.1f} pp, {f0(t["population"])} residents, class {t["class_median"]}</title></circle>'
for t in T:
  if f(t['BR_pp'])>20 or t['zone'].startswith(('Brays','Halls','Hunting','Vince','Sims')):
    r=4+18*(f(t['population'])/pm)**.5; xx=X(f(t["svi_mean"])); yy=Y(f(t["BR_pp"]))
    nm=short(t["zone"]); anc="middle"; ty=yy-r-5
    if nm=="Greens Bayou": anc="end"; xx-=r+6; ty=yy+4
    if nm=="Addicks Reservoir": anc="end"; xx-=r+4; ty=yy+4
    if nm=="Spring Gully & Goose Creek": anc="end"; xx-=r+4; ty=yy+4; nm="Spring Gully & Goose Ck."
    if nm=="Vince Bayou": ty=yy+r+14
    svg+=f'<text x="{xx:.1f}" y="{ty:.1f}" text-anchor="{anc}" class="t s">{H.escape(nm)}</text>'
svg+='</svg>'
tt='<thead><tr><th>Watershed</th><th class="n">Residents</th><th class="n">SVI</th><th class="n">Residents in high-SVI tracts</th><th class="n">BR</th><th>Class</th><th class="n">NFIP claims per 1,000 residents</th><th class="n">Buyout lots</th></tr></thead><tbody>'
# buyout lots per watershed not in csv; skip column
tt=tt.replace('<th class="n">Buyout lots</th>','')
for t in T:
  flag=' class="bad"' if t['double_priority']=='TRUE' else ''
  tt+=f'<tr><td{flag}>{H.escape(t["zone"])}</td><td class="n">{f0(t["population"])}</td><td class="n">{f(t["svi_mean"]):.2f}</td><td class="n">{f0(t["pop_share_svi_75"])}%</td><td class="n">{f1(t["BR_pp"])} pp</td><td><b class="chip">{t["class_median"]}</b></td><td class="n">{f1(t["claims_per_1000_res"])}</td></tr>'
tt+='</tbody>'
rt='<thead><tr><th>Group</th><th class="n">Residents</th><th class="n">Local gain</th><th class="n">Watershed gain</th><th class="n">If wetlands act like grassland</th><th class="n">Avoided runoff per resident</th></tr></thead><tbody>'
for r in rc+[allr]:
  rt+=f'<tr><td>{"All residents" if r["level"]=="all" else r["level"]}</td><td class="n">{f0(r["population"])}</td><td class="n">{f1(r["BR_pp"])} pp</td><td class="n">{f1(r["BR_shared"])} pp</td><td class="n">{f1(r["BR_pp_grass"])} pp</td><td class="n">{f1(r["avoided_m3_pc"])} m³</td></tr>'
rt+='</tbody>'
cit='<thead><tr><th>Benefit measure</th><th class="n">Ranked by SVI</th><th class="n">Ranked by income</th></tr></thead><tbody>'
for b,lab in [('BR_pp','Local retention gain'),('BR_shared','Watershed retention gain'),('BR_pp_grass','Local gain, wetlands as grassland'),('avoided_m3_pc','Avoided runoff per resident')]:
  a=ci(C,'SVI',b); c=ci(C,'income',b)
  cit+=f'<tr><td>{lab}</td><td class="n">{f(a["CI"]):+.3f} <span class="mute">({f(a["CI_p05"]):+.3f} to {f(a["CI_p95"]):+.3f})</span></td><td class="n">{f(c["CI"]):+.3f} <span class="mute">({f(c["CI_p05"]):+.3f} to {f(c["CI_p95"]):+.3f})</span></td></tr>'
cit+='</tbody>'
lc_t='<thead><tr><th>C-CAP 2021 land cover on the lot</th><th class="n">Lots</th><th class="n">Share</th></tr></thead><tbody>'+''.join(f'<tr><td>{r["land_cover_2021"]}</td><td class="n">{f0(r["Freq"])}</td><td class="n">{f1(r["share_pct"])}%</td></tr>' for r in sorted(cov,key=lambda r:-f(r['Freq'])))+'</tbody>'
lq='<thead><tr><th>SVI fifth</th><th class="n">Buyout lots</th><th class="n">Per 1,000 households</th></tr></thead><tbody>'+''.join(f'<tr><td>{["Least vulnerable","Second","Middle","Fourth","Most vulnerable"][k-1]}</td><td class="n">{f0(lotq[k]["lots"])}</td><td class="n">{f(lotq[k]["lots_per_1000_hh"]):.2f}</td></tr>' for k in range(1,6))+'</tbody>'
prev=STYLE
css=prev[prev.find('<style>'):prev.find('</style>')+8]
css=re.sub(r'/\* VOICE.*?\*/','''/* VOICE work: community-scale results brief for co-authors
   IDEA finding first; every claim beside the number behind it
   PICTURE watershed retention gain against vulnerability, sized by residents
   COLOUR white, ink, ultramarine, amber for the grassland bound
   TYPE Spectral 500 + Inter
   LAYOUT title + key figures, SVI bars, scatter + targeting table, race table, claims, buyouts, caveats */''',css,flags=re.S)
css=css.replace('</style>','.track .uline{position:absolute;left:0;top:19px;height:5px;background:var(--flag);border-radius:0 2px 2px 0}\n.track .one{position:absolute;top:2px;width:2px;height:22px;margin-left:-1px;background:var(--ink)}\nsvg .t{font:12px Inter,sans-serif;fill:var(--mute)}svg .s{fill:var(--ink);font-size:11px}\n.mute{color:var(--mute);font-size:.88em}\n.figbox{background:#fff;border:1px solid var(--rule);border-radius:6px;padding:8px}\n</style>')
claims_pct=f(E['share_claims_in_topBR_pct']); hh_pct=f(E['share_households_in_topBR_pct'])
page=f'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Wetland Community Impacts</title>
<link href="https://fonts.googleapis.com/css2?family=Spectral:wght@500;600&family=Inter:wght@400;500;600&display=swap" rel="stylesheet">
{css}
</head><body>
<section class="band"><div class="wrap">
<div class="top">
<div>
<h1>The retention gain reaches every community about equally, but buyouts already fall on the most vulnerable</h1>
<p style="background:#fff4d6;border:1px solid #e0c060;border-radius:6px;padding:8px 12px;font-size:14px"><b>Snapshot (2026-12-08), superseded.</b> These pages describe the earlier runs with the full restoration scenario (developed land converted too) and read the archived folders in analysis/archive_superseded/. Current results: the undeveloped-land main scenario, the manuscript figure set (tools/manuscript_figures) and the downstream cascade.</p>
<p class="lede">Community-scale results for the 23 HCFCD watersheds (1-h 100-yr storm, each watershed's own Atlas 14 depth). {f0(E["residents"])} residents in {f0(E["block_groups"])} census block groups, linked to the CDC Social Vulnerability Index 2022, ACS 2018–2022, {f0(E["claims"])} NFIP flood-insurance claims and {f0(lots)} lots owned by the Flood Control District.</p>
</div>
<div class="kpis">
<div class="kpi"><b>{f1(q5["BR_pp"])} vs {f1(allr["BR_pp"])} pp</b><span>local retention gain, most vulnerable fifth vs all residents</span></div>
<div class="kpi"><b>{f(ci(C,"SVI","BR_shared")["CI"]):+.2f}</b><span>concentration index of the watershed-level gain by SVI (0 = even)</span></div>
<div class="kpi"><b>{len(dp)} of {len(hh)}</b><span>high-priority (HH) watersheds have above-median vulnerability</span></div>
<div class="kpi"><b>{f(lotq[5]["lots_per_1000_hh"])/f(lotq[1]["lots_per_1000_hh"]):.0f}×</b><span>more buyout lots per household in the most vs least vulnerable fifth</span></div>
</div>
</div>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap two">
<div>
<h2>Gain by social vulnerability</h2>
<div class="legend"><span><i style="width:16px;height:10px;background:var(--acc)"></i>local gain</span><span><i style="width:2px;height:14px;background:var(--ink)"></i>watershed gain</span><span><i style="width:16px;height:5px;background:var(--flag)"></i>wetlands as grassland</span></div>
<div class="chart" style="margin-top:10px">{bars(sq,svilab)}</div>
<p class="note">Each fifth holds the same number of residents. Locally, the most vulnerable fifth gains {f1(q5["BR_pp"])} pp against {f1(allr["BR_pp"])} pp overall, and its avoided runoff per resident is {f1(q5["avoided_m3_pc"])} m³ against {f1(allr["avoided_m3_pc"])} m³. Its block groups are about twice as dense (about 4,200 vs 2,100 residents per km² of land in the least vulnerable fifth), and 21% of their land would be converted, against 28–34% elsewhere. Credited at watershed level, the gap closes ({f1(q5["BR_shared"])} vs {f1(allr["BR_shared"])} pp).</p>
</div>
<div>
<h2>Gain by household income</h2>
<div class="legend"><span><i style="width:16px;height:10px;background:var(--acc)"></i>local gain</span><span><i style="width:2px;height:14px;background:var(--ink)"></i>watershed gain</span><span><i style="width:16px;height:5px;background:var(--flag)"></i>wetlands as grassland</span></div>
<div class="chart" style="margin-top:10px">{bars(iq,inclab)}</div>
<p class="note">The same shape: the middle of the income distribution gains most locally, the lowest-income fifth least.</p>
</div>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap">
<h2>How even is it?</h2>
<div class="scroll"><table>{cit}</table></div>
<p class="note">Population-weighted concentration index with a bootstrap 5–95% range over block groups. Positive values mean the benefit is concentrated among more disadvantaged residents, negative among less disadvantaged; ±1 would be total concentration. All values are within 0.1 of zero. The HUC12-unit run gives the same picture (local {f(ci(CH,"SVI","BR_pp")["CI"]):+.3f}, avoided runoff per resident {f(ci(CH,"SVI","avoided_m3_pc")["CI"]):+.3f}).</p>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap">
<h2>Hydrologic priority and vulnerability largely coincide</h2>
<div class="legend"><span><i style="width:10px;height:10px;border-radius:50%;background:var(--acc)"></i>HH</span><span><i style="width:10px;height:10px;border-radius:50%;background:#7d86e8"></i>HL</span><span><i style="width:10px;height:10px;border-radius:50%;background:var(--flag)"></i>LH</span><span><i style="width:10px;height:10px;border-radius:50%;background:#9aa0a6"></i>LL</span><span>circle area = residents; dashed line = median SVI</span></div>
<div class="figbox" style="margin-top:10px">{svg}</div>
<p class="note">{len(dp)} of the {len(hh)} HH watersheds have above-median vulnerability: {", ".join(short(t["zone"]) for t in dp)}. The exceptions are the high-gain, low-vulnerability west and north (Addicks, Cypress Creek, San Jacinto River, Jackson Bayou). Brays, Sims, Vince and Hunting Bayous are highly vulnerable but gain little, because little of their land has wetland potential.</p>
<div class="scroll" style="margin-top:14px"><table>{tt}</table></div>
<p class="note">SVI is the population-weighted mean of tract percentiles within Texas. "High-SVI tracts" are SVI ≥ 0.75. Watersheds in amber are HH and above-median SVI.</p>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap">
<div>
<h2>Race and ethnicity</h2>
<div class="scroll"><table>{rt}</table></div>
<p class="note">Group means weight each block group by its residents in that group. Differences in the gain are within about 3 pp. Avoided runoff per resident is highest for White residents, who more often live at lower density.</p>
</div>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap">
<div>
<h2>Past flood losses sit elsewhere</h2>
<p>Block groups in the top quarter for local gain hold {f1(hh_pct)}% of households but only {f1(claims_pct)}% of NFIP claims. Across block groups, the gain is slightly negatively correlated with claims per household (ρ = {f(E["rho_BR_vs_claims_per_100hh"]):.2f}).</p>
<p class="note">That is expected: restoration potential lies on undeveloped and upstream land, while insured losses cluster along channels downstream. It supports framing the benefit as reduced runoff generation upstream rather than as protection of the homes that flooded. Claims are insured losses only. 98.1% of claims were located to a block group, after splitting claims with 2010 IDs across 2020 block groups by shared land area.</p>
</div>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap two">
<div>
<h2>Buyouts</h2>
<p>{f0(lots)} subdivision lots owned by the Flood Control District stand in for buyouts. {lots_hh/lots*100:.0f}% lie in HH watersheds, and they are concentrated in vulnerable neighbourhoods: {f(lotq[5]["lots_per_1000_hh"]):.1f} lots per 1,000 households in the most vulnerable fifth against {f(lotq[1]["lots_per_1000_hh"]):.1f} in the least.</p>
<div class="scroll"><table>{lq}</table></div>
</div>
<div>
<h2>What the lots look like to the model</h2>
<div class="scroll"><table>{lc_t}</table></div>
<p class="note">C-CAP 2021 still maps {covd.get("Developed",0):.0f}% of lots as developed and {covd.get("Grassland",0):.1f}% as grassland: a 30 m pixel mixes a cleared lot with streets and neighbouring houses. Only {BY["share_wetpot_5to9_pct"]:.0f}% of lots are on wetland-potential classes 5–9, and {BY["share_convertible_pct"]:.0f}% would be converted in the WRS. The buyout-to-grass bound on wetland curve numbers is therefore an assumption about what restored land does, not something the land-cover data can confirm.</p>
</div>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap two">
<div>
<h2>What this means for the manuscript</h2>
<ul>
<li>Benefits are not skewed toward advantaged communities. The most vulnerable fifth receives somewhat less locally, mainly because dense neighbourhoods have less restorable land.</li>
<li>Most hydrologically high-priority watersheds are also socially vulnerable, so the OR–BR ranking can support an equity argument. Name the exceptions.</li>
<li>Restoration gain and past insured losses are in different places. Describe the mechanism as upstream runoff reduction, and avoid implying protection of specific flooded homes.</li>
<li>Buyouts already fall heavily on vulnerable neighbourhoods. Pairing buyouts with wetland restoration would concentrate both the disruption and the benefit there, which deserves a sentence in the discussion.</li>
</ul>
</div>
<div>
<h2>Limits</h2>
<ul>
<li>Retention is local runoff generation, not flood depth or damage. The watershed attribution is a simple stand-in for downstream sharing.</li>
<li>Block-group averages (ecological inference). ACS margins of error are not propagated. Population at the study-area edge is scaled by the share of each block group inside it.</li>
<li>SVI percentiles are ranked within Texas. NFIP claims are nominal dollars and insured losses only.</li>
<li>Flood Control District lots are a proxy for buyouts. FEMA's records of grant-funded buyouts in Harris County (769 acquisitions) are located only by ZIP code. FEMA's National Risk Index download has been retired, so it is not used.</li>
</ul>
<p class="note">Unpublished results. Tables for every storm and both unit levels are in the 14_socio_*.csv files and the full reports.</p>
</div>
</div></section>
</body></html>'''
open(OUT,'w').write(page)
print('ok',len(dp),len(hh),lots_hh,round(f(lotq[5]["lots_per_1000_hh"])/f(lotq[1]["lots_per_1000_hh"]),1))

# Builds a standalone HTML summary page from the notebook's results folders.
# Run from anywhere:  python3 tools/summary_pages/build_summary.py
# Reads analysis/results*/ (produce them first with run.R) and writes to analysis/summary_pages/ (gitignored).
# The page text states specific findings: re-read it against the numbers whenever results change.
import os
ROOT=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HERE=os.path.dirname(os.path.abspath(__file__))
OUTDIR=os.path.join(ROOT,'analysis','summary_pages')+'/'; os.makedirs(OUTDIR,exist_ok=True)
STYLE='<style>\n'+open(os.path.join(HERE,'style.css')).read()+'</style>'
import csv,json,base64,re,statistics as S,collections,sys
A=os.path.join(ROOT,'analysis','archive_superseded')+'/'  # frozen snapshot of the 2026-12-08 runs
OUT=OUTDIR
RUNS=[('results','15 subwatersheds (paper)','15 HUC12s','Paper 1-h depths'),
      ('results_hcfcd','County, HUC12 units','78 HUC12s','Paper 1-h depths'),
      ('results_hcfcd_watershed_pfds','County, watersheds, one depth','23 watersheds','Atlas 14, one point'),
      ('results_hcfcd_watershed_pfds_zonal','County, watersheds, own depths','23 watersheds','Atlas 14, each watershed')]
rd=lambda d,f:list(csv.DictReader(open(A+d+'/'+f)))
def wmean(d,st):
  cov={r['zone']:float(r['pixels'])*(1-float(r['open_water_pct'])/100) for r in rd(d,'00_coverage.csv')}
  f=[r for r in rd(d,'01_scenarios.csv') if r['scenario']=='WRS_full' and r['storm']==st]; W=sum(cov[r['zone']] for r in f)
  return (sum(float(r['R_bau'])*cov[r['zone']] for r in f)/W*100, sum(float(r['R_wrs'])*cov[r['zone']] for r in f)/W*100, W*900/1e6)
run_rows=[]
for d,name,units,rain in RUNS:
  s=json.load(open(A+d+'/08_summary.json')); st='1h_100yr'
  base={(r['variant'],r['storm']):float(r['landscape_BR_pp']) for r in rd(d,'04_sensitivity_oat.csv')}
  crit=rd(d,'09_criteria.csv'); npass=sum(r['pass']=='TRUE' for r in crit)
  dev=sum(float(r['share_of_avoided_pct']) for r in rd(d,'02_decomposition_full.csv') if r['developed']=='TRUE')
  mc=[r for r in rd(d,'05_monte_carlo.csv') if r['storm']==st]
  rb,rw,km2=wmean(d,st)
  run_rows.append(dict(name=name,units=units,rain=rain,km2=km2,rb=rb,rw=rw,br=base[('base',st)],grass=s[st]['landscape_BR_pp_wetland_cn_100pct'],
    cut=s[st]['landscape_cut_full_pct'],cutu=s[st]['landscape_cut_undeveloped_pct'],dev=dev,rho=float(mc[0]['median_rank_rho']),npass=npass,ncrit=len(crit),
    fails=[(r['storm'],r['criterion'],float(r['value'])) for r in crit if r['pass']!='TRUE']))
# paper15 reproduction
P15=rd('results','01_scenarios.csv'); full=[r for r in P15 if r['scenario']=='WRS_full']
T2={'Cedar Bayou Lake-Cedar Bayou':26,'Cedar Point Lateral-Cedar Bayou':15,'Ellis Branch-Cedar Bayou':22,'Goose Creek-Frontal Galveston Bay':42,'Halls Bayou':37,'Headwaters Greens Bayou':82,'Highlands Reservoir-San Jacinto River':48,'Hunting Bayou':9,'Little Whiteoak Bayou-Whiteoak Bayou':9,'Lower Greens Bayou':40,'Middle Greens Bayou':29,'North Dayton Oil Field-Cedar Bayou':56,'Red Bud Lake-Cedar Bayou':27,'Seaberg Reservoir-Cedar Bayou':31,'Upper Greens Bayou':68}
s15=json.load(open(A+'results/08_summary.json'))
med={st:(S.median(float(r['OR_pp']) for r in full if r['storm']==st),S.median(float(r['BR_pp']) for r in full if r['storm']==st)) for st in ['1h_1yr','1h_100yr','1h_500yr']}
# This run's own pooled retention and runoff cut. (Until 2026-12-10 these came from the notebook's equiv-1ft table,
# which is computed from the PAPER's reported retention, so the "This run" column showed the paper's values.)
EQ={}
for st in ['1h_1yr','1h_100yr','1h_500yr']:
  rb,rw,_=wmean('results',st); cut=float(next(r for r in full if r['storm']==st)['landscape_cut_pct']); EQ[st]=(rb,rw,cut)
mr=EQ
ORd=[dict(z=r['zone'],OR=round(float(r['OR_pp']),1),ORp=T2[r['zone']]) for r in full if r['storm']=='1h_100yr']
cls15={r['zone']:r['class_median'] for r in rd('results','06_orbr_robustness.csv') if r['storm']=='1h_100yr'}
# zonal chart data
Z='results_hcfcd_watershed_pfds_zonal'; one=rd('results_hcfcd_watershed_pfds','01_scenarios.csv')
dep={r['zone']:r for r in rd(Z,'12_zone_depths_pfds.csv')}; zs=rd(Z,'01_scenarios.csv'); zm=rd(Z,'05_monte_carlo.csv'); zo=rd(Z,'06_orbr_robustness.csv')
ch={}
for st in ['1h_1yr','1h_100yr','1h_500yr','24h_100yr','24h_500yr']:
  rows=[]
  for r in zs:
    if r['scenario']=='WRS_full' and r['storm']==st:
      z=r['zone']; g=lambda L,c:[x for x in L if all(x[k]==v for k,v in c.items())][0]
      u=g(zs,dict(scenario='WRS_undeveloped',storm=st,zone=z)); o1=g(one,dict(scenario='WRS_full',storm=st,zone=z)); m=g(zm,dict(storm=st,zone=z)); c=g(zo,dict(storm=st,zone=z))
      rows.append(dict(z=z,P=float(dep[z][st]),BR=round(float(r['BR_pp']),2),BR1=round(float(o1['BR_pp']),2),BRu=round(float(u['BR_pp']),2),p05=round(float(m['BR_p05']),2),p95=round(float(m['BR_p95']),2),cls=c['class_median'],OR=round(float(r['OR_pp']),1)))
  ch[st]=rows
d100={r['z']:r for r in ch['1h_100yr']}
maxdiff=max(abs(r['BR']-r['BR1']) for st in ch for r in ch[st])
def rank(v): o=sorted(v,key=lambda k:-v[k]); return {k:i for i,k in enumerate(o)}
ra=rank({r['z']:r['BR'] for r in ch['1h_100yr']}); rb_=rank({r['z']:r['BR1'] for r in ch['1h_100yr']}); n=len(ra)
rho=1-6*sum((ra[k]-rb_[k])**2 for k in ra)/(n*(n*n-1))
P100=[float(dep[z]['1h_100yr']) for z in dep]
# alluvial
tr=rd(Z,'13_landcover_transitions.csv'); allt=[r for r in tr if r['set']=='all']
yrs=sorted(set(r['from_year'] for r in allt)|{max(r['to_year'] for r in allt)})
cls=['Developed','Cultivated','Pasture/hay','Grassland','Forest','Scrub/shrub','Wetland','Barren','Water']
area={y:collections.Counter() for y in yrs}
for r in allt:
  area[r['from_year']][r['from']]+=float(r['km2'])
  if r['to_year']==yrs[-1]: area[r['to_year']][r['to']]+=float(r['km2'])
changed=sum(float(r['km2']) for r in tr if r['set']=='changed' and r['from_year']==yrs[0])
img=base64.b64encode(open(A+Z+'/13_landcover_alluvial.png','rb').read()).decode()
# --- HTML
f1=lambda x:f'{x:,.1f}'; f0=lambda x:f'{x:,.0f}'
prev=STYLE
css=prev[prev.find('<style>'):prev.find('</style>')+8]
css=re.sub(r'/\* VOICE.*?\*/','''/* VOICE work: results brief for co-authors and the reviewer response
   IDEA journal results page: finding first, every figure beside its paper counterpart
   PICTURE per-watershed retention gain under each watershed's own design storm, storm switch
   COLOUR white, ink, ultramarine, amber for undeveloped-only and flags
   TYPE Spectral 500 + Inter
   LAYOUT title + key figures, run comparison table, main chart full width, two-column reproduction, alluvial full width */''',css,flags=re.S)
css=css.replace('</style>','.track .uline{position:absolute;left:0;top:19px;height:5px;background:var(--flag);border-radius:0 2px 2px 0}\n.track .one{position:absolute;top:2px;width:2px;height:22px;margin-left:-1px;background:var(--ink)}\n.allu{background:#fff;border:1px solid var(--rule);border-radius:6px;padding:8px}\n.allu img{display:block;width:100%;height:auto}\nh3{font:600 16px/1.3 Inter,sans-serif;margin:18px 0 6px}\n</style>')
R=run_rows
runs_tbl='<thead><tr><th>Run</th><th>Units</th><th>Rainfall</th><th class="n">Land km²</th><th class="n">Retention, BAU → WRS</th><th class="n">Gain</th><th class="n">As grassland</th><th class="n">Runoff cut</th><th class="n">Undeveloped only</th><th class="n">From developed land</th><th class="n">Checks passed</th></tr></thead><tbody>'+''.join(
 f'<tr><td>{r["name"]}</td><td>{r["units"]}</td><td>{r["rain"]}</td><td class="n">{f0(r["km2"])}</td><td class="n">{r["rb"]:.1f} → {r["rw"]:.1f}%</td><td class="n">{r["br"]:.1f} pp</td><td class="n">{r["grass"]:.1f} pp</td><td class="n">{r["cut"]:.1f}%</td><td class="n">{r["cutu"]:.1f}%</td><td class="n">{r["dev"]:.0f}%</td><td class="n{" bad" if r["npass"]<r["ncrit"] else ""}">{r["npass"]} of {r["ncrit"]}</td></tr>' for r in R)+'</tbody>'
fails=[]
for r in R:
  for st,c,v in r['fails']: fails.append(f'{r["name"]}: {st.replace("_"," ")} class stability {v:.3f}')
paper={'1h_1yr':(62.2,76.0,9.43,36.6),'1h_100yr':(39.5,61.8,18.36,36.9),'1h_500yr':(35.3,59.2,20.17,37.0)}
rep='<thead><tr><th>Measure</th><th class="n">This run</th><th class="n">Paper</th></tr></thead><tbody>'
for st,lab in [('1h_1yr','1-yr'),('1h_100yr','100-yr'),('1h_500yr','500-yr')]:
  rep+=f'<tr><td>Retention {lab}, BAU → WRS</td><td class="n">{mr[st][0]:.1f} → {mr[st][1]:.1f}</td><td class="n">{paper[st][0]} → {paper[st][1]}</td></tr>'
rep+='<tr><td>Runoff cut, 1 / 100 / 500-yr (paper: its 1-ft metric, which equals its runoff cut)</td><td class="n">'+' / '.join(f'{EQ[st][2]:.1f}' for st in paper)+'%</td><td class="n">36.6 / 36.9 / 37.0%</td></tr>'
rep+='<tr><td>Median BR, 1 / 100 / 500-yr (pp)</td><td class="n">'+' / '.join(f'{med[st][1]:.2f}' for st in paper)+'</td><td class="n">9.43 / 18.36 / 20.17</td></tr>'
rep+=f'<tr><td>Median OR (pp)</td><td class="n">{med["1h_100yr"][0]:.2f}</td><td class="n">30.50</td></tr><tr><td>Valid terrestrial pixels</td><td class="n">1,526,138</td><td class="n">1,596,314</td></tr><tr><td>Study area (km²)</td><td class="n">1,436.7</td><td class="n">≈1,437</td></tr></tbody>'
areas='<thead><tr><th>Group</th>'+''.join(f'<th class="n">{y}</th>' for y in yrs)+'<th class="n">Change</th></tr></thead><tbody>'
for c in cls:
  v=[area[y][c] for y in yrs]; dlt=v[-1]-v[0]
  areas+=f'<tr><td>{c}</td>'+''.join(f'<td class="n">{f0(x)}</td>' for x in v)+f'<td class="n">{"+" if dlt>0 else "−"}{f0(abs(dlt))}</td></tr>'
areas+='</tbody>'
dev_ch=area[yrs[-1]]['Developed']-area[yrs[0]]['Developed']
losses=sorted(((area[yrs[-1]][c]-area[yrs[0]][c],c) for c in cls))[:3]
loss_txt=', '.join(f'{c.lower()} ({f0(abs(v))} km²)' for v,c in losses)
top3=sorted(ch['1h_100yr'],key=lambda r:-r['BR'])[:3]
data=json.dumps(dict(ch=ch,OR=ORd,cls15=cls15),separators=(',',':'))
html=f'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Wetland Robustness Summary</title>
<link href="https://fonts.googleapis.com/css2?family=Spectral:wght@500;600&family=Inter:wght@400;500;600&display=swap" rel="stylesheet">
{css}
</head><body>
<section class="band"><div class="wrap">
<div class="top">
<div>
<h1>Which watersheds benefit most is robust; how much they benefit is not</h1>
<p style="background:#fff4d6;border:1px solid #e0c060;border-radius:6px;padding:8px 12px;font-size:14px"><b>Snapshot (2026-12-08), superseded.</b> These pages describe the earlier runs with the full restoration scenario (developed land converted too) and read the archived folders in analysis/archive_superseded/. Current results: the undeveloped-land main scenario, the manuscript figure set (tools/manuscript_figures) and the downstream cascade.</p>
<p class="lede">Latest outputs of the robustness notebook (7 Dec 2026): the paper's 15 subwatersheds and three county-wide runs over the HCFCD watersheds. Wetland means C-CAP classes 13–18 only; unconsolidated shore and aquatic beds are never converted.</p>
</div>
<div class="kpis">
<div class="kpi"><b>{min(r["rho"] for r in R):.2f}–{max(r["rho"] for r in R):.2f}</b><span>median rank ρ across Monte Carlo draws, 100-yr</span></div>
<div class="kpi"><b>{min(r["dev"] for r in R):.0f}–{max(r["dev"] for r in R):.0f}%</b><span>of avoided runoff comes from converting developed land</span></div>
<div class="kpi"><b>{R[3]["br"]:.1f} → {R[3]["grass"]:.1f} pp</b><span>county gain, 100-yr, if wetlands act like grassland</span></div>
<div class="kpi"><b>{sum(r["npass"] for r in R)} of {sum(r["ncrit"] for r in R)}</b><span>pre-specified checks pass across the four runs</span></div>
</div>
</div>

<h2 style="margin-top:28px">Four runs, one pattern</h2>
<div class="scroll"><table>{runs_tbl}</table></div>
<p class="note">Figures for the 1-h 100-yr storm. Gain is the landscape percentage-point increase in mean retention. "As grassland": wetlands (existing and restored) retain no more than grassland. "Undeveloped only": runoff cut when restoration skips developed land. Retention here is weighted by land area from unit means, so it is approximate; the runoff cut is the mean of unit cuts. Checks that fail: {"; ".join(fails)}.</p>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap">
<div class="bar-head">
<div><h2 id="chartTitle">Retention gain by HCFCD watershed</h2>
<div class="legend"><span><i style="width:16px;height:10px;background:var(--acc)"></i>BR, own depth</span><span><i style="width:2px;height:14px;background:var(--ink)"></i>BR with one depth everywhere</span><span><i style="width:16px;height:5px;background:var(--flag)"></i>undeveloped land only</span><span><i style="width:16px;height:2px;background:var(--ink);opacity:.55"></i>Monte Carlo 5–95%</span></div></div>
<div class="seg" role="group" aria-label="Design storm" id="seg"></div>
</div>
<div class="chart" id="chart"></div>
<p class="note">Each watershed uses NOAA Atlas 14 depths queried inside it (1-h 100-yr: {min(P100):.0f}–{max(P100):.0f} mm). Using one depth everywhere instead changes no watershed's gain by more than {maxdiff:.1f} pp (rank ρ {rho:.3f}). The top three at 1-h 100-yr are {", ".join(r["z"] for r in top3)}.</p>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap two">
<div>
<h2>The paper's 15 subwatersheds reproduce closely</h2>
<div class="scroll"><table>{rep}</table></div>
<p class="note">Retention and runoff cut are pooled over all pixels, as in the paper. Existing-wetland shares match Table 2 best with open water in the denominator (mean error 0.23 pp). Goose Creek–Frontal Galveston Bay is matched to WBD unit 120401040706 "Goose Creek", which closes the study-area total.</p>
</div>
<div>
<h2>OR matches Table 2 except in the two water-dominated units</h2>
<div class="legend" style="margin-bottom:8px"><span><i style="width:10px;height:10px;border-radius:50%;background:var(--acc)"></i>this run</span><span><i style="width:10px;height:10px;border-radius:50%;border:2px solid var(--mute)"></i>paper, Table 2</span></div>
<div class="dots" id="dots"></div>
<div class="axis" style="margin-left:calc(min(14em,40%) + 12px)"><span>0</span><span>45</span><span>90 pp</span></div>
<p class="note">Goose Creek and Highlands Reservoir are about 22% open water; the original probably counted wetland potential on open water, which this code excludes.</p>
</div>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap">
<h2>Development grew by {f0(dev_ch)} km² from {yrs[0]} to {yrs[-1]}</h2>
<p>Land cover in the HCFCD footprint ({f0(sum(area[yrs[0]].values()))} km²) across all six C-CAP regional releases, in nine groups. The largest losses were {loss_txt}. Panel A follows every pixel; panel B follows the {f0(changed)} km² whose group changed at least once.</p>
<div class="allu"><img alt="Alluvial diagram of C-CAP land-cover groups for the HCFCD watersheds, {", ".join(yrs)}" src="data:image/png;base64,{img}"></div>
<div class="scroll" style="margin-top:16px"><table>{areas}</table></div>
<p class="note">Areas in km². Developed is C-CAP classes 2–5; Forest 9–11; Wetland 13–18; Barren 19–20; Water 21–23. The 2021 file is NOAA's December 2024 re-issue, so some 2016–2021 change may be reclassification.</p>
</div></section>

<section class="band" style="padding-top:0"><div class="wrap two">
<div>
<h2>What this means for the manuscript</h2>
<ul>
<li>The OR–BR ranking is stable under curve-number, soil, initial-abstraction, antecedent-moisture and rainfall changes; the top-tier subwatersheds hold in almost every draw.</li>
<li>The size of the benefit rests on two assumptions: converting developed land supplies most of the avoided runoff, and wetlands with CN = 1 retain all rainfall. Reviewers questioning realism will focus here.</li>
<li>OR and BR are linked by construction (BR grows with the area converted), so Figure 7's relationship is expected, not a finding.</li>
<li>Median-based classes are fragile for units near the median: class stability under tercile thresholds falls just short of 70% in some runs.</li>
</ul>
</div>
<div>
<h2>Decided with the authors</h2>
<ul>
<li>Restored wetland class: any of 13–18 gives the same result (all have CN = 1); 15 is kept.</li>
<li>Wetland uncertainty up to grassland curve numbers is accepted: flood-mitigation buyouts often leave only grass.</li>
<li>Goose Creek–Frontal Galveston Bay is WBD unit "Goose Creek" (confirmed).</li>
<li>The county-scale region of interest is the HCFCD watershed layer (about 7,354 km²), not Harris County's boundary.</li>
</ul>
<p>Wetland shares and OR are a percentage of land with soil data (open water excluded), matching the modelled area. State this in the revised methods.</p>
<p class="note">Full reports for each run are sent alongside this page. Unpublished results.</p>
</div>
</div></section>

<script>
{{
const D={data};
const ORDER=["1h_1yr","1h_100yr","1h_500yr","24h_100yr","24h_500yr"],LAB={{"1h_1yr":"1-h 1-yr","1h_100yr":"1-h 100-yr","1h_500yr":"1-h 500-yr","24h_100yr":"24-h 100-yr","24h_500yr":"24-h 500-yr"}};
const esc=s=>String(s).replace(/[&<>"']/g,c=>({{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}}[c]));
const seg=document.getElementById("seg");
seg.innerHTML=ORDER.map(s=>`<button data-s="${{s}}" aria-pressed="${{s==="1h_100yr"}}">${{LAB[s]}}</button>`).join("");
function draw(s){{
  const g=D.ch[s].slice().sort((a,b)=>b.BR-a.BR),max=Math.ceil(Math.max(...g.map(r=>Math.max(r.p95,r.BR1)))/10)*10,pc=v=>(v/max*100).toFixed(2)+"%";
  document.getElementById("chartTitle").textContent="Retention gain by HCFCD watershed, "+LAB[s]+" storm";
  document.getElementById("chart").innerHTML=g.map(r=>`<div class="lab">${{esc(r.z)}}<b class="chip">${{esc(r.cls)}}</b><small>${{r.P}} mm · OR ${{r.OR}} pp · one depth ${{r.BR1.toFixed(1)}} pp</small></div><div class="track"><div class="full" style="width:${{pc(r.BR)}}"></div><div class="uline" style="width:${{pc(r.BRu)}}"></div><div class="ci" style="left:${{pc(r.p05)}};width:${{pc(r.p95-r.p05)}}"></div><div class="one" style="left:${{pc(r.BR1)}}"></div></div><div class="val">${{r.BR.toFixed(1)}} pp</div>`).join("")+`<div class="axis"><span>0</span><span>${{max/2}}</span><span>${{max}} pp</span></div>`;
}}
seg.querySelectorAll("button").forEach(b=>b.addEventListener("click",()=>{{seg.querySelectorAll("button").forEach(x=>x.setAttribute("aria-pressed",x===b));draw(b.dataset.s)}}));
draw("1h_100yr");
const short=s=>s.replace(/-Cedar Bayou$/," – Cedar B.").replace("-San Jacinto River"," – San Jacinto").replace("-Frontal Galveston Bay"," – Frontal G. Bay").replace("-Whiteoak Bayou"," – Whiteoak");
const o=D.OR.slice().sort((a,b)=>b.ORp-a.ORp),p=v=>(v/90*100).toFixed(2)+"%";
document.getElementById("dots").innerHTML=o.map(r=>{{const lo=Math.min(r.OR,r.ORp),hi=Math.max(r.OR,r.ORp),big=hi-lo>5;return `<div${{big?' class="bad"':""}}>${{esc(short(r.z))}} <b class="chip">${{esc(D.cls15[r.z])}}</b></div><div class="dtrack">${{big?`<div class="ln" style="left:${{p(lo)}};width:${{p(hi-lo)}}"></div>`:""}}<div class="b" style="left:${{p(r.ORp)}}"></div><div class="a" style="left:${{p(r.OR)}}"></div></div>`}}).join("");
}}
</script>
</body></html>
'''
open(OUT+'wetland_robustness_summary.html','w',encoding='utf-8').write(html)
print('ok', [ (r['name'],round(r['br'],1),round(r['grass'],1),round(r['dev']),r['npass'],r['ncrit'],round(r['rho'],3)) for r in R], 'maxdiff',maxdiff,'rho',round(rho,3), fails)

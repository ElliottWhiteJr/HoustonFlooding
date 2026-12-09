# Builds a standalone HTML summary page from the notebook's results folders.
# Run from anywhere:  python3 tools/summary_pages/build_combined.py
# Reads analysis/results*/ (produce them first with run.R) and writes to analysis/summary_pages/ (gitignored).
# The page text states specific findings: re-read it against the numbers whenever results change.
import os
ROOT=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HERE=os.path.dirname(os.path.abspath(__file__))
OUTDIR=os.path.join(ROOT,'analysis','summary_pages')+'/'; os.makedirs(OUTDIR,exist_ok=True)
STYLE='<style>\n'+open(os.path.join(HERE,'style.css')).read()+'</style>'
import re,json,csv
F=OUTDIR
A=os.path.join(ROOT,'analysis')+'/'
m=open(F+'wetland_robustness_summary.html').read()
c=open(F+'wetland_community_impacts.html').read()
secs=lambda h:re.findall(r'<section class="band".*?</section>',h,flags=re.S)
ms,cs=secs(m),secs(c)
assert len(ms)==5 and len(cs)==8,(len(ms),len(cs))
head=m[:m.index('<body>')].replace('<title>Wetland Robustness Summary</title>','<title>Wetland Restoration Summary</title>')
script=m[m.index('<script>'):m.index('</script>')+9]
# pull numbers
def kv(h,label):  # value of a KPI by its span text
  mm=re.search(r'<b>([^<]*)</b><span>'+re.escape(label),h); return mm.group(1)
rho=kv(m,'median rank ρ'); grass=kv(m,'county gain, 100-yr'); checks=kv(m,'pre-specified checks')
dev=kv(m,'of avoided runoff'); hhv=kv(c,'high-priority (HH)'); buy=kv(c,'more buyout lots'); ci=kv(c,'concentration index'); q5=kv(c,'local retention gain, most vulnerable')
lede_c=re.search(r'<p class="lede">(.*?)</p>',c,flags=re.S).group(1)
hero=f'''<section class="band"><div class="wrap">
<div class="top">
<div>
<h1>Where wetland restoration helps most is robust and broadly equitable; how much it helps depends on how restored wetlands behave</h1>
<p style="background:#fff4d6;border:1px solid #e0c060;border-radius:6px;padding:8px 12px;font-size:14px"><b>Snapshot (2026-12-08), superseded.</b> These pages describe the earlier runs with the full restoration scenario (developed land converted too) and read the archived folders in analysis/archive_superseded/. Current results: the undeveloped-land main scenario, the manuscript figure set (tools/manuscript_figures) and the downstream cascade.</p>
<p class="lede">Combined results of the robustness notebook (8 Dec 2026). Part 1 covers the runoff model: the paper's 15 subwatersheds and three runs over the 23 HCFCD watersheds, the region of interest. Part 2 covers who lives where the gain occurs: {lede_c.split("). ",1)[1] if "). " in lede_c else lede_c}</p>
</div>
<div class="kpis">
<div class="kpi"><b>{rho}</b><span>median rank ρ across Monte Carlo draws: the ranking is stable</span></div>
<div class="kpi"><b>{grass}</b><span>county gain, 100-yr, if wetlands act like grassland</span></div>
<div class="kpi"><b>{hhv}</b><span>high-priority (HH) watersheds with above-median social vulnerability</span></div>
<div class="kpi"><b>{buy}</b><span>more buyout lots per household, most vs least vulnerable fifth</span></div>
</div>
</div>
<nav class="toc" aria-label="Contents"><a href="#p1">1 · Runoff model</a><a href="#p2">2 · Communities</a><a href="#p3">3 · Implications and limits</a></nav>
</div></section>'''
def part(id_,n,title,sub):
  return f'<section class="band part" id="{id_}" style="padding-top:0"><div class="wrap"><p class="kicker">Part {n}</p><h2 class="ptitle">{title}</h2><p>{sub}</p></div></section>'
# part 1: modelling section 0 without its hero
m0=re.sub(r'<div class="top">.*?</div>\s*</div>\s*</div>\s*',"",ms[0],count=1,flags=re.S)
m0=m0.replace('<h2 style="margin-top:28px">Four runs, one pattern</h2>','<h2>Four runs, one pattern</h2>')
m0=m0.replace('<section class="band">','<section class="band" style="padding-top:0">',1)
p1=part('p1',1,'The runoff model',f'Converting wetland-potential land (classes 5–9) to wetland raises modelled retention everywhere. The ranking of where it helps most holds up under every uncertainty tested, and {checks} pre-specified checks pass. {dev} of avoided runoff comes from converting developed land.')
p2=part('p2',2,'Who lives where the gain occurs',f'The gain reaches communities about equally (concentration index {ci}). Locally, the most vulnerable fifth gains somewhat less ({q5}) because its neighbourhoods are dense and have less restorable land. Buyouts already fall heavily on them.')
# implications: merge the two lists
li=lambda s:re.findall(r'<li>.*?</li>',s,flags=re.S)
mimp=li(ms[4].split('Decided with the authors')[0]); cimp=li(cs[7].split('<h2>Limits</h2>')[0]); lim=li(cs[7].split('<h2>Limits</h2>')[1])
dec=re.search(r'<h2>Decided with the authors</h2>.*?</div>',ms[4],flags=re.S).group(0)
p3=f'''<section class="band part" id="p3" style="padding-top:0"><div class="wrap"><p class="kicker">Part 3</p><h2 class="ptitle">Implications and limits</h2></div></section>
<section class="band" style="padding-top:0"><div class="wrap two">
<div>
<h2>What this means for the manuscript</h2>
<h3>Runoff model</h3><ul>{"".join(mimp)}</ul>
<h3>Communities</h3><ul>{"".join(cimp)}</ul>
</div>
<div>
{re.sub(r'<p class="note">Full reports.*?</p>','',dec,flags=re.S).replace("</div>","")}
<h2 style="margin-top:22px">Limits</h2>
<ul>{"".join(lim)}</ul>
<p class="note">Unpublished results. Full reports for each run and the CSV tables were sent alongside this page.</p>
</div>
</div></section>'''
css_add='''<style>.toc{display:flex;flex-wrap:wrap;gap:8px 18px;margin-top:22px;font:500 14px Inter,sans-serif}.toc a{color:var(--acc);text-decoration:none;border-bottom:1px solid currentColor}
.part{padding-top:8px!important}.part .wrap{border-top:2px solid var(--ink);padding-top:18px}.kicker{font:600 12px Inter,sans-serif;letter-spacing:.08em;text-transform:uppercase;color:var(--acc);margin:0 0 4px}.ptitle{font-size:30px;margin:0 0 8px}
.track .uline{position:absolute;left:0;top:19px;height:5px;background:var(--flag);border-radius:0 2px 2px 0}.track .one{position:absolute;top:2px;width:2px;height:22px;margin-left:-1px;background:var(--ink)}
svg .t{font:12px Inter,sans-serif;fill:var(--mute)}svg .s{fill:var(--ink);font-size:11px}.mute{color:var(--mute);font-size:.88em}.figbox{background:#fff;border:1px solid var(--rule);border-radius:6px;padding:8px}</style>'''
page=head.replace('</head>',css_add+'\n</head>')+'<body>\n'+hero+p1+m0+ms[1]+ms[2]+ms[3]+p2+''.join(cs[1:7])+p3+script+'\n</body></html>\n'
open(F+'wetland_restoration_combined_summary.html','w').write(page)
print('ok',len(page), rho, grass, hhv, buy, ci, q5, checks, dev)

// Print the HTML pages in analysis/manuscript_figures to PDF (and the methods infographic to PNG) with Playwright.
//   node tools/manuscript_figures/to_pdf.js [figures_dir]
const path = require('path'), fs = require('fs');
const { chromium } = require('playwright');
const D = path.resolve(process.argv[2] || path.join(__dirname, '..', '..', 'analysis', 'manuscript_figures'));
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  for (const [name, opts] of [['results', { format: 'Letter' }], ['methods', { width: '17in', height: '11in', landscape: false }]]) {
    const f = path.join(D, name + '.html');
    if (!fs.existsSync(f)) { console.log('skip (missing)', f); continue; }
    await page.goto('file://' + f, { waitUntil: 'load' });
    await page.emulateMedia({ media: 'print' });
    await page.pdf({ path: path.join(D, name + '.pdf'), printBackground: true, preferCSSPageSize: name === 'results', ...opts });
    console.log('wrote', path.join(D, name + '.pdf'));
    if (name === 'methods') {
      await page.emulateMedia({ media: 'screen' });
      await page.setViewportSize({ width: 1632, height: 1056 });
      await page.screenshot({ path: path.join(D, 'methods.png'), fullPage: true, scale: 'device' });
      console.log('wrote', path.join(D, 'methods.png'));
    }
  }
  await browser.close();
})();

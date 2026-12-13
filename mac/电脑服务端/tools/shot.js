const { chromium } = require('C:/Users/86136/Desktop/局域网led同步/node_modules/playwright-core');

(async () => {
  const browser = await chromium.launch({ channel: 'msedge' });
  const page = await browser.newPage({ viewport: { width: 1680, height: 1050 }, deviceScaleFactor: 1 });
  const errs = [];
  page.on('console', (m) => { if (m.type() === 'error') errs.push('console: ' + m.text()); });
  page.on('pageerror', (e) => errs.push('pageerror: ' + e.message));
  await page.goto('http://127.0.0.1:8765/', { waitUntil: 'load' });
  await page.waitForTimeout(2500);
  await page.screenshot({ path: 'D:/PyCode/手机LED同步控制/电脑服务端/docs/panel.png', fullPage: true });
  console.log('ERRORS: ' + JSON.stringify(errs, null, 1));
  await browser.close();
})();
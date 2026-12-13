// 桌面 + 平板竖屏/横屏三种视角各截一张，顺带校验快捷条显隐与二维码入口
const { chromium } = require('C:/Users/86136/Desktop/局域网led同步/node_modules/playwright-core');

const OUT = 'D:/PyCode/手机LED同步控制/电脑服务端/docs/';

(async () => {
  const browser = await chromium.launch({ channel: 'msedge' });
  const errs = [];

  async function shot(w, h, file, opts = {}) {
    const page = await browser.newPage({
      viewport: { width: w, height: h },
      deviceScaleFactor: opts.scale || 1,
      hasTouch: !!opts.touch,
      isMobile: !!opts.touch,
    });
    page.on('console', (m) => { if (m.type() === 'error') errs.push(`${file} console: ${m.text()}`); });
    page.on('pageerror', (e) => errs.push(`${file} pageerror: ${e.message}`));
    await page.goto('http://127.0.0.1:8765/', { waitUntil: 'load' });
    await page.waitForTimeout(2200);
    const bar = await page.evaluate(() => getComputedStyle(document.querySelector('#quickbar')).display);
    console.log(`${file}  ${w}x${h}  quickbar=${bar}`);
    await page.screenshot({ path: OUT + file, fullPage: true });
    return page;
  }

  await shot(1680, 1050, 'panel.png');

  const p = await shot(834, 1194, 'tablet-portrait.png', { touch: true, scale: 1 });
  await p.close();

  const l = await shot(1194, 834, 'tablet-landscape.png', { touch: true, scale: 1 });
  // 顺手验证「平板扫码打开」入口
  await l.click('#btn-tablet');
  await l.waitForTimeout(500);
  await l.screenshot({ path: OUT + 'tablet-qr.png' });
  const shown = await l.evaluate(() => document.querySelector('#tablet-overlay').classList.contains('show'));
  const url = await l.evaluate(() => document.querySelector('#tablet-url').textContent);
  console.log('overlay=' + shown + ' url=' + url);
  await l.close();

  console.log('ERRORS: ' + JSON.stringify(errs, null, 1));
  await browser.close();
})();
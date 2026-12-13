// 把面板上的配网二维码单独截出来，供 zxing 程序化解码校验
const { chromium } = require('C:/Users/86136/Desktop/局域网led同步/node_modules/playwright-core');

(async () => {
  const browser = await chromium.launch({ channel: 'msedge' });
  const page = await browser.newPage({ viewport: { width: 1680, height: 1050 }, deviceScaleFactor: 2 });
  await page.goto('http://127.0.0.1:8765/', { waitUntil: 'load' });
  await page.waitForTimeout(2500);
  const el = await page.$('#qr-canvas');
  if (!el) { console.log('NO_QR'); await browser.close(); return; }
  await el.screenshot({ path: 'D:/PyCode/手机LED同步控制/电脑服务端/tools/_qr.png' });
  const url = await page.evaluate(() => {
    const n = document.querySelector('#setup-addr');
    return n ? n.textContent.trim() : '';
  });
  console.log('SETUP_URL: ' + url);
  await browser.close();
})();
// 用 Chrome DevTools 协议打开主控面板，收集 JS 报错并截图。
// 用法：node tools/mac_ui_check.js [url] [out.png]
const fs = require('fs');

const URL_PANEL = process.argv[2] || 'http://127.0.0.1:8765/';
const OUT = process.argv[3] || '/tmp/panel-mac.png';
const DEBUG_PORT = process.env.CDP_PORT || 9333;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function main() {
  // 等 Chrome 的调试端口起来
  let target = null;
  for (let i = 0; i < 40; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${DEBUG_PORT}/json/list`)).json();
      target = list.find((t) => t.type === 'page');
      if (target) break;
    } catch (e) { /* 还没起来 */ }
    await sleep(250);
  }
  if (!target) throw new Error('连不上 Chrome 调试端口');

  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });

  let id = 0;
  const pending = new Map();
  const problems = [];
  const logs = [];

  ws.onmessage = (ev) => {
    const msg = JSON.parse(ev.data);
    if (msg.id && pending.has(msg.id)) {
      const { res, rej } = pending.get(msg.id);
      pending.delete(msg.id);
      msg.error ? rej(new Error(JSON.stringify(msg.error))) : res(msg.result);
      return;
    }
    if (msg.method === 'Runtime.exceptionThrown') {
      const d = msg.params.exceptionDetails;
      problems.push('未捕获异常: ' + (d.exception?.description || d.text));
    }
    if (msg.method === 'Runtime.consoleAPICalled') {
      const text = msg.params.args.map((a) => a.value ?? a.description ?? '').join(' ');
      logs.push(`[${msg.params.type}] ${text}`);
      if (msg.params.type === 'error') problems.push('console.error: ' + text);
    }
    if (msg.method === 'Log.entryAdded' && msg.params.entry.level === 'error') {
      problems.push('日志错误: ' + msg.params.entry.text + ' ' + (msg.params.entry.url || ''));
    }
  };

  const send = (method, params = {}) => new Promise((res, rej) => {
    const mid = ++id;
    pending.set(mid, { res, rej });
    ws.send(JSON.stringify({ id: mid, method, params }));
  });

  await send('Runtime.enable');
  await send('Log.enable');
  await send('Page.enable');
  await send('Page.navigate', { url: URL_PANEL });
  await sleep(4000);

  const info = await send('Runtime.evaluate', {
    expression: `JSON.stringify({
      title: document.title,
      addr: (document.querySelector('#setup-addr')||{}).textContent || '',
      conn: (document.querySelector('#conn-text')||{}).textContent || '',
      devices: (document.querySelector('#device-list')||{}).innerText || '',
      matrix: (document.querySelector('#matrix-stat')||{}).textContent || '',
      footIp: (document.querySelector('#foot-ip')||{}).textContent || '',
      body: document.body.innerText.slice(0, 400)
    })`,
    returnByValue: true,
  });

  const shot = await send('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(OUT, Buffer.from(shot.data, 'base64'));

  console.log('标题:', JSON.parse(info.result.value).title);
  console.log('截图:', OUT);
  const v = JSON.parse(info.result.value);
  console.log('配网地址:', v.addr, '| 连接状态:', v.conn, '| 底栏IP:', v.footIp);
  console.log('设备列表:', v.devices.replace(/\n/g, ' / ').slice(0, 200));
  console.log('页面摘要:', v.body.replace(/\n/g, ' | ').slice(0, 300));
  console.log('控制台:'); logs.slice(0, 10).forEach((l) => console.log('  ' + l));
  console.log(problems.length ? '发现 ' + problems.length + ' 个问题:' : '没有 JS 报错 ✓');
  problems.forEach((p) => console.log('  ✗ ' + p));

  ws.close();
  process.exit(problems.length ? 1 : 0);
}

main().catch((e) => { console.error('检查失败:', e.message); process.exit(2); });

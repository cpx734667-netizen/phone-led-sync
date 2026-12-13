/* ============================================================
   主控面板逻辑
   - 与 Python 服务端单条 WebSocket（同源 /ws）
   - 所有业务状态以服务端为准，这里只负责展示与下发指令
   - 时钟：NTP 式 ping/pong 估计 server - performance.now 的偏移，用来画节拍相位
   ============================================================ */
(() => {
  'use strict';

  const $ = (id) => document.getElementById(id);
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

  const S = {
    ws: null,
    connected: false,
    retry: 0,
    state: null,
    prev: {},                 // 上一次渲染用的签名
    clockOffset: 0,           // serverMs - performance.now()
    clockReady: false,
    rtt: null,
    pending: new Map(),
    reqSeq: 0,
    selCell: null,            // {r,c}
    selDevice: null,
    effectType: null,
    paramTimer: 0,
    lastBeat: -1,
    logs: [],
  };

  const serverNow = () => performance.now() + S.clockOffset;

  /* ---------------- 提示 ---------------- */
  function toast(msg, isErr = false) {
    const el = $('toast');
    el.textContent = msg;
    el.className = 'toast show' + (isErr ? ' err' : '');
    clearTimeout(toast._t);
    toast._t = setTimeout(() => { el.className = 'toast'; }, 2400);
  }

  function log(msg) {
    const t = new Date();
    const hh = String(t.getHours()).padStart(2, '0');
    const mm = String(t.getMinutes()).padStart(2, '0');
    const ss = String(t.getSeconds()).padStart(2, '0');
    S.logs.unshift({ t: `${hh}:${mm}:${ss}`, msg });
    S.logs = S.logs.slice(0, 80);
    const panel = $('log-panel');
    panel.classList.add('show');
    $('log-list').innerHTML = S.logs
      .map((x) => `<li><span>${x.t}</span>${escapeHtml(x.msg)}</li>`)
      .join('');
    clearTimeout(log._t);
    log._t = setTimeout(() => panel.classList.remove('show'), 14000);
  }

  const escapeHtml = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

  /* ---------------- WebSocket ---------------- */
  function connect() {
    const proto = location.protocol === 'https:' ? 'wss' : 'ws';
    const ws = new WebSocket(`${proto}://${location.host}/ws`);
    S.ws = ws;

    ws.onopen = () => {
      S.retry = 0;
      S.clockReady = false;
      setConn('ok', '已连接');
      ws.send(JSON.stringify({ type: 'hello', role: 'master', name: '主控面板' }));
      burstPing(5);
      log('已连接服务端');
    };

    ws.onmessage = (ev) => {
      let msg;
      try { msg = JSON.parse(ev.data); } catch { return; }
      handle(msg);
    };

    ws.onclose = () => {
      S.connected = false;
      setConn('bad', '连接断开');
      const wait = Math.min(5000, 400 * 2 ** S.retry++);
      setTimeout(connect, wait);
    };

    ws.onerror = () => setConn('warn', '连接异常');
  }

  function setConn(level, text) {
    const pill = $('pill-conn');
    pill.className = 'pill ' + level;
    $('conn-text').textContent = text;
  }

  function send(obj) {
    if (!S.ws || S.ws.readyState !== 1) return false;
    S.ws.send(JSON.stringify(obj));
    return true;
  }

  function cmd(action, payload = {}) {
    return new Promise((resolve, reject) => {
      if (!S.ws || S.ws.readyState !== 1) { reject(new Error('未连接服务端')); return; }
      const reqId = ++S.reqSeq;
      S.pending.set(reqId, { resolve, reject });
      S.ws.send(JSON.stringify({ type: 'cmd', action, payload, reqId }));
      setTimeout(() => {
        if (S.pending.has(reqId)) {
          S.pending.delete(reqId);
          reject(new Error('指令超时：' + action));
        }
      }, 5000);
    });
  }

  function ping() {
    send({ type: 'ping', id: Date.now() + '-' + Math.random().toString(36).slice(2, 6), t0: performance.now() });
  }
  function burstPing(n = 5) {
    for (let i = 0; i < n; i++) setTimeout(ping, i * 110);
  }

  function handle(msg) {
    switch (msg.type) {
      case 'pong': {
        const t2 = performance.now();
        const rtt = Math.max(0, t2 - msg.t0);
        const off = msg.t1 - (msg.t0 + t2) / 2;
        S.rtt = S.rtt == null ? rtt : S.rtt * 0.7 + rtt * 0.3;
        if (!S.clockReady) {
          S.clockOffset = off;          // 第一次直接采用，避免逐次逼近导致相位乱跳
          S.clockReady = true;
        } else {
          const delta = off - S.clockOffset;
          S.clockOffset += Math.abs(delta) > 60 ? delta : delta * 0.35;
        }
        S.connected = true;
        break;
      }
      case 'welcome':
        S.connected = true;
        setConn('ok', '已连接');
        if (msg.serverId) $('pill-addr').textContent = msg.serverId;
        break;
      case 'state':
        applyState(msg.state);
        break;
      case 'cmdResult': {
        const p = S.pending.get(msg.reqId);
        if (p) {
          S.pending.delete(msg.reqId);
          if (msg.ok) p.resolve(msg.data); else { p.reject(new Error(msg.error || '失败')); }
        }
        if (!msg.ok) toast(msg.error || '操作失败', true);
        break;
      }
      case 'tapResult':
        if (msg.bpm) {
          $('bpm-value').textContent = fmtBpm(msg.bpm);
          $('bpm-input').value = fmtBpm(msg.bpm);
          $('pill-bpm').textContent = fmtBpm(msg.bpm) + ' BPM';
        }
        break;
      case 'error':
        toast(msg.error || '服务端错误', true);
        break;
      default:
        break;
    }
  }

  const fmtBpm = (v) => {
    const n = Number(v) || 0;
    return Math.abs(n - Math.round(n)) < 0.05 ? String(Math.round(n)) : n.toFixed(1);
  };

  /* ---------------- 状态渲染 ---------------- */
  function applyState(s) {
    if (!s) return;
    S.state = s;

    // 顶部
    const online = s.devices.filter((d) => d.online).length;
    $('pill-online').textContent = online;
    $('pill-total').textContent = s.devices.length;
    $('pill-bpm').textContent = fmtBpm(s.tempo.bpm) + ' BPM';
    const run = s.transport && s.transport.running;
    const pillRun = $('pill-run');
    pillRun.textContent = run ? (s.flash.preview ? '预演中' : '演出中') : '已停止';
    pillRun.className = 'pill pill-state ' + (run ? 'is-run' : 'is-stop');
    $('btn-start').disabled = !!run;
    $('btn-stop').disabled = !run;
    $('qb-start').disabled = !!run;
    $('qb-stop').disabled = !run;
    $('qb-bpm').textContent = fmtBpm(s.tempo.bpm) + ' BPM';

    $('foot-version').textContent = 'v' + (s.version || '--');
    $('foot-ip').textContent = `${s.lanIp}:${s.port}`;

    renderMatrix(s);
    renderSizePresets(s);
    renderDevices(s);
    renderPresets(s);
    renderControls(s);
    renderEffects(s);
    renderChecklist(s);
    renderSetup(s);
    renderMode(s);
    if (window.Frames) window.Frames.render(s);
  }

  /* ---------------- 运行模式（节拍 / 帧序列） ---------------- */
  function renderMode(s) {
    const mode = s.mode === 'frame' ? 'frame' : 'beat';
    document.querySelectorAll('#mode-bar .mode-btn').forEach((b) => {
      b.classList.toggle('is-on', b.dataset.mode === mode);
    });
    $('mode-hint').textContent = mode === 'frame'
      ? '手绘帧序列驱动亮度，与节拍互斥'
      : '按 BPM 节拍驱动闪光';
    $('beat-card').hidden = mode === 'frame';
    $('effect-card').hidden = mode === 'frame';
    $('frame-card').hidden = mode !== 'frame';
  }

  function bindMode() {
    document.querySelectorAll('#mode-bar .mode-btn').forEach((b) => {
      b.addEventListener('click', () => {
        const mode = b.dataset.mode;
        if (S.state && S.state.mode === mode) return;
        cmd('mode.set', { mode })
          .then(() => toast(mode === 'frame' ? '已切到帧序列模式' : '已切到节拍效果模式'))
          .catch((e) => toast(e.message, true));
      });
    });
  }

  function renderSizePresets(s) {
    const sig = JSON.stringify(s.matrixPresets);
    if (S.prev.sizePresets === sig) return;
    S.prev.sizePresets = sig;
    const box = $('size-presets');
    box.innerHTML = (s.matrixPresets || []).map((p) =>
      `<button class="chip" data-r="${p.rows}" data-c="${p.cols}">${p.rows}×${p.cols}</button>`).join('');
    box.querySelectorAll('.chip').forEach((b) => {
      b.addEventListener('click', () => {
        cmd('matrix.resize', { rows: +b.dataset.r, cols: +b.dataset.c })
          .then(() => toast(`矩阵改为 ${b.dataset.r}×${b.dataset.c}`))
          .catch((e) => toast(e.message, true));
      });
    });
  }

  /* ---------- 矩阵 ---------- */
  function renderMatrix(s) {
    const sig = JSON.stringify([s.matrix, s.devices.map((d) => [d.id, d.online, d.name, d.brightness, d.model])]);
    if (S.prev.matrix === sig) return;
    S.prev.matrix = sig;

    const grid = $('matrix-grid');
    grid.style.setProperty('--cols', s.matrix.cols);
    const devMap = {};
    s.devices.forEach((d) => { devMap[d.id] = d; });
    const byCell = {};
    Object.entries(s.matrix.layout).forEach(([k, v]) => { byCell[k] = v; });

    let html = '';
    for (let r = 0; r < s.matrix.rows; r++) {
      for (let c = 0; c < s.matrix.cols; c++) {
        const key = `${r}-${c}`;
        const dev = byCell[key];
        const d = dev ? devMap[dev] : null;
        const cls = ['cell'];
        if (dev) {
          cls.push('filled');
          cls.push(d && d.online ? 'online' : 'offline');
        }
        if (S.selCell && S.selCell.r === r && S.selCell.c === c) cls.push('selected');
        const draggable = dev ? 'draggable="true"' : '';
        html += `<div class="${cls.join(' ')}" data-r="${r}" data-c="${c}" ${draggable}>
          <span class="idx">${r + 1}-${c + 1}</span>
          ${dev ? `<span class="dev">${escapeHtml(dev)}</span><span class="pos">${d ? (d.online ? (d.name !== dev ? escapeHtml(d.name) : '在线') : '离线') : '未接入'}</span>` : ''}
        </div>`;
      }
    }
    grid.innerHTML = html;
    bindMatrixEvents();

    const bound = Object.keys(s.matrix.layout).length;
    $('matrix-stat').textContent = `${bound} / ${s.matrix.rows * s.matrix.cols} 格已绑定 · ${s.matrix.rows} 行 × ${s.matrix.cols} 列`;
    if (document.activeElement !== $('m-rows')) $('m-rows').value = s.matrix.rows;
    if (document.activeElement !== $('m-cols')) $('m-cols').value = s.matrix.cols;
  }

  function deviceAt(r, c) {
    const s = S.state;
    if (!s) return null;
    return s.matrix.layout[`${r}-${c}`] || null;
  }

  function bindMatrixEvents() {
    const grid = $('matrix-grid');
    grid.querySelectorAll('.cell').forEach((cell) => {
      const r = +cell.dataset.r;
      const c = +cell.dataset.c;

      cell.addEventListener('click', () => onCellClick(r, c));

      if (cell.getAttribute('draggable') === 'true') {
        cell.addEventListener('dragstart', (e) => {
          e.dataTransfer.setData('text/plain', `cell:${r}-${c}`);
          e.dataTransfer.effectAllowed = 'move';
        });
      }

      cell.addEventListener('dragover', (e) => {
        e.preventDefault();
        cell.classList.add('drop-target');
        e.dataTransfer.dropEffect = 'move';
      });
      cell.addEventListener('dragleave', () => cell.classList.remove('drop-target'));
      cell.addEventListener('drop', (e) => {
        e.preventDefault();
        cell.classList.remove('drop-target');
        const data = e.dataTransfer.getData('text/plain') || '';
        if (data.startsWith('device:')) {
          const dev = data.slice(7);
          cmd('matrix.bind', { deviceId: dev, row: r, col: c }).catch((err) => toast(err.message, true));
        } else if (data.startsWith('cell:')) {
          const [sr, sc] = data.slice(5).split('-').map(Number);
          if (sr === r && sc === c) return;
          const a = deviceAt(sr, sc);
          const b = deviceAt(r, c);
          if (a && b) cmd('matrix.swap', { a, b }).catch((err) => toast(err.message, true));
          else if (a) cmd('matrix.bind', { deviceId: a, row: r, col: c }).catch((err) => toast(err.message, true));
        }
      });
    });
  }

  function onCellClick(r, c) {
    const dev = deviceAt(r, c);
    const already = S.selCell && S.selCell.r === r && S.selCell.c === c;

    // 已有选中设备 → 绑到这一格
    if (S.selDevice && !already) {
      cmd('matrix.bind', { deviceId: S.selDevice, row: r, col: c })
        .then(() => { S.selDevice = null; S.selCell = null; S.prev.matrix = ''; })
        .catch((err) => toast(err.message, true));
      return;
    }
    // 选中格子 A 后再点格子 B：有设备就移动/交换
    if (S.selCell && !already) {
      const a = deviceAt(S.selCell.r, S.selCell.c);
      const b = dev;
      if (a && b) {
        cmd('matrix.swap', { a, b }).catch((err) => toast(err.message, true));
        S.selCell = { r, c };
        S.prev.matrix = '';
        return;
      }
      if (a && !b) {
        cmd('matrix.bind', { deviceId: a, row: r, col: c })
          .then(() => { S.selCell = null; S.prev.matrix = ''; })
          .catch((err) => toast(err.message, true));
        return;
      }
    }
    S.selCell = already ? null : { r, c };
    S.selDevice = dev || null;
    S.prev.matrix = '';
    renderMatrix(S.state);
    updateHint();
  }

  function updateHint() {
    const h = $('matrix-hint');
    if (S.selDevice && S.selCell) h.textContent = `已选 ${S.selDevice} → 点任意格子放置`;
    else if (S.selDevice) h.textContent = `已选 ${S.selDevice} → 点格子绑定`;
    else if (S.selCell) h.textContent = `已选格子 ${S.selCell.r + 1}-${S.selCell.c + 1} → 点设备绑定`;
    else h.textContent = '拖动格子可互换位置；先点格子再点设备也能绑定';
  }

  /* ---------- 设备列表 ---------- */
  function renderDevices(s) {
    const sig = JSON.stringify(s.devices.map((d) => [d.id, d.online, d.name, d.position, d.brightness, d.clockReady]));
    if (S.prev.devices === sig) { updateDeviceStats(s); return; }
    S.prev.devices = sig;

    const ul = $('device-list');
    if (!s.devices.length) {
      ul.innerHTML = `<li class="empty-tip">还没有手机接入。打开 App 填上面显示的 IP 与端口，连上后会出现在这里。</li>`;
      return;
    }
    const sorted = [...s.devices].sort((a, b) => {
      if (a.online !== b.online) return a.online ? -1 : 1;
      return a.id.localeCompare(b.id);
    });
    ul.innerHTML = sorted.map((d) => {
      const unbound = !d.position;
      const pos = unbound ? '未上矩阵' : `${d.position[0] + 1}-${d.position[1] + 1}`;
      const bright = d.brightness ? `<span class="tag ok">亮度分级</span>` : `<span class="tag warn">仅开关</span>`;
      const cls = ['dev-item'];
      cls.push(d.online ? 'is-online' : 'is-offline');
      if (S.selDevice === d.id) cls.push('is-selected');
      return `<li class="${cls.join(' ')}" draggable="true" data-dev="${escapeHtml(d.id)}">
        <div class="dev-main">
          <div class="dev-name"><i class="online-dot ${d.online ? 'on' : ''}"></i>
            <span class="dev-id">${escapeHtml(d.id)}</span>
            <span style="color:var(--muted);font-weight:500;font-size:11.5px">${escapeHtml(d.name)}</span>
          </div>
          <div class="dev-sub">
            <span class="${unbound ? 'tag warn' : 'tag'}">${pos}</span>
            ${bright}
            <span class="tag" data-stat="sync">--</span>
            <span class="tag" data-stat="err">误差 --</span>
            <span class="tag" data-stat="fired">已闪 0</span>
          </div>
        </div>
        <div class="dev-actions">
          <button class="btn btn-ghost btn-sm" data-act="test" ${d.online ? '' : 'disabled'}>测试</button>
          <button class="btn btn-ghost btn-sm" data-act="unbind" ${d.position ? '' : 'disabled'}>解绑</button>
        </div>
      </li>`;
    }).join('');

    ul.querySelectorAll('.dev-item').forEach((li) => {
      const dev = li.dataset.dev;
      li.addEventListener('click', (e) => {
        if (e.target.closest('button')) return;
        onDeviceClick(dev);
      });
      li.addEventListener('dragstart', (e) => {
        e.dataTransfer.setData('text/plain', `device:${dev}`);
        e.dataTransfer.effectAllowed = 'move';
      });
      li.querySelectorAll('button').forEach((btn) => {
        btn.addEventListener('click', (e) => {
          e.stopPropagation();
          const act = btn.dataset.act;
          if (act === 'test') {
            cmd('device.test', { deviceId: dev })
              .then(() => toast(`已让 ${dev} 闪一次`))
              .catch((err) => toast(err.message, true));
          } else if (act === 'unbind') {
            cmd('matrix.unbind', { deviceId: dev })
              .then(() => toast(`${dev} 已解绑`))
              .catch((err) => toast(err.message, true));
          }
        });
      });
    });
    updateDeviceStats(s);
  }

  function updateDeviceStats(s) {
    const ul = $('device-list');
    s.devices.forEach((d) => {
      const li = ul.querySelector(`.dev-item[data-dev="${CSS.escape(d.id)}"]`);
      if (!li) return;
      const sync = li.querySelector('[data-stat="sync"]');
      if (sync) {
        if (!d.online) { sync.textContent = '离线'; sync.className = 'tag'; }
        else if (d.clockReady) { sync.textContent = `RTT ${d.rtt != null ? Math.round(d.rtt) : '--'} ms`; sync.className = 'tag sync'; }
        else { sync.textContent = '校时中'; sync.className = 'tag warn'; }
      }
      const err = li.querySelector('[data-stat="err"]');
      if (err) {
        err.textContent = d.avgErrorMs != null && d.online ? `误差 ${Math.round(d.avgErrorMs)} ms` : '误差 --';
      }
      const fired = li.querySelector('[data-stat="fired"]');
      if (fired) fired.textContent = `已闪 ${d.online ? d.fired : 0}`;
    });
  }

  function onDeviceClick(dev) {
    const s = S.state;
    if (S.selCell) {
      cmd('matrix.bind', { deviceId: dev, row: S.selCell.r, col: S.selCell.c })
        .then(() => { S.selCell = null; S.selDevice = null; S.prev.matrix = ''; })
        .catch((err) => toast(err.message, true));
      return;
    }
    S.selDevice = S.selDevice === dev ? null : dev;
    S.prev.devices = '';
    renderDevices(s);
    updateHint();
  }

  /* ---------- 预设 ---------- */
  function renderPresets(s) {
    const sig = JSON.stringify(s.presets);
    if (S.prev.presets === sig) return;
    S.prev.presets = sig;
    const ul = $('preset-list');
    if (!s.presets.length) {
      ul.innerHTML = `<li class="empty-tip">还没有预设。调好整套配置后保存，演出时可一键切换。</li>`;
      return;
    }
    const list = [...s.presets].sort((a, b) => b.savedAt - a.savedAt);
    ul.innerHTML = list.map((p) => {
      const d = new Date(p.savedAt);
      const time = `${d.getMonth() + 1}/${d.getDate()} ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
      return `<li class="preset-item">
        <div>
          <div class="preset-name">${escapeHtml(p.name)}</div>
          <div class="preset-meta">保存于 ${time}</div>
        </div>
        <div class="dev-actions">
          <button class="btn btn-ghost btn-sm" data-act="load">加载</button>
          <button class="btn btn-ghost btn-sm" data-act="del">删除</button>
        </div>
      </li>`;
    }).join('');

    ul.querySelectorAll('.preset-item').forEach((li) => {
      const name = li.querySelector('.preset-name').textContent;
      li.querySelector('[data-act="load"]').addEventListener('click', () => {
        cmd('preset.load', { name }).then(() => toast(`已加载「${name}」`)).catch((err) => toast(err.message, true));
      });
      li.querySelector('[data-act="del"]').addEventListener('click', () => {
        if (!confirm(`删除预设「${name}」？`)) return;
        cmd('preset.delete', { name }).then(() => toast('已删除')).catch((err) => toast(err.message, true));
      });
    });
  }

  /* ---------- 节拍 / 闪光 ---------- */
  function setRangeFill(el) {
    // 少量浏览器不支持 range 的进度填充，这里不额外处理，保留原生
    return el;
  }

  function renderControls(s) {
    const t = s.tempo;
    const f = s.flash;
    setValue('bpm-value', fmtBpm(t.bpm), true);
    if (document.activeElement !== $('bpm-input')) $('bpm-input').value = fmtBpm(t.bpm);
    if (document.activeElement !== $('beats-per-bar')) $('beats-per-bar').value = String(t.beatsPerBar);
    if (document.activeElement !== $('offset')) $('offset').value = t.offsetMs;
    $('offset-val').textContent = `${t.offsetMs > 0 ? '+' : ''}${t.offsetMs} ms`;

    if (document.activeElement !== $('duration')) $('duration').value = f.durationMs;
    $('dur-val').textContent = `${f.durationMs} ms`;
    if (document.activeElement !== $('level')) $('level').value = f.level;
    $('level-val').textContent = `${f.level} %`;

    $('db-enabled').checked = !!f.downbeat.enabled;
    $('db-fields').classList.toggle('is-off', !f.downbeat.enabled);
    if (document.activeElement !== $('db-level')) $('db-level').value = f.downbeat.level;
    $('db-level-val').textContent = `${f.downbeat.level} %`;
    if (document.activeElement !== $('db-dur')) $('db-dur').value = f.downbeat.durationMs;
    $('db-dur-val').textContent = `${f.downbeat.durationMs} ms`;
    $('preview').checked = !!f.preview;

    const black = s.screen === 'black';
    const screenBtn = $('btn-screen');
    if (screenBtn) {
      screenBtn.textContent = black ? '唤醒全部屏幕' : '全部熄屏（防烧屏）';
      screenBtn.classList.toggle('is-on', black);
    }

    const brightCount = s.devices.filter((d) => d.online && d.brightness).length;
    const online = s.devices.filter((d) => d.online).length;
    $('bright-hint').textContent = `亮度分级 ${brightCount}/${online} 台，其余为开关模式`;

    S.prev.beatsPerBar = t.beatsPerBar;
  }

  function setValue(id, text, isHtml) {
    const el = $(id);
    if (!el) return;
    if (isHtml) { if (el.textContent !== String(text)) el.textContent = String(text); }
    else if (el.value !== String(text)) el.value = String(text);
  }

  /* ---------- 效果 ---------- */
  function renderEffects(s) {
    const et = s.effect.type;
    if (S.effectType !== et) {
      S.effectType = et;
      $('effect-tabs').innerHTML = s.effects.map((e) =>
        `<button class="effect-tab ${e.id === et ? 'is-active' : ''}" data-id="${e.id}">${e.name}</button>`
      ).join('');
      $('effect-tabs').querySelectorAll('.effect-tab').forEach((btn) => {
        btn.addEventListener('click', () => {
          cmd('effect.set', { type: btn.dataset.id }).catch((err) => toast(err.message, true));
        });
      });
      renderParams(true);
    } else {
      renderParams(false);
    }

    const cur = s.effects.find((e) => e.id === et);
    if (cur) $('effect-desc').textContent = cur.desc;
  }

  function renderParams(rebuild) {
    const s = S.state;
    if (!s) return;
    const cur = s.effects.find((e) => e.id === s.effect.type);
    if (!cur) return;
    const box = $('effect-params');
    const vals = s.effect.params || {};

    if (rebuild) {
      box.innerHTML = cur.params.map((p) => {
        if (p.type === 'range') {
          const v = vals[p.key] ?? p.default;
          return `<div class="param">
            <div class="param-head"><span>${p.label}</span><em data-val="${p.key}">${fmtParam(v, p.unit)}</em></div>
            <input type="range" data-key="${p.key}" min="${p.min}" max="${p.max}" step="${p.step}" value="${v}" />
            ${p.hint ? `<small>${p.hint}</small>` : ''}
          </div>`;
        }
        const v = vals[p.key] ?? p.default;
        return `<div class="param">
          <div class="param-head"><span>${p.label}</span></div>
          <select data-key="${p.key}">
            ${p.options.map((o) => `<option value="${o.value}" ${o.value === v ? 'selected' : ''}>${o.label}</option>`).join('')}
          </select>
          ${p.hint ? `<small>${p.hint}</small>` : ''}
        </div>`;
      }).join('');

      box.querySelectorAll('input[type="range"]').forEach((el) => {
        const key = el.dataset.key;
        const p = cur.params.find((x) => x.key === key);
        el.addEventListener('input', () => {
          const em = box.querySelector(`em[data-val="${key}"]`);
          if (em) em.textContent = fmtParam(el.value, p.unit);
          queueParam(key, Number(el.value));
        });
      });
      box.querySelectorAll('select').forEach((el) => {
        el.addEventListener('change', () => queueParam(el.dataset.key, el.value));
      });
      return;
    }

    // 只同步数值，不重建 DOM（避免打断拖动）
    cur.params.forEach((p) => {
      const v = vals[p.key] ?? p.default;
      if (p.type === 'range') {
        const el = box.querySelector(`input[data-key="${p.key}"]`);
        if (el && document.activeElement !== el) el.value = v;
        const em = box.querySelector(`em[data-val="${p.key}"]`);
        if (em) em.textContent = fmtParam(v, p.unit);
      } else {
        const el = box.querySelector(`select[data-key="${p.key}"]`);
        if (el && document.activeElement !== el) el.value = v;
      }
    });
  }

  function fmtParam(v, unit) {
    const n = Number(v);
    const s = Number.isInteger(n) ? String(n) : n.toFixed(2).replace(/0$/, '');
    return unit ? `${s} ${unit}` : s;
  }

  function queueParam(key, value) {
    clearTimeout(S.paramTimer);
    S.paramTimer = setTimeout(() => {
      cmd('effect.set', { params: { [key]: value } }).catch((err) => toast(err.message, true));
    }, 110);
  }

  /* ---------- 检查清单 ---------- */
  function renderChecklist(s) {
    const online = s.devices.filter((d) => d.online);
    const bound = Object.keys(s.matrix.layout).length;
    const clockOk = online.filter((d) => d.clockReady).length;
    const bright = online.filter((d) => d.brightness).length;
    const items = [
      { ok: S.ws && S.ws.readyState === 1, text: '主控已连接服务端' },
      { ok: online.length > 0, text: `手机在线 ${online.length} 台`, warn: online.length === 0 },
      { ok: bound >= online.length && online.length > 0, warn: bound < online.length,
        text: `矩阵已绑定 ${bound} 格，在线 ${online.length} 台${bound < online.length ? '（没上矩阵的不会亮）' : ''}` },
      { ok: clockOk === online.length && online.length > 0, warn: clockOk < online.length, text: `时钟校准完成 ${clockOk}/${online.length}` },
      { ok: true, text: `亮度分级设备 ${bright}/${online.length}（不足为开关模式）` },
      { ok: !s.flash.preview, warn: s.flash.preview, text: s.flash.preview ? '预演模式开启：灯不会亮' : '预演模式关闭：会真实闪光' },
    ];
    $('checklist').innerHTML = items.map((it) => {
      const cls = it.ok ? 'ok' : (it.warn ? 'warn' : '');
      return `<li class="${cls}"><i></i><span>${it.text}</span></li>`;
    }).join('');
  }

  /* ---------------- 节拍动画 ---------------- */
  let raf = 0;
  function beatLoop() {
    raf = requestAnimationFrame(beatLoop);
    const s = S.state;
    if (!s) return;
    const tr = s.transport || {};
    if (tr.mode === 'frame') {          // 帧序列模式：进度条由 frames.js 自己画
      $('beat-fill').style.width = '0%';
      $('beat-tag').textContent = '帧序列模式';
      Array.from($('beat-dots').children).forEach((d) => { d.className = ''; });
      return;
    }
    const period = 60000 / (s.tempo.bpm || 120);
    const dots = $('beat-dots');
    const need = s.tempo.beatsPerBar;
    if (dots.children.length !== need) {
      dots.innerHTML = Array.from({ length: need }, () => '<i></i>').join('');
    }
    if (!tr.running) {
      $('beat-fill').style.width = '0%';
      $('beat-tag').textContent = '待开始';
      Array.from(dots.children).forEach((d) => d.className = '');
      return;
    }
    if (!S.clockReady) {
      $('beat-tag').textContent = '对时中';
      return;
    }
    const now = serverNow();
    const beats = (now - tr.cutover) / period;
    if (beats < 0) {
      $('beat-fill').style.width = '0%';
      $('beat-tag').textContent = `预备 ${Math.ceil(-beats)} 拍`;
      return;
    }
    const idx = Math.floor(beats);
    const phase = beats - idx;
    $('beat-fill').style.width = (phase * 100).toFixed(1) + '%';
    const inBar = ((idx % need) + need) % need;
    const bar = Math.floor(idx / need) + 1;
    $('beat-tag').textContent = `第 ${bar} 小节 · ${inBar + 1}`;
    Array.from(dots.children).forEach((d, i) => {
      d.className = i === inBar ? ('on' + (i === 0 ? ' downbeat' : '')) : '';
    });
    if (idx !== S.lastBeat) {
      S.lastBeat = idx;
    }
  }

  /* ---------------- 交互绑定 ---------------- */
  function bindUi() {
    // 矩阵尺寸
    $('btn-apply-size').addEventListener('click', () => {
      const rows = clamp(parseInt($('m-rows').value, 10) || 4, 1, 12);
      const cols = clamp(parseInt($('m-cols').value, 10) || 6, 1, 12);
      cmd('matrix.resize', { rows, cols }).catch((e) => toast(e.message, true));
    });

    $('btn-autofill').addEventListener('click', () => {
      cmd('matrix.autofill').then(() => toast('已按编号顺序填充空格')).catch((e) => toast(e.message, true));
    });
    $('btn-clear-matrix').addEventListener('click', () => {
      if (!confirm('清空矩阵里所有设备绑定？（设备本身不受影响）')) return;
      cmd('matrix.clear').then(() => toast('矩阵已清空')).catch((e) => toast(e.message, true));
    });

    // 节拍
    $('bpm-input').addEventListener('change', () => {
      const v = clamp(parseFloat($('bpm-input').value) || 120, 40, 240);
      cmd('tempo.set', { bpm: v }).catch((e) => toast(e.message, true));
    });
    $('bpm-minus').addEventListener('click', () => nudgeBpm(-1));
    $('bpm-plus').addEventListener('click', () => nudgeBpm(1));
    $('beats-per-bar').addEventListener('change', () => {
      cmd('tempo.set', { beatsPerBar: +$('beats-per-bar').value }).catch((e) => toast(e.message, true));
    });
    $('offset').addEventListener('input', () => {
      $('offset-val').textContent = `${$('offset').value > 0 ? '+' : ''}${$('offset').value} ms`;
      clearTimeout(bindUi._offT);
      bindUi._offT = setTimeout(() => {
        cmd('tempo.set', { offsetMs: +$('offset').value }).catch((e) => toast(e.message, true));
      }, 140);
    });

    $('btn-tap').addEventListener('click', tapTempo);

    // 闪光
    $('duration').addEventListener('input', () => {
      $('dur-val').textContent = `${$('duration').value} ms`;
    });
    $('duration').addEventListener('change', () => {
      cmd('flash.set', { durationMs: +$('duration').value }).catch((e) => toast(e.message, true));
    });
    $('level').addEventListener('input', () => {
      $('level-val').textContent = `${$('level').value} %`;
    });
    $('level').addEventListener('change', () => {
      cmd('flash.set', { level: +$('level').value }).catch((e) => toast(e.message, true));
    });
    $('db-enabled').addEventListener('change', () => {
      cmd('flash.set', { downbeat: { enabled: $('db-enabled').checked } })
        .then(() => { $('db-fields').classList.toggle('is-off', !$('db-enabled').checked); })
        .catch((e) => toast(e.message, true));
    });
    $('db-level').addEventListener('input', () => { $('db-level-val').textContent = `${$('db-level').value} %`; });
    $('db-level').addEventListener('change', () => {
      cmd('flash.set', { downbeat: { level: +$('db-level').value } }).catch((e) => toast(e.message, true));
    });
    $('db-dur').addEventListener('input', () => { $('db-dur-val').textContent = `${$('db-dur').value} ms`; });
    $('db-dur').addEventListener('change', () => {
      cmd('flash.set', { downbeat: { durationMs: +$('db-dur').value } }).catch((e) => toast(e.message, true));
    });
    $('preview').addEventListener('change', () => {
      cmd('flash.set', { preview: $('preview').checked })
        .then(() => toast($('preview').checked ? '已进入预演模式（灯不亮）' : '已退出预演模式'))
        .catch((e) => toast(e.message, true));
    });

    // 全局控制
    $('btn-start').addEventListener('click', () => {
      cmd('transport.start').then(() => toast('开始下发节拍')).catch((e) => toast(e.message, true));
    });
    $('btn-stop').addEventListener('click', () => {
      cmd('transport.stop').then(() => toast('已停止')).catch((e) => toast(e.message, true));
    });
    $('btn-test-all').addEventListener('click', () => {
      const list = (S.state?.devices || []).filter((d) => d.online);
      if (!list.length) { toast('没有在线设备', true); return; }
      let i = 0;
      const tick = () => {
        if (i >= list.length) { toast(`已让 ${list.length} 台设备各闪一次`); return; }
        cmd('device.test', { deviceId: list[i].id }).catch(() => {});
        i += 1;
        setTimeout(tick, 260);
      };
      tick();
    });
    $('btn-panic').addEventListener('click', () => {
      cmd('panic').then(() => toast('已急停：全部闪光关闭')).catch((e) => toast(e.message, true));
    });

    // 熄屏防烧屏：只切屏幕状态，不动节拍和手电筒
    $('btn-screen').addEventListener('click', () => {
      const next = (S.state?.screen === 'black') ? 'awake' : 'black';
      cmd('screen.mode', { mode: next })
        .then(() => toast(next === 'black' ? '已让全部从机熄屏（手电筒照常）' : '已唤醒全部屏幕'))
        .catch((e) => toast(e.message, true));
    });

    // 预设
    $('btn-save-preset').addEventListener('click', () => {
      const name = ($('preset-name').value || '').trim();
      if (!name) { toast('先填预设名', true); return; }
      cmd('preset.save', { name })
        .then(() => { $('preset-name').value = ''; toast(`已保存「${name}」`); })
        .catch((e) => toast(e.message, true));
    });
    $('preset-name').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') $('btn-save-preset').click();
    });

    $('log-clear').addEventListener('click', () => {
      S.logs = [];
      $('log-list').innerHTML = '';
      $('log-panel').classList.remove('show');
    });

    // 空间：Tap Tempo；Ctrl+Space 急停
    document.addEventListener('keydown', (e) => {
      const tag = (e.target.tagName || '').toLowerCase();
      if (tag === 'input' || tag === 'select' || tag === 'textarea') return;
      if (e.code === 'Space' && !e.ctrlKey) {
        e.preventDefault();
        tapTempo();
      } else if (e.code === 'Space' && e.ctrlKey) {
        e.preventDefault();
        $('btn-panic').click();
      }
    });

    setInterval(ping, 5000);
  }

  function nudgeBpm(delta) {
    const cur = Number(S.state?.tempo?.bpm || 120);
    const v = clamp(Math.round(cur) + delta, 40, 240);
    cmd('tempo.set', { bpm: v }).catch((e) => toast(e.message, true));
  }

  function tapTempo() {
    const btn = $('btn-tap');
    btn.classList.add('is-hit');
    setTimeout(() => btn.classList.remove('is-hit'), 110);
    send({ type: 'tap' });
    log('Tap Tempo');
    // 服务端 2 拍后才给结果，这里先本地闪一下提示
  }

  /* ---------------- 手机配网二维码 ---------------- */
  let qrText = '';

  function setupUrl(s) {
    const ip = s && s.lanIp ? s.lanIp : (location.hostname || '127.0.0.1');
    const port = s && s.port ? s.port : (location.port || 8765);
    return `ledsync://${ip}:${port}`;
  }

  function drawQr(canvas, text) {
    if (!canvas || typeof qrcode !== 'function') return;
    const qr = qrcode(0, 'M');            // 0 = 自动选版本，M 级容错足够扫
    qr.addData(text);
    qr.make();
    const n = qr.getModuleCount();
    const quiet = 2;                       // 静默区（再靠 CSS 的白底补足）
    const px = Math.max(1, Math.floor(canvas.width / (n + quiet * 2)));
    const size = px * (n + quiet * 2);
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = '#fff';
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    const ox = Math.floor((canvas.width - size) / 2) + px * quiet;
    const oy = Math.floor((canvas.height - size) / 2) + px * quiet;
    ctx.fillStyle = '#000';
    for (let r = 0; r < n; r++) {
      for (let c = 0; c < n; c++) {
        if (qr.isDark(r, c)) ctx.fillRect(ox + c * px, oy + r * px, px, px);
      }
    }
  }

  function renderSetup(s) {
    if (!s) return;
    const text = setupUrl(s);
    $('setup-addr').textContent = `${s.lanIp}:${s.port}`;
    if (text === qrText) return;           // 同一地址不重复重绘
    qrText = text;
    drawQr($('qr-canvas'), text);
    if ($('qr-overlay').classList.contains('show')) drawQr($('qr-big'), text);
    $('qr-big-addr').textContent = `${s.lanIp}:${s.port}`;
  }

  function bindSetup() {
    const overlay = $('qr-overlay');
    $('btn-qr-big').addEventListener('click', () => {
      drawQr($('qr-big'), qrText || setupUrl(S.state));
      overlay.classList.add('show');
    });
    overlay.addEventListener('click', () => overlay.classList.remove('show'));
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') overlay.classList.remove('show');
    });
    if (S.state) renderSetup(S.state);
  }

  /* ---------------- 平板/第二块屏打开主控 ---------------- */
  function panelUrl(s) {
    const ip = s && s.lanIp ? s.lanIp : (location.hostname || '127.0.0.1');
    const port = s && s.port ? s.port : (location.port || 8765);
    return `http://${ip}:${port}/`;
  }

  function bindTablet() {
    const overlay = $('tablet-overlay');
    $('btn-tablet').addEventListener('click', () => {
      const url = panelUrl(S.state);
      drawQr($('qr-tablet'), url);
      $('tablet-url').textContent = url;
      overlay.classList.add('show');
    });
    overlay.addEventListener('click', () => overlay.classList.remove('show'));
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') overlay.classList.remove('show');
    });
  }

  /* ---------------- 窄屏粘底快捷条 ---------------- */
  function bindQuickbar() {
    $('qb-start').addEventListener('click', () => $('btn-start').click());
    $('qb-stop').addEventListener('click', () => $('btn-stop').click());
    $('qb-panic').addEventListener('click', () => $('btn-panic').click());
  }

  /* ---------------- 启动 ---------------- */
  function boot() {
    bindUi();
    bindSetup();
    bindTablet();
    bindQuickbar();
    bindMode();
    connect();
    beatLoop();
    log('主控面板已就绪');
  }

  // 给 frames.js 用的桥：面板内部状态与指令下发统一从这里走
  window.LED = {
    cmd,
    send,
    toast,
    log,
    escapeHtml,
    serverNow,
    get state() { return S.state; },
  };

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
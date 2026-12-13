/* ============================================================
   帧序列编辑器（手绘帧 + 过渡时长）
   - 纯原生，无框架无 CDN
   - 只负责「画帧 / 排段 / 发指令」，插值与下发全在服务端
   - 与 app.js 的桥：window.LED（cmd / toast / state / serverNow）
   ============================================================ */
(() => {
  'use strict';

  const $ = (id) => document.getElementById(id);
  const LED = () => window.LED || {};
  const esc = (s) => String(s == null ? '' : s)
    .replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

  const ROWS = 6;
  const COLS = 5;
  const CELLS = ROWS * COLS;

  const E = {
    cells: new Array(CELLS).fill(0),   // 正在编辑的这一帧
    frameId: '',                       // 空 = 新帧，保存后由服务端回填
    frameName: '',
    brush: 100,
    painting: false,
    steps: [],                         // 本地序列：[{frame, ms}]
    seqId: '',
    seqName: '',
    selStep: -1,
    sig: {},                           // 渲染签名，避免整块重建
    dragFrom: -1,
  };

  const cmd = (a, p) => LED().cmd(a, p || {});
  const toast = (m, e) => (LED().toast ? LED().toast(m, e) : null);
  const frames = () => ((LED().state || {}).frames || []);

  /* ---------------- 小工具 ---------------- */
  function alpha(v) {
    return 0.05 + 0.95 * (Math.max(0, Math.min(100, v)) / 100);
  }

  function miniHtml(cells) {
    const c = Array.isArray(cells) ? cells : [];
    let html = '<span class="mini">';
    for (let i = 0; i < CELLS; i++) {
      const v = c[i] || 0;
      html += `<i style="background:rgba(56,245,176,${alpha(v).toFixed(2)})"></i>`;
    }
    return html + '</span>';
  }

  function frameOf(id) {
    return frames().find((f) => f.id === id) || null;
  }

  function totalMs() {
    return E.steps.reduce((s, x) => s + Math.max(0, Number(x.ms) || 0), 0);
  }

  function secs(ms) {
    return (ms / 1000).toFixed(ms % 1000 ? 1 : 0) + 's';
  }

  /* ---------------- 静态骨架 ---------------- */
  function buildStatic() {
    $('pack-bar').innerHTML = `
      <label class="mini-field wide"><span>图案包</span>
        <select id="pack-select"></select>
      </label>
      <input id="pack-name" class="txt" maxlength="30" placeholder="图案包名" />
      <button class="btn btn-ghost btn-sm" id="btn-pack-new">新建包</button>
      <button class="btn btn-ghost btn-sm" id="btn-pack-rename">改名</button>
      <button class="btn btn-ghost btn-sm" id="btn-pack-del">删包</button>`;

    $('brush').innerHTML = `
      <span class="brush-label">亮度笔刷</span>
      <input id="brush-level" type="range" min="0" max="100" step="5" value="100" />
      <b id="brush-val">100</b>
      <div class="chips" id="brush-chips">
        <button class="chip" data-v="0">0</button>
        <button class="chip" data-v="25">25</button>
        <button class="chip" data-v="50">50</button>
        <button class="chip" data-v="75">75</button>
        <button class="chip" data-v="100">100</button>
      </div>
      <button class="btn btn-ghost btn-sm" id="btn-fill">全亮</button>
      <button class="btn btn-ghost btn-sm" id="btn-clear">清空</button>`;

    $('frame-name-row').innerHTML = `
      <input id="f-name" class="txt" maxlength="16" placeholder="帧名，例如：数字1 / 心形" />
      <button class="btn btn-primary btn-sm" id="btn-f-save">保存为帧</button>
      <button class="btn btn-ghost btn-sm" id="btn-f-new">新建帧</button>
      <button class="btn btn-ghost btn-sm" id="btn-f-del">删除帧</button>`;

    $('seq-bar').innerHTML = `
      <input id="seq-name" class="txt" maxlength="24" placeholder="剧本名，例如：倒计时 3-2-1" />
      <select id="seq-saved"></select>
      <button class="btn btn-primary btn-sm" id="btn-seq-save">保存剧本</button>
      <button class="btn btn-ghost btn-sm" id="btn-seq-load">载入</button>
      <button class="btn btn-ghost btn-sm" id="btn-seq-del">删除剧本</button>`;

    $('seq-steps').innerHTML = `
      <div class="seq-add">
        <select id="seq-add-frame"></select>
        <label class="mini-field"><span>过渡</span>
          <input id="seq-add-ms" type="number" min="0" max="600000" step="50" value="800" />
        </label>
        <span class="unit">ms</span>
        <button class="btn btn-ghost btn-sm" id="btn-seq-add">＋ 添加段</button>
        <button class="btn btn-ghost btn-sm" id="btn-seq-hold">＋ 停留段</button>
        <span class="hint" id="seq-stat">0 段 / 0s</span>
      </div>
      <div class="step-list" id="step-list"></div>`;

    $('seq-play').innerHTML = `
      <button class="btn btn-primary" id="btn-seq-play">播放</button>
      <button class="btn btn-ghost" id="btn-seq-pause">暂停</button>
      <button class="btn btn-danger" id="btn-seq-stop">停止</button>
      <button class="btn btn-ghost" id="btn-seq-replay">重播</button>
      <div class="prog"><i id="seq-fill"></i></div>
      <span class="seq-time" id="seq-time">--</span>`;
  }

  /* ---------------- 网格 ---------------- */
  function paint(i) {
    if (i < 0 || i >= CELLS) return;
    E.cells[i] = E.brush;
    const cell = $('frame-grid').children[i];
    if (!cell) return;
    cell.style.background = `rgba(56,245,176,${alpha(E.brush).toFixed(2)})`;
    const tag = cell.firstElementChild;
    if (tag) tag.textContent = E.brush ? E.brush : '';
  }

  function renderGrid() {
    const grid = $('frame-grid');
    grid.style.setProperty('--cols', COLS);
    let html = '';
    for (let i = 0; i < CELLS; i++) {
      html += `<div class="fcell" data-i="${i}"><span>${E.cells[i] || ''}</span></div>`;
    }
    grid.innerHTML = html;
    Array.from(grid.children).forEach((cell, i) => {
      cell.style.background = `rgba(56,245,176,${alpha(E.cells[i] || 0).toFixed(2)})`;
    });
  }

  function bindGrid() {
    const grid = $('frame-grid');
    grid.addEventListener('pointerdown', (ev) => {
      const cell = ev.target.closest('.fcell');
      if (!cell) return;
      ev.preventDefault();
      E.painting = true;
      E.dragFrom = +cell.dataset.i;
      paint(E.dragFrom);
    });
    grid.addEventListener('pointerenter', (ev) => {
      if (!E.painting) return;
      const cell = ev.target.closest('.fcell');
      if (cell) paint(+cell.dataset.i);
    }, true);
    window.addEventListener('pointerup', () => { E.painting = false; });
    window.addEventListener('pointercancel', () => { E.painting = false; });
  }

  /* ---------------- 图案包 ---------------- */
  function renderPacks(s) {
    const list = s.framePacks || [];
    const sig = JSON.stringify([list, s.currentPack]);
    if (E.sig.packs !== sig) {
      E.sig.packs = sig;
      const sel = $('pack-select');
      sel.innerHTML = list.length
        ? list.map((p) => `<option value="${esc(p.id)}">${esc(p.name)}（${p.frames} 帧）</option>`).join('')
        : '<option value="">（还没有图案包）</option>';
      sel.value = s.currentPack || (list[0] && list[0].id) || '';
      const cur = list.find((p) => p.id === s.currentPack);
      if (cur && document.activeElement !== $('pack-name')) $('pack-name').value = cur.name;
    }
  }

  function renderFrameList(s) {
    const fs = s.frames || [];
    const sig = JSON.stringify(fs.map((f) => [f.id, f.name, f.cells]));
    if (E.sig.frames === sig) return;
    E.sig.frames = sig;
    const box = $('frame-list');
    if (!fs.length) {
      box.innerHTML = '<p class="empty">这个图案包里还没有帧，画好点「保存为帧」。</p>';
    } else {
      box.innerHTML = fs.map((f) => `
        <button class="fchip${f.id === E.frameId ? ' is-on' : ''}" data-id="${esc(f.id)}" title="${esc(f.name)}">
          ${miniHtml(f.cells)}<b>${esc(f.name)}</b>
        </button>`).join('');
      Array.from(box.querySelectorAll('.fchip')).forEach((b) => {
        b.addEventListener('click', () => loadFrame(b.dataset.id));
      });
    }
    // 添加段用的帧下拉
    const sel = $('seq-add-frame');
    const keep = sel.value;
    sel.innerHTML = fs.map((f) => `<option value="${esc(f.id)}">${esc(f.name)}</option>`).join('');
    if (keep && fs.some((f) => f.id === keep)) sel.value = keep;
  }

  function loadFrame(id) {
    const f = frameOf(id);
    if (!f) return;
    E.frameId = f.id;
    E.frameName = f.name;
    E.cells = (f.cells || []).slice(0, CELLS);
    while (E.cells.length < CELLS) E.cells.push(0);
    $('f-name').value = f.name;
    renderGrid();
    Array.from(document.querySelectorAll('.fchip')).forEach((b) => {
      b.classList.toggle('is-on', b.dataset.id === f.id);
    });
  }

  /* ---------------- 序列 ---------------- */
  function renderSavedList(s) {
    const list = s.sequences || [];
    const sig = JSON.stringify(list);
    if (E.sig.seqs === sig) return;
    E.sig.seqs = sig;
    const sel = $('seq-saved');
    const keep = E.seqId || sel.value;
    sel.innerHTML = list.length
      ? list.map((q) => `<option value="${esc(q.id)}">${esc(q.name)}（${q.steps} 段 / ${secs(q.totalMs)}）</option>`).join('')
      : '<option value="">（还没有保存的剧本）</option>';
    if (keep && list.some((q) => q.id === keep)) sel.value = keep;
  }

  function renderSteps() {
    const box = $('step-list');
    if (!E.steps.length) {
      box.innerHTML = '<p class="empty">还没有段。选一帧、填过渡毫秒，点「添加段」。</p>';
    } else {
      box.innerHTML = E.steps.map((st, i) => {
        const f = frameOf(st.frame);
        return `<div class="step-row${i === E.selStep ? ' is-on' : ''}" data-i="${i}">
          <i class="idx">${i + 1}</i>
          ${miniHtml(f ? f.cells : [])}
          <b class="nm">${esc(f ? f.name : '（帧已删除）')}</b>
          <input class="ms" type="number" min="0" max="600000" step="50" value="${Math.max(0, Number(st.ms) || 0)}" />
          <span class="unit">ms</span>
          <button class="ico" data-op="up" title="上移">↑</button>
          <button class="ico" data-op="down" title="下移">↓</button>
          <button class="ico" data-op="dup" title="复制">⧉</button>
          <button class="ico danger" data-op="del" title="删除">✕</button>
        </div>`;
      }).join('');
    }
    $('seq-stat').textContent = `${E.steps.length} 段 / ${secs(totalMs())}`;
  }

  function bindSteps() {
    const box = $('step-list');
    box.addEventListener('click', (ev) => {
      const row = ev.target.closest('.step-row');
      if (!row) return;
      const i = +row.dataset.i;
      const op = ev.target.dataset && ev.target.dataset.op;
      if (!op) { E.selStep = i; renderSteps(); return; }
      if (op === 'up' && i > 0) {
        [E.steps[i - 1], E.steps[i]] = [E.steps[i], E.steps[i - 1]];
        E.selStep = i - 1;
      } else if (op === 'down' && i < E.steps.length - 1) {
        [E.steps[i + 1], E.steps[i]] = [E.steps[i], E.steps[i + 1]];
        E.selStep = i + 1;
      } else if (op === 'dup') {
        E.steps.splice(i + 1, 0, { ...E.steps[i] });
        E.selStep = i + 1;
      } else if (op === 'del') {
        E.steps.splice(i, 1);
        E.selStep = Math.min(i, E.steps.length - 1);
      }
      renderSteps();
    });
    box.addEventListener('input', (ev) => {
      if (!ev.target.classList.contains('ms')) return;
      const row = ev.target.closest('.step-row');
      const i = +row.dataset.i;
      const v = Math.max(0, Math.min(600000, Number(ev.target.value) || 0));
      E.steps[i].ms = v;
      $('seq-stat').textContent = `${E.steps.length} 段 / ${secs(totalMs())}`;
    });
  }

  function addStep(hold) {
    const fid = $('seq-add-frame').value;
    if (!fid) { toast('先保存至少一帧', true); return; }
    const ms = Math.max(0, Math.min(600000, Number($('seq-add-ms').value) || 0));
    const last = E.steps[E.steps.length - 1];
    E.steps.push({ frame: hold && last ? last.frame : fid, ms: hold ? (ms || 1000) : ms });
    E.selStep = E.steps.length - 1;
    renderSteps();
  }

  async function saveSeq() {
    const name = $('seq-name').value.trim();
    if (!E.steps.length) { toast('序列是空的，先加几段', true); return ''; }
    try {
      const res = await cmd('seq.save', { id: E.seqId, name, steps: E.steps });
      const id = (res && res.id) || E.seqId;
      if (id) { E.seqId = id; $('seq-saved').value = id; }
      E.seqName = name;
      toast('剧本已保存');
      return id;
    } catch (e) {
      toast(e.message, true);
      return '';
    }
  }

  async function loadSeq(id) {
    if (!id) return;
    try {
      const res = await cmd('seq.load', { id });
      const d = res || {};
      E.seqId = id;
      E.seqName = d.name || '';
      E.steps = (d.steps || []).map((st) => ({ frame: st.frame, ms: st.ms }));
      E.dirty = false;
      $('seq-name').value = E.seqName;
      $('seq-saved').value = id;
      renderSteps();
      return true;
    } catch (e) {
      toast(e.message, true);
      return false;
    }
  }

  async function play(replay) {
    let id = E.seqId;
    // 有未保存的改动就先落盘，保证服务端跑的和面板上看到的一致
    if (!id || E.dirty) id = await saveSeq();
    if (!id) return;
    try {
      await cmd(replay ? 'frame.replay' : 'frame.play', { id });
      toast(replay ? '从头重播' : '开始播放');
    } catch (e) {
      toast(e.message, true);
    }
  }

  function markDirty() { E.dirty = true; }

  /* ---------------- 播放进度 ---------------- */
  function tick() {
    requestAnimationFrame(tick);
    const s = LED().state;
    if (!s || s.mode !== 'frame') return;
    const tr = s.transport || {};
    const fill = $('seq-fill');
    const label = $('seq-time');
    if (!fill) return;
    if (!tr.running || tr.mode !== 'frame') {
      fill.style.width = '0%';
      label.textContent = '待播放';
      return;
    }
    const total = tr.totalMs || 0;
    const el = Math.max(0, Math.min(total, tr.elapsedMs || 0));
    fill.style.width = (total ? (el / total) * 100 : 0).toFixed(1) + '%';
    label.textContent = `${(el / 1000).toFixed(1)} / ${(total / 1000).toFixed(1)}s` +
      (tr.paused ? ' · 已暂停' : '');
  }

  /* ---------------- 渲染入口 ---------------- */
  function render(s) {
    if (!s || !$('btn-seq-play')) return;
    renderPacks(s);
    renderFrameList(s);
    renderSavedList(s);
    // 第一次拿到状态时：把第一帧、第一条剧本自动带进编辑器，省得面对空白
    const fs = s.frames || [];
    if (!E.booted && fs.length) {
      E.booted = true;
      loadFrame(fs[0].id);
      $('f-name').value = fs[0].name || '';
    }
    const seqs = s.sequences || [];
    if (!E.seqBooted && seqs.length) {
      E.seqBooted = true;
      loadSeq(seqs[0].id);
    }
    const tr = s.transport || {};
    const playing = tr.mode === 'frame' && tr.running;
    $('btn-seq-pause').textContent = tr.paused ? '继续' : '暂停';
    $('btn-seq-pause').disabled = !playing;
    $('btn-seq-stop').disabled = !playing;
    $('btn-seq-play').disabled = !!playing && !tr.paused;
    $('btn-seq-replay').disabled = !E.seqId;
    if (E.seqId && $('seq-saved').value !== E.seqId) $('seq-saved').value = E.seqId;
  }

  /* ---------------- 事件绑定 ---------------- */
  function bind() {
    // 笔刷
    const br = $('brush-level');
    br.addEventListener('input', () => {
      E.brush = +br.value;
      $('brush-val').textContent = br.value;
    });
    Array.from($('brush-chips').querySelectorAll('.chip')).forEach((b) => {
      b.addEventListener('click', () => {
        E.brush = +b.dataset.v;
        br.value = b.dataset.v;
        $('brush-val').textContent = b.dataset.v;
      });
    });
    $('btn-fill').addEventListener('click', () => {
      E.cells = new Array(CELLS).fill(E.brush);
      renderGrid();
    });
    $('btn-clear').addEventListener('click', () => {
      E.cells = new Array(CELLS).fill(0);
      renderGrid();
    });

    // 帧
    $('btn-f-save').addEventListener('click', async () => {
      const name = $('f-name').value.trim();
      try {
        const res = await cmd('frame.draw', { id: E.frameId, name, cells: E.cells });
        if (res && res.id) E.frameId = res.id;
        E.frameName = name || E.frameId;
        toast('帧已保存');
      } catch (e) { toast(e.message, true); }
    });
    $('btn-f-new').addEventListener('click', () => {
      E.frameId = '';
      E.frameName = '';
      E.cells = new Array(CELLS).fill(0);
      $('f-name').value = '';
      renderGrid();
      Array.from(document.querySelectorAll('.fchip')).forEach((b) => b.classList.remove('is-on'));
    });
    $('btn-f-del').addEventListener('click', async () => {
      if (!E.frameId) { toast('先选一帧', true); return; }
      if (!confirm('删除这一帧？用到它的段也会一起没了。')) return;
      try {
        await cmd('frame.delete', { id: E.frameId });
        E.steps = E.steps.filter((st) => st.frame !== E.frameId);
        renderSteps();
        $('btn-f-new').click();
        toast('帧已删除');
      } catch (e) { toast(e.message, true); }
    });

    // 图案包
    $('pack-select').addEventListener('change', async (ev) => {
      try {
        await cmd('pack.load', { id: ev.target.value });
        E.sig.frames = null;
        E.frameId = '';
        E.cells = new Array(CELLS).fill(0);
        $('f-name').value = '';
        renderGrid();
      } catch (e) { toast(e.message, true); }
    });
    $('btn-pack-new').addEventListener('click', async () => {
      const name = $('pack-name').value.trim() || '图案包';
      try {
        await cmd('pack.new', { name });
        E.sig.frames = null;
        E.sig.packs = null;
        toast('已新建图案包');
      } catch (e) { toast(e.message, true); }
    });
    $('btn-pack-rename').addEventListener('click', async () => {
      const name = $('pack-name').value.trim();
      const id = $('pack-select').value;
      if (!id) return;
      try {
        await cmd('pack.rename', { id, name });
        E.sig.packs = null;
        toast('已改名');
      } catch (e) { toast(e.message, true); }
    });
    $('btn-pack-del').addEventListener('click', async () => {
      const id = $('pack-select').value;
      if (!id) return;
      if (!confirm('删除整个图案包？里面的帧和引用它的剧本都会消失。')) return;
      try {
        await cmd('pack.delete', { id });
        E.sig.packs = null;
        E.sig.frames = null;
        E.sig.seqs = null;
        E.steps = [];
        E.seqId = '';
        renderSteps();
        toast('图案包已删除');
      } catch (e) { toast(e.message, true); }
    });

    // 序列
    $('seq-add-ms').addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter') addStep(false);
    });
    $('btn-seq-add').addEventListener('click', () => addStep(false));
    $('btn-seq-hold').addEventListener('click', () => addStep(true));
    $('btn-seq-save').addEventListener('click', () => saveSeq());
    $('seq-saved').addEventListener('change', async (ev) => {
      if (await loadSeq(ev.target.value)) toast('剧本已载入');
    });
    $('btn-seq-load').addEventListener('click', () => {
      const sel = $('seq-saved');
      if (sel.value) sel.dispatchEvent(new Event('change'));
    });
    $('btn-seq-del').addEventListener('click', async () => {
      const id = E.seqId || $('seq-saved').value;
      if (!id) return;
      if (!confirm('删除这个剧本？')) return;
      try {
        await cmd('seq.delete', { id });
        E.seqId = '';
        E.steps = [];
        E.seqName = '';
        $('seq-name').value = '';
        E.sig.seqs = null;
        renderSteps();
        toast('剧本已删除');
      } catch (e) { toast(e.message, true); }
    });
    $('seq-name').addEventListener('input', markDirty);
    $('step-list').addEventListener('change', markDirty);

    // 播放控制
    $('btn-seq-play').addEventListener('click', () => play(false));
    $('btn-seq-replay').addEventListener('click', () => play(true));
    $('btn-seq-pause').addEventListener('click', async () => {
      const tr = (LED().state || {}).transport || {};
      try {
        await cmd(tr.paused ? 'frame.resume' : 'frame.pause');
      } catch (e) { toast(e.message, true); }
    });
    $('btn-seq-stop').addEventListener('click', async () => {
      try {
        await cmd('frame.stop');
        toast('已停止');
      } catch (e) { toast(e.message, true); }
    });
  }

  function init() {
    if (!$('frame-card')) return;
    buildStatic();
    renderGrid();
    bindGrid();
    bindSteps();
    bind();
    renderSteps();
    requestAnimationFrame(tick);
    const s = LED().state;
    if (s) render(s);
  }

  window.Frames = { render };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
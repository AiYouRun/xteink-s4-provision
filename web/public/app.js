'use strict';

// 纯本地向导：始终连接本机后端。只有 file:// 直接打开（没起服务）才提示。
let offlineMode = location.protocol === 'file:';
let apiKeyDirty = false; // 用户重新编辑 Key 后，配置按钮从「已配置」回到「配置」
let keyConfirmed = false; // 「确认填写」：纯本地确认收到 Key，不碰设备；改动 Key 后重置

const $ = (id) => document.getElementById(id);
const setPill = (id, text, cls = '') => {
  const el = $(id); if (!el) return;
  el.textContent = text; el.className = 'pill ' + cls;
};
const setTop = (id, text, cls = '') => {
  const el = $(id); if (!el) return;
  const b = el.querySelector('b'); if (b) b.textContent = text;
  el.className = 'status-item' + (cls ? ' ' + cls : '');
};
const fmtSize = (b) => {
  if (!b || b < 0) return '—';
  return b >= 1048576 ? (b / 1048576).toFixed(1) + ' MB' : (b / 1024).toFixed(0) + ' KB';
};
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
function renderLog(el, log, emptyText) {
  if (!el) return;
  if (log && log.length) {
    el.innerHTML = log.map((l) => `<span style="color:#9ca3af">${l.t}</span> <span class="${l.level || ''}">${esc(l.text)}</span>`).join('\n');
    el.scrollTop = el.scrollHeight;
  } else if (emptyText) {
    el.textContent = emptyText;
  }
}

// ---------- 引导展示模式 ----------
function applyStaticMode(cloud = false) {
  offlineMode = true;
  hideCelebration();
  $('badgeMode').textContent = '未连接服务';
  $('badgeMode').classList.add('static');
  $('offlineNotice').innerHTML = '<strong>本地服务未启动</strong>：请在技能目录运行 <code>bash start.sh</code>（Windows 双击 <code>start.cmd</code>），然后访问 <code>http://127.0.0.1:8765</code>。';
  $('offlineNotice').hidden = false;
  ['topDev', 'topDl', 'topPower', 'topKey', 'topRun'].forEach((id) => setTop(id, '需本机操作', 'warn'));
  setPill('devPill', '需本机操作', 'warn');
  setPill('dlPill', '需本机操作', 'warn');
  setPill('powerPill', '需本机操作', 'warn');
  setPill('powerAppsPill', '需本机操作', 'warn');
  setPill('runPill', '需本机操作', 'warn');
  $('devTitle').textContent = '本地服务未启动';
  $('devMeta').textContent = '在技能目录运行 bash start.sh 后刷新本页';
  $('devStatus').className = 'device-status warn';
  ['tomo', 'weread'].forEach((k) => {
    $('dl-' + k + '-msg').textContent = '服务未启动，无法下载';
    $('dl-' + k + '-pct').textContent = '—';
    const b = document.querySelector(`[data-dl-action="${k}"]`);
    if (b) { b.disabled = true; b.textContent = '需本机'; b.hidden = false; }
  });
  $('powerLog').textContent = '本地服务未启动，无法执行省电设置。';
  if ($('powerAppsLog')) $('powerAppsLog').textContent = '本地服务未启动，无法执行软件省电。';
  ['btnPowerApply', 'btnPowerCheck', 'btnPowerRollback', 'btnPowerQuick', 'btnPowerAppsApply', 'btnPowerAppsCheck', 'btnPowerAppsRollback', 'btnPowerAppsQuick', 'btnRefreshDev', 'btnStartDownloads', 'btnToggleAll', 'btnInstallAdb', 'btnInstallApps'].forEach((id) => {
    const el = $(id); if (el) { el.disabled = true; el.hidden = id === 'btnToggleAll' || id === 'btnStartDownloads' ? true : el.hidden; }
  });
  $('btnConfigure').disabled = true;
  $('btnConfigure').textContent = '请用本地向导配置';
  if ($('btnConfirmKey')) { $('btnConfirmKey').disabled = true; }
  $('btnRunAll').disabled = true;
  $('btnRunAll').textContent = '需本机执行';
  if ($('btnFloatRunAll')) { $('btnFloatRunAll').disabled = true; $('btnFloatRunAll').textContent = '需本机执行'; }
  $('dlNoticeText').textContent = '建议优先开始，约 130 MB';
  $('adbNotice').hidden = true;
}

// ---------- 状态渲染 ----------
function renderDevice(dev) {
  const panel = $('devStatus');
  // 显示最近检测时间，让用户确认页面确实在实时同步
  if (dev.checkedAt) {
    const t = new Date(dev.checkedAt);
    const hh = String(t.getHours()).padStart(2, '0');
    const mm = String(t.getMinutes()).padStart(2, '0');
    const ss = String(t.getSeconds()).padStart(2, '0');
    $('devChecked').textContent = `最近检测 ${hh}:${mm}:${ss} · 每 2 秒自动刷新`;
  }
  // 原始 adb 输出（可展开，便于诊断连接问题）
  const rawEl = $('adbRaw');
  if (dev.raw) { rawEl.hidden = false; rawEl.textContent = 'adb devices 原始输出：\n' + dev.raw; }
  else { rawEl.hidden = true; }

  if (dev.status === 'no-adb') {
    panel.className = 'device-status warn';
    $('devTitle').textContent = '未安装 adb 工具';
    $('devMeta').textContent = dev.note || '请点击上方「自动安装 adb」';
    setPill('devPill', '缺 adb', 'warn');
    setTop('topDev', '缺 adb', 'warn');
    return;
  }
  if (dev.online) {
    panel.className = 'device-status online';
    $('devTitle').textContent = '设备已连接';
    const wifi = dev.wifiOn === true ? 'Wi-Fi 已开' : dev.wifiOn === false ? 'Wi-Fi 关（执行时自动打开）' : '';
    $('devMeta').textContent = [dev.serial, dev.model, wifi].filter(Boolean).join(' · ') || 'adb device';
    setPill('devPill', '已连接', 'ok');
    setTop('topDev', '已连接', 'ok');
  } else if (dev.status === 'unauthorized' || dev.status === 'offline') {
    panel.className = 'device-status warn';
    $('devTitle').textContent = dev.status === 'unauthorized' ? '设备未授权' : '设备离线';
    $('devMeta').textContent = dev.note || '';
    setPill('devPill', dev.status === 'unauthorized' ? '待授权' : '离线', 'warn');
    setTop('topDev', dev.status === 'unauthorized' ? '待授权' : '离线', 'warn');
  } else {
    panel.className = 'device-status warn';
    $('devTitle').textContent = '未检测到设备';
    $('devMeta').textContent = dev.note || '请开启 USB 调试并连接数据线';
    setPill('devPill', '未连接', 'warn');
    setTop('topDev', '未连接', 'warn');
  }
}

const DL_ACTION = {
  idle: ['开始下载', 'start'], starting: ['暂停', 'pause'], downloading: ['暂停', 'pause'],
  paused: ['继续', 'resume'], error: ['重试', 'retry'], done: ['已下载', 'done'],
};
function renderDownload(key, d) {
  const row = $('dl-' + key);
  const msg = $('dl-' + key + '-msg');
  const pct = $('dl-' + key + '-pct');
  const fill = $('dl-' + key + '-fill');
  const btn = document.querySelector(`[data-dl-action="${key}"]`);
  row.classList.remove('done', 'error', 'paused');
  let p = 0;
  if (d.total > 0 && d.done > 0) p = Math.min(100, Math.round(d.done / d.total * 100));
  fill.style.width = p + '%';

  const [label, action] = DL_ACTION[d.status] || DL_ACTION.idle;
  if (btn) {
    btn.hidden = d.status === 'done';
    btn.disabled = false;
    btn.textContent = label;
    btn.dataset.currentAction = action;
  }
  if (d.status === 'done') {
    row.classList.add('done'); pct.textContent = '100%';
    msg.textContent = '已完成 · ' + (d.msg || '可使用缓存');
  } else if (d.status === 'error') {
    row.classList.add('error'); pct.textContent = '失败';
    msg.textContent = d.error || d.msg || '下载失败';
  } else if (d.status === 'paused') {
    row.classList.add('paused'); pct.textContent = d.total > 0 ? p + '%' : '已暂停';
    msg.textContent = '已暂停 · ' + (d.msg || '点击继续可从断点续传');
  } else if (d.status === 'downloading' || d.status === 'starting') {
    pct.textContent = d.total > 0 ? p + '%' : '…';
    // 图墨站点在代理下拿不到 Content-Length，total=0；此时仍显示已下载字节，避免用户以为卡死
    msg.textContent = (d.msg || '下载中') + (d.total > 0 ? ' · ' + fmtSize(d.done) + '/' + fmtSize(d.total) : (d.done > 0 ? ' · 已下载 ' + fmtSize(d.done) : ''));
  } else {
    pct.textContent = '—'; msg.textContent = '等待开始…';
  }
}

function renderDownloads(all, downloads) {
  ['tomo', 'weread'].forEach((k) => renderDownload(k, downloads[k] || {}));
  const map = {
    done: ['全部就绪', 'ok', '全部就绪', 'ok'],
    downloading: ['下载中…', 'warn', '下载中…', 'run'],
    paused: ['已暂停', 'warn', '已暂停', 'warn'],
    partial: ['部分失败', 'err', '部分失败', 'err'],
    idle: ['待开始', '', '待开始', ''],
  };
  const [pill, pc, top, tc] = map[all] || map.idle;
  setPill('dlPill', pill, pc);
  setTop('topDl', top, tc);

  const statusItem = $('topDl');
  const btnStart = $('btnStartDownloads');
  const btnToggle = $('btnToggleAll');
  const text = $('dlNoticeText');
  statusItem.classList.toggle('is-done', all === 'done');
  if (all === 'done') {
    text.textContent = '两个安装包已就绪，可直接配置';
    btnStart.hidden = true; btnToggle.hidden = true;
  } else if (all === 'downloading') {
    text.textContent = '下载中 · 可同时看 USB 指引、扫码取 Key';
    btnStart.hidden = true; btnToggle.hidden = false; btnToggle.textContent = '全部暂停';
  } else if (all === 'paused') {
    text.textContent = '已暂停 · 点击继续从断点接着下';
    btnStart.hidden = false; btnStart.textContent = '继续下载 →'; btnToggle.hidden = false; btnToggle.textContent = '全部继续';
  } else if (all === 'partial') {
    text.textContent = '有安装包下载失败，可重新尝试';
    btnStart.hidden = false; btnStart.textContent = '重新下载 →'; btnToggle.hidden = true;
  } else {
    const pending = ['tomo', 'weread'].filter((k) => (downloads[k] || {}).status !== 'done').length;
    text.textContent = pending === 2
      ? '约 130 MB，耗时较长，建议优先开始'
      : `还有 ${pending} 个包未就绪，点此继续`;
    btnStart.hidden = false; btnStart.textContent = pending === 2 ? '开始下载 →' : '继续下载 →'; btnToggle.hidden = true;
  }
}

function renderAdb(adb) {
  if (!adb) return;
  const notice = $('adbNotice');
  const installing = !!adb.installing;
  // 已安装且设备在线，或云端模式：隐藏提示
  if (adb.installed && !adb.error) {
    notice.hidden = true;
    return;
  }
  notice.hidden = false;
  $('adbNoticeTitle').textContent = installing ? '正在安装 adb…' : (adb.error ? 'adb 安装失败' : '未检测到 adb 工具');
  $('adbNoticeText').textContent = adb.msg || '向导需要通过 adb 操作设备，点击下方按钮自动安装。';
  const bar = $('adbBar');
  bar.hidden = !installing;
  if (installing) $('adbFill').style.width = Math.min(100, adb.progress || 0) + '%';
  const btn = $('btnInstallAdb');
  btn.disabled = installing;
  btn.textContent = installing ? '安装中…' : (adb.installed ? '重新检测' : '自动安装 adb');
  notice.classList.toggle('err', !!adb.error);
}

function renderPower(p, opt = {}) {
  const pillId = opt.pillId || 'powerPill';
  const fillId = opt.fillId || 'powerFill';
  const countId = opt.countId || 'powerCount';
  const logId = opt.logId || 'powerLog';
  const empty = opt.empty || '尚未执行省电设置。设备连接后可单独应用，也可以留到最后一步统一执行。';
  const map = {
    idle: ['待开始', '', '待开始', ''],
    running: ['执行中…', 'warn', '执行中…', 'run'],
    done: ['已完成', 'ok', '已完成', 'ok'],
    warn: ['有不符合项', 'warn', '待调整', 'warn'],
    error: ['执行失败', 'err', '失败', 'err'],
  };
  const [pill, pc] = map[p.status] || map.idle;
  setPill(pillId, p.action ? `${pill} · ${p.action === 'check' ? '核对' : p.action === 'rollback' ? '恢复' : '应用'}` : pill, pc);
  if (!opt.apps) setTop('topPower', (map[p.status] || map.idle)[2], (map[p.status] || map.idle)[3]);
  const cur = p.progress ? p.progress.current : 0;
  const total = p.progress ? p.progress.total : (opt.apps ? 4 : 6);
  const fill = $(fillId); if (fill) fill.style.width = Math.min(100, Math.round(cur / total * 100)) + '%';
  const cnt = $(countId); if (cnt) cnt.textContent = cur + ' / ' + total;
  if (fill) {
    const meter = fill.parentElement.parentElement;
    meter.classList.toggle('done', p.status === 'done');
    meter.classList.toggle('err', p.status === 'error');
  }
  renderLog($(logId), p.log, p.note || empty);
}

function renderConfig(cfg) {
  const map = {
    idle: ['待开始', '', '待开始', ''],
    running: ['执行中…', 'warn', '执行中…', 'run'],
    done: ['已完成', 'ok', '已完成', 'ok'],
    error: ['有失败项', 'err', '有失败项', 'err'],
  };
  const [pill, pc, top, tc] = map[cfg.status] || map.idle;
  setPill('runPill', pill, pc);
  setTop('topRun', top, tc);
  cfg.steps.forEach((s) => {
    const chip = document.querySelector(`.chip[data-step="${s.name}"]`);
    if (chip) {
      chip.className = 'chip ' + (s.status || '');
      chip.title = s.note || '';
    }
  });
  const noteEl = $('configNote');
  if (noteEl) {
    noteEl.hidden = !cfg.note;
    noteEl.textContent = cfg.note || '';
  }
  renderLog($('log'), cfg.log, '尚未开始配置。完成上面步骤后点击「全部执行」。');
}

// 底部悬浮条：把设备 / 下载 / 系统省电 / Key / 软件省电 / 配置 汇成一句话
function renderFloat(s) {
  if (!$('floatBar')) return;
  const dev = s.device || {};
  const devOk = dev.online === true;
  const dlOk = s.downloadOverall === 'done';
  const dlBusy = s.downloadOverall === 'downloading';
  const sysStatus = (s.power || {}).status || 'idle';
  const appsStatus = (s.powerApps || {}).status || 'idle';
  const keyOk = !!s.apiKeyConfigured;
  const cfgStatus = (s.config || {}).status || 'idle';

  let cls = 'warn', stateText = '等待开始';
  if (cfgStatus === 'running') { cls = 'run'; stateText = '配置执行中…'; }
  else if (cfgStatus === 'done') { cls = 'ok'; stateText = '全部配置完成'; }
  else if (cfgStatus === 'error') { cls = 'err'; stateText = '有步骤失败，请查看日志'; }
  else if (dlBusy) { cls = 'run'; stateText = '安装包下载中…'; }
  else if (sysStatus === 'running' || appsStatus === 'running') { cls = 'run'; stateText = '省电设置执行中…'; }
  else if (devOk && dlOk) { cls = 'ok'; stateText = '设备就绪，可开始配置'; }
  else if (!devOk) { cls = 'warn'; stateText = '请先连接设备'; }
  else if (!dlOk) { cls = 'warn'; stateText = '请先下载安装包'; }

  const dot = $('floatDot'); if (dot) dot.className = 'float-dot ' + cls;
  const bar = $('floatBar'); bar.className = 'float-bar ' + cls;
  const stEl = $('floatState'); if (stEl) stEl.textContent = stateText;
  const detail = [
    '设备' + (devOk ? '✓' : '×'),
    '下载' + (dlOk ? '✓' : dlBusy ? '…' : '×'),
    '系统省电' + (sysStatus === 'done' ? '✓' : sysStatus === 'running' ? '…' : '·'),
    'Key' + (keyOk ? '✓' : '·'),
    '软件省电' + (appsStatus === 'done' ? '✓' : appsStatus === 'running' ? '…' : '·'),
  ].join(' · ');
  const det = $('floatDetail'); if (det) det.textContent = detail;
  const btn = $('btnFloatRunAll'); if (btn) btn.disabled = cfgStatus === 'running';
}

function renderApiKeyButton(configured) {
  const btn = $('btnConfigure');
  const confirmBtn = $('btnConfirmKey');
  const status = $('keyStatus');
  const done = !!configured && !apiKeyDirty && !offlineMode;
  // 「确认填写」是纯本地反馈：只告诉用户已收到填的 Key，不碰设备
  if (confirmBtn && !confirmBtn.disabled) {
    const confirmed = keyConfirmed || done;
    confirmBtn.textContent = confirmed ? '已确认' : '确认填写';
    confirmBtn.classList.toggle('done', confirmed);
  }
  if (!btn || btn.disabled) return; // 执行中不要覆盖「执行中…」
  btn.textContent = done ? '已配置' : '配置';
  btn.classList.toggle('done', done);
  btn.title = done ? 'Key 已写入设备；如需更换请重新输入' : '';
  if (status) {
    status.textContent = done ? '已配置 · 设备设置页显示「已填写」'
      : keyConfirmed ? '已确认收到 Key，点「配置」写入设备'
      : '尚未配置';
    status.classList.toggle('done', done);
  }
}

function showCelebration() {
  const box = $('celebrate');
  const stage = $('fwStage');
  if (!box || !stage) return;
  box.hidden = false;
  stage.innerHTML = '';
  const colors = ['#ffd166', '#ff6b8b', '#7c5cff', '#2bb6c4', '#8bf5c8', '#ffffff'];
  for (let side = 0; side < 2; side++) {
    for (let i = 0; i < 34; i++) {
      const s = document.createElement('span');
      s.className = 'fw-spark';
      const y = 18 + Math.random() * 64;
      const leftSide = side === 0;
      s.style.setProperty('--x0', leftSide ? `${(-4 + Math.random() * 5).toFixed(2)}vw` : `${(104 - Math.random() * 5).toFixed(2)}vw`);
      s.style.setProperty('--y0', `${y.toFixed(2)}vh`);
      s.style.setProperty('--dx', `${((leftSide ? 1 : -1) * (38 + Math.random() * 10)).toFixed(2)}vw`);
      s.style.setProperty('--dy', `${((50 - y) + (Math.random() * 14 - 7)).toFixed(2)}vh`);
      s.style.setProperty('--dur', `${(0.9 + Math.random() * 0.5).toFixed(2)}s`);
      s.style.setProperty('--delay', `${(Math.random() * 0.35).toFixed(2)}s`);
      s.style.setProperty('--c', colors[i % colors.length]);
      stage.appendChild(s);
    }
  }
  const burst = document.createElement('span');
  burst.className = 'fw-burst';
  stage.appendChild(burst);
  clearTimeout(showCelebration._timer);
  showCelebration._timer = setTimeout(hideCelebration, 5600);
}

function hideCelebration() {
  const box = $('celebrate');
  const stage = $('fwStage');
  clearTimeout(showCelebration._timer);
  if (box) box.hidden = true;
  if (stage) stage.innerHTML = '';
}

function maybeCelebrate(cel, cfg) {
  if (!cel || !cel.ready || !cel.at || !cfg || cfg.status !== 'done') return;
  if (sessionStorage.getItem('s4-celebrated-at') === String(cel.at)) return;
  sessionStorage.setItem('s4-celebrated-at', String(cel.at));
  showCelebration();
}

// ---------- 轮询 ----------
async function poll() {
  if (offlineMode) return;
  try {
    const r = await fetch('/api/state', { cache: 'no-store' });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const s = await r.json();
    if (s.cloudMode) { applyStaticMode(true); return; }
    renderAdb(s.adb);
    renderDevice(s.device);
    renderDownloads(s.downloadOverall, s.downloads);
    renderPower(s.power || { status: 'idle', progress: { current: 0, total: 6 }, log: [] });
    renderPower(s.powerApps || { status: 'idle', progress: { current: 0, total: 4 }, log: [] }, {
      apps: true, pillId: 'powerAppsPill', fillId: 'powerAppsFill', countId: 'powerAppsCount', logId: 'powerAppsLog',
      empty: '尚未执行软件省电。请在两款 App 安装后单独应用，或留到最后一步统一执行。',
    });
    renderConfig(s.config);
    renderFloat(s);
    window.__s4ApiKeyConfigured = !!s.apiKeyConfigured;
    renderApiKeyButton(s.apiKeyConfigured);
    maybeCelebrate(s.celebration, s.config);
    const filled = $('apiKey').value.trim().length > 0;
    const keyDone = !!s.apiKeyConfigured && !apiKeyDirty;
    setTop('topKey', keyDone ? '已获取' : filled ? '已填写' : '待填写', keyDone || filled ? 'ok' : '');
    $('uptime').textContent = '已运行 ' + s.uptimeSec + 's';
  } catch (_) {
    applyStaticMode(false);
  }
}

// ---------- 交互 ----------
async function postJson(url, body) {
  const r = await fetch(url, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body || {}),
  });
  return r.json().catch(() => ({}));
}

$('btnRefreshDev').addEventListener('click', async () => {
  if (offlineMode) return;
  try { const j = await postJson('/api/device', {}); renderDevice(j.device); renderAdb(j.adb); } catch (_) {}
});

$('btnInstallAdb').addEventListener('click', async () => {
  if (offlineMode) return;
  const btn = $('btnInstallAdb');
  // 已安装时点击 = 重新检测设备
  if (!btn.textContent.includes('安装')) {
    try { const j = await postJson('/api/device', {}); renderDevice(j.device); renderAdb(j.adb); } catch (_) {}
    return;
  }
  btn.disabled = true; btn.textContent = '安装中…';
  $('adbNotice').hidden = false; $('adbBar').hidden = false; $('adbFill').style.width = '2%';
  $('adbNoticeTitle').textContent = '正在安装 adb…';
  try {
    const j = await postJson('/api/adb/install', {});
    $('adbNoticeText').textContent = j.error || j.msg || '';
    if (j.ok) { $('adbFill').style.width = '100%'; }
  } catch (e) {
    $('adbNoticeText').textContent = '安装失败：' + e.message;
  }
  poll();
});

$('btnCelebrateClose').addEventListener('click', hideCelebration);

$('showKey').addEventListener('change', (e) => { $('apiKey').type = e.target.checked ? 'text' : 'password'; });
$('apiKey').addEventListener('input', () => {
  apiKeyDirty = true;
  keyConfirmed = false; // 改动 Key 后需要重新「确认填写」
  const filled = $('apiKey').value.trim().length > 0;
  setTop('topKey', filled ? '已填写' : '待填写', filled ? 'ok' : '');
  renderApiKeyButton(window.__s4ApiKeyConfigured || false);
});

// 「确认填写」：纯本地反馈，告诉用户已收到填写的 Key，不请求后端、不碰设备
$('btnConfirmKey').addEventListener('click', () => {
  if (!$('apiKey').value.trim()) { alert('请先填写微信读书 API Key'); $('apiKey').focus(); return; }
  keyConfirmed = true;
  renderApiKeyButton(window.__s4ApiKeyConfigured || false);
});

document.querySelectorAll('[data-dl-action]').forEach((btn) => {
  btn.addEventListener('click', async () => {
    if (offlineMode) return;
    const key = btn.getAttribute('data-dl-action');
    const action = btn.dataset.currentAction || 'start';
    if (action === 'done') return;
    await postJson('/api/downloads', { action, key });
    poll();
  });
});

$('btnStartDownloads').addEventListener('click', async () => {
  if (offlineMode) return;
  await postJson('/api/downloads', { action: 'start-all' });
  poll();
});
$('btnToggleAll').addEventListener('click', async () => {
  if (offlineMode) return;
  const action = $('btnToggleAll').textContent.includes('继续') ? 'start-all' : 'pause';
  if (action === 'pause') {
    await postJson('/api/downloads', { action: 'pause', key: 'tomo' });
    await postJson('/api/downloads', { action: 'pause', key: 'weread' });
  } else {
    await postJson('/api/downloads', { action: 'start-all' });
  }
  poll();
});

async function runPowerAction(action, scope = 'system') {
  if (offlineMode) return;
  if (action === 'rollback' && !confirm('确认恢复省电设置的原始值？此操作会撤销本向导应用的省电画像。')) return;
  const logId = scope === 'apps' ? 'powerAppsLog' : 'powerLog';
  $(logId).textContent = '正在执行 ' + (scope === 'apps' ? '软件省电' : '系统省电') + ' · ' + action + '…';
  await postJson('/api/power', { action, scope });
  poll();
}
$('btnPowerApply').addEventListener('click', () => runPowerAction('apply'));
$('btnPowerQuick').addEventListener('click', () => runPowerAction('apply'));
$('btnPowerCheck').addEventListener('click', () => runPowerAction('check'));
$('btnPowerRollback').addEventListener('click', () => runPowerAction('rollback'));
$('btnPowerAppsApply').addEventListener('click', () => runPowerAction('apply', 'apps'));
$('btnPowerAppsQuick').addEventListener('click', () => runPowerAction('apply', 'apps'));
$('btnPowerAppsCheck').addEventListener('click', () => runPowerAction('check', 'apps'));
$('btnPowerAppsRollback').addEventListener('click', () => runPowerAction('rollback', 'apps'));

// Step 4「配置」：只回写 API Key（每卡单独执行该卡操作；全流程归于第 6 卡「全部执行」）
// Key 只经请求体传入（不落盘、不进 argv）
async function doConfigure(btn, originalText) {
  if (offlineMode) return;
  const key = $('apiKey').value.trim();
  if (!key) { alert('请先填写微信读书 API Key'); $('apiKey').focus(); return; }
  if (!confirm('确认设备已连接并授权？将回写微信读书 API Key。')) return;

  btn.disabled = true; btn.textContent = '执行中…';
  $('log').textContent = '正在回写 API Key，请稍候…';
  let success = false;
  try {
    const r = await fetch('/api/configure', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ key, steps: [4] }),
    });
    const j = await r.json();
    success = !!j.ok;
    if (!j.ok) $('log').textContent = (j.note || j.error || '执行失败') + '\n' + ($('log').textContent || '');
  } catch (e) {
    $('log').textContent = '请求失败：' + e.message;
  } finally {
    btn.disabled = false; btn.textContent = originalText;
    $('apiKey').value = '';
    if (success) { apiKeyDirty = false; keyConfirmed = false; }
    poll();
  }
}

$('btnConfigure').addEventListener('click', () => doConfigure($('btnConfigure'), '配置'));

// 下载卡右上角「开始安装」：只跑安装两步（Step2/3），不需要 Key
$('btnInstallApps').addEventListener('click', async () => {
  if (offlineMode) return;
  let s;
  try { s = await (await fetch('/api/state')).json(); } catch (e) { alert('无法读取状态：' + e.message); return; }
  if (s.downloadOverall !== 'done') {
    alert('两个安装包还没下载完，请先点「开始下载」。'); return;
  }
  if (!s.device || s.device.status !== 'device') {
    alert('未检测到已授权的设备，请先开启 USB 调试并连接 S4。'); return;
  }
  const btn = $('btnInstallApps');
  btn.disabled = true; btn.textContent = '安装中…';
  $('log').textContent = '开始安装：安装图墨桌面 → 安装微信读书（省电与 Key 不在此步执行）…';
  try {
    const j = await postJson('/api/configure', { steps: [2, 3] });
    if (!j.ok) $('log').textContent = (j.note || j.error || '安装失败') + '\n' + ($('log').textContent || '');
  } catch (e) {
    $('log').textContent = '请求失败：' + e.message;
  } finally {
    btn.disabled = false; btn.textContent = '开始安装';
    poll();
  }
});

// 全部执行：先按 ①→⑤ 顺序读取真实状态做校验，缺什么就明确提示；全部就绪才执行。
// 两个入口（第 5 卡按钮 + 底部悬浮条）共用这一份逻辑。
async function runAll(btn, originalText) {
  if (offlineMode) return;
  let s;
  try {
    const r = await fetch('/api/state');
    s = await r.json();
  } catch (e) {
    alert('无法读取当前状态：' + e.message); return;
  }
  // ① 下载：未完成则提示先下载
  if (s.downloadOverall !== 'done') {
    const pending = ['tomo', 'weread'].filter((k) => (s.downloads[k] || {}).status !== 'done').map((k) => s.downloads[k].label || k);
    alert('第 2 步未完成：还有安装包未下载（' + pending.join('、') + '）。请先在顶部或第 2 点开始下载。');
    return;
  }
  // ② 设备：未连接则提示
  if (!s.device || s.device.status !== 'device') {
    alert('第 1 步未完成：未检测到已授权的设备。请先开启 USB 调试并连接 S4。');
    return;
  }
  // ④ Key：省电由 configure 自动执行，Key 必须填写
  if (!$('apiKey').value.trim()) {
    alert('第 4 步未完成：请先获取并填写微信读书 API Key。');
    $('apiKey').focus();
    return;
  }
  btn.disabled = true; btn.textContent = '全部执行中…';
  $('log').textContent = '全部执行：系统省电 → 安装两款 App → 回写 Key → 软件省电…';
  let success = false;
  try {
    const key = $('apiKey').value.trim();
    const r = await fetch('/api/configure', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ key }),
    });
    const j = await r.json();
    success = !!j.ok;
    if (!j.ok) $('log').textContent = (j.note || j.error || '执行失败') + '\n' + ($('log').textContent || '');
  } catch (e) {
    $('log').textContent = '请求失败：' + e.message;
  } finally {
    btn.disabled = false; btn.textContent = originalText;
    $('apiKey').value = '';
    if (success) apiKeyDirty = false;
    poll();
  }
}
$('btnRunAll').addEventListener('click', () => runAll($('btnRunAll'), '全部执行'));
$('btnFloatRunAll').addEventListener('click', () => runAll($('btnFloatRunAll'), '全部执行'));

poll();
setInterval(poll, 1200);

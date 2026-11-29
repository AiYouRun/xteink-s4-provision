#!/usr/bin/env node
/**
 * S4 配置向导 · 本地后端
 * 零外部依赖，仅用 Node 原生 http/child_process/fs。
 *
 * 启动：node server.js [port]   默认 8765
 * 职责：
 *   1) 服务 public/ 静态页面
 *   2) 按用户点击触发两个 APK 的 download（进度写 .runtime/*.json，可暂停/继续）
 *   3) 设备在线检测（adb devices）
 *   4) 省电分两段独立执行：系统省电（6 项，不依赖 App）+ 软件省电（4 项，依赖后装的 App）
 *   5) 执行配置：系统省电 → 安装两款 App → 回写 Key → 软件省电（Key 走 stdin，不落盘/不进 argv）
 *
 * 安全：API Key 只在内存里流转，通过管道喂给 weread-api.sh --stdin；
 *       绝不写日志、状态文件、响应体，也不出现在任何子进程 argv。
 */
'use strict';

const http = require('http');
const https = require('https');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawn, spawnSync } = require('child_process');

const WEB = __dirname;
const ROOT = path.resolve(WEB, '..');
const SCRIPTS = path.join(ROOT, 'scripts');
// 兼容两种布局：源码树 web/public/；WorkBuddy 扁平技能包不允许三级目录，页面文件直接放 web/。
const PUBLIC = fs.existsSync(path.join(WEB, 'public')) ? path.join(WEB, 'public') : WEB;
// 扁平模式下 PUBLIC === WEB，必须白名单，避免把 server.js / 运行时状态暴露出去。
const STATIC_ALLOW = new Set(['index.html', 'app.js', 'style.css', 'favicon.ico']);
const RUNTIME = path.join(WEB, '.runtime');
const PORT = Number(process.argv[2] || process.env.PORT || 8765);

// ---------- adb 路径解析 ----------
// Node 在 Windows 下不认识 Git Bash 的 /c/... 路径，spawnSync 会 ENOENT。
// 脚本侧仍用 /c/...（Git Bash 可执行），Node 侧用原生 C:\... 路径。
function toNative(p) {
  if (!p) return p;
  const m = /^\/([a-zA-Z])\/(.*)$/.exec(p);
  return m ? `${m[1].toUpperCase()}:\\${m[2].replace(/\//g, '\\')}` : p;
}
function commandExists(cmd) {
  try {
    const r = spawnSync(cmd, ['version'], { encoding: 'utf8', timeout: 3000, windowsHide: true });
    return !r.error;
  } catch (_) { return false; }
}
function resolveAdb() {
  // 路径按当前机器动态生成，换电脑/换用户都不用改代码：
  // 环境变量 > 技能目录自带（网页自动安装落点）> 用户主目录 > PATH
  const home = os.homedir();
  const exe = process.platform === 'win32' ? 'adb.exe' : 'adb';
  const candidates = [
    process.env.ADB,
    path.join(ROOT, 'platform-tools', exe),
    path.join(home, 'platform-tools', exe),
    'adb',
  ].filter(Boolean);
  for (const c of candidates) {
    const native = toNative(c);
    if (native === 'adb' ? commandExists('adb') : fs.existsSync(native)) {
      return { bash: c, native, found: true };
    }
  }
  const fallback = candidates[candidates.length - 1] || 'adb';
  return { bash: fallback, native: toNative(fallback), found: false };
}
let ADB_INFO = resolveAdb();
let ADB = ADB_INFO.bash;          // 传给 bash 脚本
let ADB_NATIVE = ADB_INFO.native; // Node 直接调用
// 本向导只在本机运行（要操作插在本机的 S4）。缺 adb 时会提示自动安装，不降级为静态页。
const CLOUD_MODE = false;
const HOST = process.env.HOST || '127.0.0.1';

fs.mkdirSync(RUNTIME, { recursive: true });

// ---------- 全局状态 ----------
const state = {
  startedAt: Date.now(),
  downloads: {
    tomo: { key: 'tomo', label: '图墨桌面 Tomo', status: 'idle', done: 0, total: 0, msg: '', error: '' },
    weread: { key: 'weread', label: '微信读书自用版', status: 'idle', done: 0, total: 0, msg: '', error: '' },
  },
  device: { online: false, serial: '', model: '', checkedAt: 0, note: '', raw: '' },
  adb: {
    installed: ADB_INFO.found, path: ADB_NATIVE, installing: false,
    progress: ADB_INFO.found ? 100 : 0, msg: ADB_INFO.found ? '' : '未检测到 adb 工具', error: '',
  },
  power: { status: 'idle', action: '', log: [], progress: { current: 0, total: 6 }, startedAt: 0, finishedAt: 0, note: '' },
  powerApps: { status: 'idle', action: '', log: [], progress: { current: 0, total: 4 }, startedAt: 0, finishedAt: 0, note: '' },
  config: { status: 'idle', steps: [], log: [], startedAt: 0, finishedAt: 0, note: '' },
  // Key 回写成功后网页按钮变为「已获取」；全配置成功触发一次庆祝动画。
  apiKeyConfigured: false,
  celebration: { ready: false, at: 0 },
};
const downloadProcs = {};
const intentionalStops = new Set();
let configProc = null;

const now = () => Date.now();
const pad = (n) => String(n).padStart(2, '0');
const stamp = () => { const d = new Date(); return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`; };

function pushLog(line, level = 'info') {
  const s = String(line).replace(/\r/g, '').trimEnd();
  if (!s) return;
  state.config.log.push({ t: stamp(), level, text: s });
  if (state.config.log.length > 300) state.config.log.shift();
  console.log(`[${stamp()}] ${s}`);
}
function pushPowerLog(line, level = 'info', target) {
  const st = target || state.power;
  const s = String(line).replace(/\r/g, '').trimEnd();
  if (!s) return;
  st.log.push({ t: stamp(), level, text: s });
  // power.sh 每条画像条目输出一行（= / ✓ / ✅ / ✗），用它驱动进度
  if (/^\s*[=✓✅✗]/.test(s) && st.progress.current < st.progress.total) {
    st.progress.current += 1;
  }
  if (st.log.length > 200) st.log.shift();
}
function setDownload(key, patch) {
  Object.assign(state.downloads[key], patch);
}

// ---------- 进度文件 ----------
function progressPath(key) { return path.join(RUNTIME, `${key}.progress.json`); }
function readProgress(key) {
  try {
    const j = JSON.parse(fs.readFileSync(progressPath(key), 'utf8'));
    setDownload(key, {
      status: j.state || 'pending',
      done: Number(j.done) || 0,
      total: Number(j.total) || 0,
      msg: String(j.msg || ''),
    });
  } catch (_) { /* 文件还没生成，忽略 */ }
}
function clearProgress(key) {
  try { fs.unlinkSync(progressPath(key)); } catch (_) {}
}
// 重启服务后：已完成的状态恢复，未完成的一律回到 idle，避免显示假的"下载中"
function restoreDownloadState() {
  ['tomo', 'weread'].forEach((key) => {
    try {
      const j = JSON.parse(fs.readFileSync(progressPath(key), 'utf8'));
      if (j.state === 'done') {
        setDownload(key, { status: 'done', done: Number(j.done) || 0, total: Number(j.total) || 0, msg: String(j.msg || '可使用缓存') });
        return;
      }
    } catch (_) {}
    clearProgress(key);
    setDownload(key, { status: 'idle', done: 0, total: 0, msg: '', error: '' });
  });
}
restoreDownloadState();

// ---------- 下载任务（用户点击才启动，可暂停/继续） ----------
function killTree(p) {
  if (!p || !p.pid) return;
  if (process.platform === 'win32') {
    try { spawnSync('taskkill', ['/PID', String(p.pid), '/T', '/F'], { windowsHide: true, stdio: 'ignore' }); }
    catch (_) { try { p.kill(); } catch (_) {} }
  } else {
    try { process.kill(-p.pid, 'SIGTERM'); }
    catch (_) { try { p.kill('SIGTERM'); } catch (_) {} }
  }
}

function startDownload(key, force = false) {
  if (CLOUD_MODE) return { ok: false, error: '当前为在线引导版，请在电脑上启动本地向导后下载' };
  if (downloadProcs[key]) return { ok: false, error: `${key} 正在下载中` };
  if (state.downloads[key].status === 'done' && !force) return { ok: false, error: `${key} 已下载完成` };

  const script = key === 'tomo' ? 'tomo-deploy.sh' : 'weread-deploy.sh';
  clearProgress(key);
  setDownload(key, { status: 'starting', done: 0, total: 0, msg: '正在启动下载', error: '' });
  const env = Object.assign({}, process.env, {
    ADB,
    PROGRESS_FILE: progressPath(key),
    CACHE_DIR: path.join(ROOT, 'cache'),
  });
  const p = spawn('bash', [path.join(SCRIPTS, script), 'download'], {
    env, cwd: ROOT, windowsHide: true,
    detached: process.platform !== 'win32',
  });
  downloadProcs[key] = p;
  let out = '';
  p.stdout.on('data', (d) => { out += d.toString(); });
  p.stderr.on('data', (d) => { out += d.toString(); });
  p.on('close', (code) => {
    const isCurrent = downloadProcs[key] === p;
    const intentional = intentionalStops.has(p);
    intentionalStops.delete(p);
    if (isCurrent) delete downloadProcs[key];
    // 旧进程退出时不影响已经启动的新进程
    if (!isCurrent) return;
    if (intentional) {
      setDownload(key, { status: 'paused', msg: '已暂停，点击「继续」从断点续传' });
      return;
    }
    readProgress(key);
    if (code === 0 && state.downloads[key].status !== 'done') {
      setDownload(key, { status: 'done', msg: '下载完成' });
    } else if (code !== 0) {
      setDownload(key, {
        status: 'error',
        error: out.trim().split('\n').slice(-3).join(' | ') || `退出码 ${code}`,
      });
    }
    readProgress(key);
  });
  p.on('error', (e) => {
    delete downloadProcs[key];
    setDownload(key, { status: 'error', error: e.message });
  });
  return { ok: true };
}

function pauseDownload(key) {
  if (!['tomo', 'weread'].includes(key)) return { ok: false, error: '未知下载项' };
  const p = downloadProcs[key];
  if (!p) {
    const st = state.downloads[key].status;
    if (st === 'starting' || st === 'downloading') {
      setDownload(key, { status: 'paused', msg: '已暂停，点击「继续」从断点续传' });
      return { ok: true };
    }
    return { ok: false, error: '当前没有正在进行的下载' };
  }
  intentionalStops.add(p);
  setDownload(key, { status: 'paused', msg: '已暂停，点击「继续」从断点续传' });
  killTree(p);
  // 立即解除跟踪，让「继续」可以马上启动新进程（断点续传）
  delete downloadProcs[key];
  return { ok: true };
}

function handleDownloads(action, key) {
  if (action === 'start-all') {
    // 已完成的包不重复下载
    const r1 = startDownload('tomo', false);
    const r2 = startDownload('weread', false);
    const errs = [r1, r2].filter((r) => !r.ok && !/已下载完成|正在下载中/.test(r.error || '')).map((r) => r.error);
    return errs.length ? { ok: false, error: errs.join('；') } : { ok: true };
  }
  if (!['tomo', 'weread'].includes(key)) return { ok: false, error: '未知下载项' };
  if (action === 'pause') return pauseDownload(key);
  if (action === 'start' || action === 'resume' || action === 'retry') {
    return startDownload(key, action !== 'start');
  }
  return { ok: false, error: '未知操作' };
}

function downloadOverall() {
  const s = ['tomo', 'weread'].map((k) => state.downloads[k].status);
  if (s.every((x) => x === 'done')) return 'done';
  if (s.includes('error')) return 'partial';
  if (s.includes('downloading') || s.includes('starting')) return 'downloading';
  if (s.includes('paused')) return 'paused';
  if (s.includes('idle')) return 'idle'; // 例如一个已完成、一个未开始
  return 'partial';
}

// ---------- adb 自动安装（本机缺 adb 时） ----------
const ADB_HOME = path.join(ROOT, 'platform-tools'); // 优先装到技能目录，整目录可搬运
const ADB_ZIP_URLS = [
  'https://dl.google.com/android/repository/platform-tools-latest-windows.zip',
  'https://dl.google.com/android/repository/platform-tools-latest-darwin.zip',
  'https://dl.google.com/android/repository/platform-tools-latest-linux.zip',
];
function platformZipUrl() {
  const idx = process.platform === 'win32' ? 0 : process.platform === 'darwin' ? 1 : 2;
  return ADB_ZIP_URLS[idx];
}
function adbExeName() { return process.platform === 'win32' ? 'adb.exe' : 'adb'; }

function downloadToFile(url, dest, onProgress) {
  return new Promise((resolve, reject) => {
    const tryFetch = (target, redirects) => {
      if (redirects > 5) return reject(new Error('重定向次数过多'));
      const req = https.get(target, { headers: { 'User-Agent': 's4-provision-wizard' } }, (res) => {
        if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
          res.resume();
          return tryFetch(new URL(res.headers.location, target).toString(), redirects + 1);
        }
        if (res.statusCode !== 200) { res.resume(); return reject(new Error('HTTP ' + res.statusCode)); }
        const total = Number(res.headers['content-length']) || 0;
        let got = 0;
        const ws = fs.createWriteStream(dest);
        res.on('data', (c) => {
          got += c.length;
          if (!ws.write(c)) res.pause();   // 背压：等 drain 再继续读
          if (total) onProgress(Math.round(got / total * 90));
        });
        ws.on('drain', () => res.resume());
        res.on('end', () => { ws.end(); });
        res.on('error', reject);
        ws.on('finish', () => resolve());
        ws.on('error', reject);
      });
      req.on('error', reject);
      req.setTimeout(20000, () => req.destroy(new Error('下载超时')));
    };
    tryFetch(url, 0);
  });
}

async function installAdb() {
  if (CLOUD_MODE) return { ok: false, error: '在线引导版无法安装本机工具，请在电脑上操作' };
  if (state.adb.installing) return { ok: false, error: 'adb 正在安装中' };
  if (state.adb.installed && fs.existsSync(ADB_NATIVE)) return { ok: true, msg: 'adb 已就绪', path: ADB_NATIVE };

  state.adb.installing = true; state.adb.progress = 2; state.adb.error = '';
  state.adb.msg = '正在下载 platform-tools…';
  try {
    fs.mkdirSync(ROOT, { recursive: true });
    const zipPath = path.join(RUNTIME, 'platform-tools.zip');
    const url = platformZipUrl();
    await downloadToFile(url, zipPath, (pct) => { state.adb.progress = Math.max(2, pct); });
    state.adb.progress = 92; state.adb.msg = '正在解压…';

    // 解压：Windows 用 PowerShell Expand-Archive；其他平台用 tar/unzip
    let unzip;
    if (process.platform === 'win32') {
      const dest = ROOT.replace(/\\/g, '\\\\');
      const src = zipPath.replace(/\\/g, '\\\\');
      unzip = spawnSync('powershell', ['-NoProfile', '-Command',
        `Expand-Archive -LiteralPath '${src}' -DestinationPath '${dest}' -Force`],
        { encoding: 'utf8', timeout: 120000, windowsHide: true });
    } else {
      unzip = spawnSync('tar', ['-xf', zipPath, '-C', ROOT], { encoding: 'utf8', timeout: 120000 });
    }
    if (unzip.error || unzip.status !== 0) {
      throw new Error(`解压失败：${(unzip.error && unzip.error.message) || (unzip.stderr || '').trim().slice(0, 200)}`);
    }

    const native = path.join(ADB_HOME, adbExeName());
    if (!fs.existsSync(native)) throw new Error('解压后未找到 adb，请检查 platform-tools 目录');
    try { fs.chmodSync(native, 0o755); } catch (_) {}

    // git-bash 风格路径（供 bash 脚本使用）
    const bashPath = '/' + native.replace(/\\/g, '/').replace(/^([A-Za-z]):/, (_, d) => d.toLowerCase());
    ADB_INFO = { bash: bashPath, native, found: true };
    ADB = bashPath; ADB_NATIVE = native;
    Object.assign(state.adb, {
      installed: true, path: native, installing: false, progress: 100,
      msg: 'adb 已安装并就绪', error: '',
    });
    try { fs.unlinkSync(zipPath); } catch (_) {}
    detectDevice();
    return { ok: true, msg: state.adb.msg, path: native };
  } catch (e) {
    Object.assign(state.adb, {
      installing: false, progress: 0, error: e.message,
      msg: 'adb 安装失败：' + e.message,
    });
    return { ok: false, error: e.message };
  }
}

// ---------- 设备检测 ----------
function detectDevice() {
  if (CLOUD_MODE) {
    Object.assign(state.device, {
      online: false, serial: '', model: '', status: 'static', checkedAt: now(),
      note: '当前为在线引导版：云端无法访问本机设备，请在电脑上启动本地向导',
    });
    return state.device;
  }
  if (!state.adb.installed || !fs.existsSync(ADB_NATIVE)) {
    Object.assign(state.device, {
      online: false, serial: '', model: '', status: 'no-adb', checkedAt: now(), raw: '', wifiOn: null,
      note: '未检测到 adb 工具：点击下方「自动安装 adb」即可',
    });
    return state.device;
  }
  let result;
  try {
    result = spawnSync(ADB_NATIVE, ['devices', '-l'], { encoding: 'utf8', timeout: 8000, windowsHide: true });
  } catch (e) {
    Object.assign(state.device, { online: false, note: `adb 调用失败：${e.message}`, checkedAt: now(), raw: '' });
    return state.device;
  }
  if (result.error) {
    Object.assign(state.device, { online: false, note: `adb 调用失败：${result.error.message}`, checkedAt: now(), raw: '' });
    return state.device;
  }
  const out = (result.stdout || '') + (result.stderr || '');
  state.device.raw = out.replace(/\r/g, '').trim();
  const lines = out.split(/\r?\n/).slice(1).filter((l) => /\s(device|unauthorized|offline)\b/.test(l));
  let line = lines.find((l) => /\sdevice\b/.test(l));
  let status = 'device';
  if (!line && lines.length) { line = lines[0]; status = /\s(unauthorized)\b/.test(line) ? 'unauthorized' : 'offline'; }
  if (line) {
    const serial = line.trim().split(/\s+/)[0];
    let model = '';
    try {
      const m = spawnSync(ADB_NATIVE, ['-s', serial, 'shell', 'getprop', 'ro.product.model'], {
        encoding: 'utf8', timeout: 8000, windowsHide: true,
      });
      model = ((m.stdout || '').trim().split(/\r?\n/)[0] || '').replace(/[^\x20-\x7e]/g, '');
    } catch (_) {}
    let wifiOn = null;
    try {
      const w = spawnSync(ADB_NATIVE, ['-s', serial, 'shell', 'settings', 'get', 'global', 'wifi_on'], {
        encoding: 'utf8', timeout: 8000, windowsHide: true,
      });
      const v = ((w.stdout || '').trim().split(/\r?\n/)[0] || '').replace(/\D/g, '');
      if (v === '1' || v === '0') wifiOn = v === '1';
    } catch (_) {}
    Object.assign(state.device, {
      online: status === 'device', serial, model, status, wifiOn, checkedAt: now(),
      note: status === 'unauthorized' ? '设备未授权：请在设备上点「允许」'
          : status === 'offline' ? '设备离线：请重插 USB 线' : '',
    });
  } else {
    Object.assign(state.device, {
      online: false, serial: '', model: '', status: 'none', checkedAt: now(), wifiOn: null,
      note: '未检测到设备：请开启 USB 调试并用数据线连接',
    });
  }
  return state.device;
}

// ---------- 脚本执行 ----------
function runScript(label, args, opts = {}) {
  return new Promise((resolve) => {
    const env = Object.assign({}, process.env, { ADB, CACHE_DIR: path.join(ROOT, 'cache') });
    const p = spawn('bash', [path.join(SCRIPTS, label), ...args], {
      env, cwd: ROOT, windowsHide: true,
      detached: process.platform !== 'win32',
    });
    configProc = p;
    const sink = opts.logSink || ((line, level) => pushLog(line, level));
    const feed = opts.stdin;
    if (feed !== undefined && feed !== null) {
      try { p.stdin.write(feed + '\n'); } catch (_) {}
    }
    p.stdin.end();
    p.stdout.on('data', (d) => String(d).split(/\r?\n/).forEach((l) => sink(l, 'info')));
    p.stderr.on('data', (d) => String(d).split(/\r?\n/).forEach((l) => sink(l, 'warn')));
    p.on('close', (code) => resolve(code === 0));
    p.on('error', (e) => { sink(`执行 ${label} 出错：${e.message}`, 'error'); resolve(false); });
  });
}

// ---------- 省电设置（独立步骤，system / apps 两段） ----------
const powerState = (scope) => (scope === 'apps' ? state.powerApps : state.power);
function initPower(action, note = '', scope = 'system') {
  const st = powerState(scope);
  const total = scope === 'apps' ? 4 : 6;
  Object.assign(st, {
    status: 'running', action, log: [], progress: { current: 0, total },
    startedAt: now(), finishedAt: 0, note,
  });
}
function finishPower(ok, action, scope = 'system') {
  const st = powerState(scope);
  const label = scope === 'apps' ? '软件省电画像' : '省电画像';
  let status = ok ? 'done' : 'error';
  let note = ok ? (action === 'check' ? `全部符合${label}` : `${label}已应用`) : '执行失败，请查看日志';
  // check 发现不符合项是正常结果，不算执行失败
  if (!ok && action === 'check') { status = 'warn'; note = `有条目不符合${label}`; }
  Object.assign(st, { status, finishedAt: now(), note });
}
async function runPower(action, scope = 'system') {
  if (CLOUD_MODE) return { ok: false, error: '在线引导版无法操作设备：请在本机启动 node server.js 后使用本地向导' };
  if (!['apply', 'check', 'rollback'].includes(action)) return { ok: false, error: '未知省电操作' };
  if (!['system', 'apps', 'all'].includes(scope)) return { ok: false, error: '未知省电范围' };
  const st = powerState(scope);
  if (state.power.status === 'running' || state.powerApps.status === 'running') {
    return { ok: false, error: '省电设置正在执行中' };
  }
  initPower(action, '', scope);
  const dev = detectDevice();
  if (!dev.online) {
    Object.assign(st, { status: 'error', note: dev.note || '设备未连接', finishedAt: now() });
    pushPowerLog(`设备未就绪：${dev.note}`, 'error', st);
    return { ok: false, error: dev.note || '设备未连接' };
  }
  const serialArgs = dev.serial ? ['-s', dev.serial] : [];
  pushPowerLog(`▸ power.sh ${action} ${scope}（${dev.serial}）`, 'info', st);
  const ok = await runScript('power.sh', [action, scope, ...serialArgs], {
    logSink: (l, lv) => pushPowerLog(l, lv, st),
  });
  finishPower(ok, action, scope);
  // 核对发现不符合项属于正常结果，不是请求失败
  return { ok: action === 'check' ? true : ok };
}

// ---------- 配置执行 ----------
async function runConfigure(key, selected) {
  if (CLOUD_MODE) {
    return { ok: false, error: '在线引导版无法操作设备：请在本机启动 node server.js 后使用本地向导' };
  }
  if (state.config.status === 'running') return { ok: false, error: '配置正在进行中' };
  if (state.power.status === 'running' || state.powerApps.status === 'running') {
    return { ok: false, error: '省电设置正在执行中，请稍候' };
  }
  // 只有选中「回写 API Key」（Step 4）时才强制要 Key；
  // 省电/安装（Step 1/2/3）不依赖 Key，可独立执行。
  const needsKey = !selected || selected.includes(4);
  if (needsKey && (!key || typeof key !== 'string')) return { ok: false, error: '缺少 API Key' };

  const steps = [];
  const mark = (name, ok, note = '') => {
    steps.push({ name, ok, note });
    setStep(name, ok ? 'done' : 'fail');
  };
  const setStep = (name, status) => {
    const s = state.config.steps.find((x) => x.name === name);
    if (s) s.status = status;
  };

  state.config.status = 'running';
  state.config.steps = [
    { name: '系统省电', status: 'pending' },
    { name: '安装图墨桌面', status: 'pending' },
    { name: '安装微信读书', status: 'pending' },
    { name: '回写 API Key', status: 'pending' },
    { name: '软件省电', status: 'pending' },
  ];
  state.config.log = [];
  state.config.note = '';
  state.config.startedAt = now();
  state.config.finishedAt = 0;
  state.celebration.ready = false;
  state.celebration.at = 0;
  pushLog('开始配置…');

  const dev = detectDevice();
  if (!dev.online) {
    pushLog(`设备未就绪：${dev.note}`, 'error');
    state.config.status = 'error';
    state.config.finishedAt = now();
    return { ok: false, error: dev.note || '设备未连接' };
  }

  const serialArgs = dev.serial ? ['-s', dev.serial] : [];
  const want = (n) => !selected || selected.includes(n);

  // Step 1 系统省电（不依赖 App，先做；同时更新独立省电卡片）
  if (want(1)) {
    pushLog('▸ Step 1 系统省电（6 项，不依赖 App）');
    setStep('系统省电', 'running');
    initPower('apply', '由「执行配置」触发', 'system');
    const ok = await runScript('power.sh', ['apply', 'system', ...serialArgs], {
      logSink: (l, lv) => { pushPowerLog(l, lv, state.power); pushLog('[系统省电] ' + l, lv); },
    });
    finishPower(ok, 'apply', 'system');
    mark('系统省电', ok);
  } else { setStep('系统省电', 'skip'); }

  // Step 2 Tomo（install 会复用 download 缓存）
  if (want(2)) {
    pushLog('▸ Step 2 安装图墨桌面');
    setStep('安装图墨桌面', 'running');
    const ok = await runScript('tomo-deploy.sh', ['install', ...serialArgs]);
    mark('安装图墨桌面', ok);
  } else { setStep('安装图墨桌面', 'skip'); }

  // Step 3 微信读书
  if (want(3)) {
    pushLog('▸ Step 3 安装微信读书');
    setStep('安装微信读书', 'running');
    const ok = await runScript('weread-deploy.sh', ['install', ...serialArgs]);
    mark('安装微信读书', ok);
  } else { setStep('安装微信读书', 'skip'); }

  // Step 4 回写 Key —— 只经 stdin 传递
  if (want(4)) {
    pushLog('▸ Step 4 回写 API Key');
    setStep('回写 API Key', 'running');
    let apiNote = '';
    const ok = await runScript('weread-api.sh', ['--stdin', ...serialArgs], {
      stdin: key,
      logSink: (line, level) => {
        pushLog(line, level);
        if (/未连接到可上网的网络|连接中断|未看到成功文案/.test(line)) apiNote = line.trim();
      },
    });
    if (ok) {
      state.apiKeyConfigured = true;
      apiNote = '已获取（设备设置页显示：已填写）';
    } else {
      state.config.note = apiNote || 'Key 回写失败，设备已停留在配置页';
    }
    mark('回写 API Key', ok, apiNote);
  } else { setStep('回写 API Key', 'skip'); }

  // Step 5 软件省电（依赖上面装好的两款 App，放最后）
  if (want(5)) {
    pushLog('▸ Step 5 软件省电（4 项，App 后台 / 通知）');
    setStep('软件省电', 'running');
    initPower('apply', '由「执行配置」触发', 'apps');
    const ok = await runScript('power.sh', ['apply', 'apps', ...serialArgs], {
      logSink: (l, lv) => { pushPowerLog(l, lv, state.powerApps); pushLog('[软件省电] ' + l, lv); },
    });
    finishPower(ok, 'apply', 'apps');
    mark('软件省电', ok);
  } else { setStep('软件省电', 'skip'); }

  const allOk = steps.every((s) => s.ok);
  state.config.status = allOk ? 'done' : 'error';
  state.config.finishedAt = now();
  // 只有五步全部执行且全部成功才庆祝；单独回写 Key 不触发。
  if (allOk && steps.length === 5) {
    state.celebration.ready = true;
    state.celebration.at = now();
    pushLog('🎉 已配置完成，请尽情享受阅读时光吧。');
  }
  pushLog(allOk ? '✅ 全部完成' : '⚠️ 部分步骤失败，请查看上方日志');
  key = null;
  return { ok: allOk, steps, note: state.config.note };
}

// ---------- HTTP ----------
const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml', '.png': 'image/png', '.ico': 'image/x-icon',
};

function sendJson(res, code, obj) {
  const body = Buffer.from(JSON.stringify(obj));
  res.writeHead(code, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': body.length,
    'Cache-Control': 'no-store',
  });
  res.end(body);
}

function serveStatic(req, res, pathname) {
  let rel = decodeURIComponent(pathname);
  if (rel === '/' || rel === '') rel = '/index.html';
  const file = path.join(PUBLIC, path.normalize(rel).replace(/^([\\/])+/, ''));
  if (!file.startsWith(PUBLIC) || !STATIC_ALLOW.has(path.basename(file).toLowerCase())) {
    res.writeHead(403); res.end('forbidden'); return;
  }
  fs.readFile(file, (err, data) => {
    if (err) { res.writeHead(404); res.end('not found'); return; }
    res.writeHead(200, { 'Content-Type': MIME[path.extname(file).toLowerCase()] || 'application/octet-stream' });
    res.end(data);
  });
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (c) => {
      size += c.length;
      if (size > 64 * 1024) { reject(new Error('请求体过大')); req.destroy(); return; }
      chunks.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}
async function jsonBody(req) {
  const body = await readBody(req).catch(() => '{}');
  try { return JSON.parse(body); } catch (_) { return {}; }
}

const server = http.createServer(async (req, res) => {
  const u = new URL(req.url, `http://127.0.0.1:${PORT}`);
  const p = u.pathname;

  try {
    if (req.method === 'GET' && p === '/api/state') {
      ['tomo', 'weread'].forEach((key) => {
        if (downloadProcs[key]) readProgress(key);
      });
      if (now() - state.device.checkedAt > 2000) detectDevice();
      return sendJson(res, 200, {
        ok: true, cloudMode: CLOUD_MODE, downloadOverall: downloadOverall(),
        downloads: state.downloads, device: state.device, adb: state.adb,
        power: state.power, powerApps: state.powerApps, config: state.config,
        apiKeyConfigured: state.apiKeyConfigured, celebration: state.celebration,
        uptimeSec: Math.floor((now() - state.startedAt) / 1000),
      });
    }

    if (req.method === 'GET' && p === '/api/device') {
      return sendJson(res, 200, { ok: true, device: detectDevice(), adb: state.adb });
    }

    // adb 状态 / 一键安装
    if (req.method === 'GET' && p === '/api/adb/status') {
      if (!state.adb.installing && now() - state.device.checkedAt > 2000) detectDevice();
      return sendJson(res, 200, { ok: true, adb: state.adb, device: state.device, cloudMode: CLOUD_MODE });
    }
    if (req.method === 'POST' && p === '/api/adb/install') {
      const r = await installAdb();
      return sendJson(res, r.ok ? 200 : 500, r);
    }

    // 下载：start / start-all / pause / resume
    if (req.method === 'POST' && p === '/api/downloads') {
      const payload = await jsonBody(req);
      const r = handleDownloads(payload.action, payload.key);
      return sendJson(res, r.ok ? 200 : 400, r);
    }

    // 兼容旧前端的重试按钮
    if (req.method === 'POST' && p === '/api/retry-download') {
      const payload = await jsonBody(req);
      const r = handleDownloads('resume', payload.key);
      return sendJson(res, r.ok ? 200 : 400, r);
    }

    // 省电设置独立入口（scope: system 默认 / apps / all）
    if (req.method === 'POST' && p === '/api/power') {
      const payload = await jsonBody(req);
      const r = await runPower(payload.action || 'check', payload.scope || 'system');
      return sendJson(res, r.ok ? 200 : 500, r);
    }

    if (req.method === 'POST' && p === '/api/configure') {
      const payload = await jsonBody(req);
      const key = typeof payload.key === 'string' ? payload.key.trim() : '';
      const selected = Array.isArray(payload.steps) ? payload.steps : null;
      const needsKey = !selected || selected.includes(4);
      if (needsKey && !key) return sendJson(res, 400, { ok: false, error: '请填写 API Key' });
      const result = await runConfigure(key, selected);
      return sendJson(res, result.ok ? 200 : 500, result);
    }

    if (req.method === 'GET' && p === '/api/health') {
      return sendJson(res, 200, {
        ok: true, port: PORT, cloudMode: CLOUD_MODE,
        adb: ADB_NATIVE, adbInstalled: state.adb.installed,
      });
    }

    if (req.method === 'GET' || req.method === 'HEAD') {
      return serveStatic(req, res, p);
    }
    res.writeHead(405); res.end('method not allowed');
  } catch (e) {
    sendJson(res, 500, { ok: false, error: e.message });
  }
});

server.listen(PORT, HOST, () => {
  console.log(`S4 配置向导已启动: http://${HOST}:${PORT}`);
  console.log(`脚本目录: ${SCRIPTS}`);
  console.log(`adb: ${ADB_NATIVE}${CLOUD_MODE ? '（不可用，云端引导模式）' : ''}`);
  if (CLOUD_MODE) {
    console.log('云端模式：未检测到本机 adb，切换为纯引导（不下载、不操作设备）');
  } else {
    console.log('本机模式已就绪：请点击页面上的「开始下载」按钮触发下载');
  }
});

function shutdown() {
  try { configProc && killTree(configProc); } catch (_) {}
  Object.values(downloadProcs).forEach((p) => killTree(p));
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 1500).unref();
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);

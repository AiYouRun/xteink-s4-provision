---
name: "xteink-s4-provision"
agent_created: true
display_name: "阅星曈 S4 性能优化+常用软件"
display_name_en: "XTEINK S4 Performance & Essential Apps"
description: "对「阅星曈 S4」(XTEINK S4, Android 11 墨水屏设备) 做标准化配置与优化的一键编排，四步全幂等：① 应用省电设置 ② 安装最新版图墨桌面 Tomo ③ 安装最新版微信读书自用版 ④ 配置微信读书 API。当用户说「配置/初始化/部署/烧录/装配/优化一台 S4」「优化阅星曈」「给我的阅星曈安装微信读书」「给我的阅星曈安装图墨桌面」「帮阅星曈装微信读书/装图墨桌面/tomo」「给我的 S4 装个微信读书自用版」「给新设备做标准配置」「批量配置阅星曈设备」「装好 tomo 和微信读书」「配置微信读书 API」「把这台机器弄成标准样子」等时使用。用户说「配置向导网页」「给我一个 S4 配置页面」「打开 USB 调试指引」「扫码拿 API」等网页相关诉求时也用。也可单独执行其中某一步，例如只装微信读书或只装图墨桌面。仅适用于阅星曈 S4 / XTEINK S4 这类 adb 可达的安卓墨水屏设备。"
description_zh: "一键配置与优化阅星曈 S4 墨水屏设备：省电、装图墨桌面与微信读书自用版、回写微信读书 API Key，并附带本地实时网页向导。"
description_en: "One-click provisioning and optimization for XTEINK S4 e-ink devices: battery optimization, Tomo launcher and WeRead Eink install, WeRead API key setup, plus a local live web wizard."
examples_zh:
  - "配置我的阅星曈 S4"
  - "优化一下我的阅星曈"
  - "给我的阅星曈安装微信读书和图墨桌面"
examples_en:
  - "Provision my XTEINK S4"
  - "Optimize my XTEINK S4"
  - "Install WeRead Eink and Tomo launcher on my XTEINK"
version: "1.0.7"
author: "仿生紫棋梦电子泡沫"
---

# 阅星曈 S4 性能优化+常用软件

> 技能与配置向导页面作者：**仿生紫棋梦电子泡沫**

把一台已连接、已授权的 S4 配成标准状态。五步，全部幂等（已是最新则跳过）：**① 系统省电 → ② 装图墨桌面 → ③ 装微信读书 → ④ 回写 API Key → ⑤ 软件省电**。允许只跑其中某几步。

## 铁律

- **先确认设备在线**：`adb devices` 必须是 `device` 状态；`unauthorized` 就在手机上点「允许」；`offline` 就重插线。编排脚本会自动做这一步检查。
- **Wi-Fi 全程常开**：空白设备/省电画像可能把 Wi-Fi 关掉；每个阶段开始前都会 `svc wifi enable` + `settings put global wifi_on 1`。页面设备面板会显示 Wi-Fi 状态。
- **省电分两段（关键）**：系统省电（6 项 `settings`，不依赖 App）先做；软件省电（4 项 `appops`，针对微信读书 / Tomo）必须在两款 App 装好后做，否则设置会落空。`power.sh` 用 `system|apps|all` 区分，省略默认 `all`（向后兼容）；软件段会自动跳过未安装的包。
- **图墨桌面首次启动要授权 + 点完引导**：新装后由 `tomo-permissions.sh grant` 静默授予存储/位置/附近设备/蓝牙/通知、管理存储/修改系统设置/安装应用/使用情况访问/通知读取/无障碍，设为默认桌面并打开 Tomo；随后按界面文字自动点完首次引导（继续 → 下一步 → 完成 → 开始使用 → **我已了解（仅升级安装出现）** → 确定），直到出现主桌面。**全新安装没有「我已了解」更新说明页**，脚本按界面实际文字自适应，不会卡住。可用 `TOMO_KEEP_HOME=1` 跳过设默认桌面。
- **版本比对方可安装**：两个安装脚本自带版本比对，不要绕过它们手动 `adb install`。
- **自签名包不自动卸载**：微信读书自用版是自签名包，覆盖官方版需先卸载（会清数据）。脚本遇签名不符只报错，卸载决定必须交用户。
- **API Key 敏感**：不回显明文、不写进文件/日志/笔记；用 `--stdin` 或 `WEREAD_API_KEY` 传入，避免出现在命令行与进程列表。
- **UI 坐标必须用 uiautomator 真实 bounds**：设备物理分辨率 **480×800**（截图常被显示成 480×960，按截图比例点会落到屏幕外）。所有点击都从 `uiautomator dump` 的 `bounds` 取中心，绝不写死像素。tomo 0.7.0 已复核：设置页可直接 `am start -n com.astraabove.tomo/.SettingsActivity` 拉起，「图墨桌面设置」卡片在底部 `[108,696][400,724]` 可见，点进去「微信读书 API」在第一屏 `[20,367][344,395]`；若遇改版翻屏，脚本保留 swipe 兜底。
- **安装包用完即删**：下载到设备 `/sdcard/Download`，装完删除（与用户既定偏好一致；`KEEP_APK=1` 可保留）。

## 脚本一体化布局

所有脚本都在本技能 `scripts/` 下，自定位（`BASH_SOURCE`），整目录拷走即可用；`scripts/lib.sh` 统一 adb 路径、`-s` 传参与日志。

```
scripts/
├── provision.sh       一键编排入口（推荐）
├── lib.sh             公共函数
├── power.sh           省电 apply/check/rollback（scope: system / apps / all）
├── tomo-deploy.sh     Tomo 版本比对 + 安装（安装后授权 + 自动走完首次引导）
├── tomo-permissions.sh 图墨桌面首次启动：静默授权 / 设默认桌面 / 自动点完引导（guide）
├── weread-deploy.sh   微信读书自用版哈希比对 + 安装
└── weread-api.sh      微信读书 API Key 写入（UI 自动化）
```

变量：`ADB` 可显式覆盖；不设时由 `lib.sh` 自动查找（技能目录 `platform-tools/` → 用户主目录 → PATH）。多设备用 `-s <序列号>`，四个脚本都支持。

两个部署脚本还支持 `download` 纯下载模式（不依赖设备在线、写进度文件、保留缓存），`install` 会自动复用缓存：

```bash
PROGRESS_FILE=/path/progress.json bash "$S/tomo-deploy.sh" download
PROGRESS_FILE=/path/progress.json bash "$S/weread-deploy.sh" download
```

## 用法 0 · 网页配置向导（首选）

**用户触发本技能时，默认就应该把这套本地实时向导跑起来**——它面向终端用户，能真实下载、检测设备、省电、回写 Key，比命令行流程更直观。整套代码就在本技能 `web/` 目录（server.js + public/），**不依赖任何硬编码路径，拷到哪台电脑都能用**。

### 启动（技能执行的第一步）

```bash
# 在本技能根目录执行；自动找 Node、起服务、开浏览器
bash start.sh          # Git Bash / macOS / Linux；Windows 可直接双击 start.cmd
# 自定义端口：bash start.sh 8888
```

启动后浏览器打开 `http://127.0.0.1:8765`；服务只监听 127.0.0.1，数据不出本机。若前端提示"本地服务未启动"，说明没走 start 脚本，手动 `node web/server.js 8765` 亦可。

页面顶部是**竖排、每行一个**的步骤状态条，按执行顺序：**下载安装包 → 设备连接 → 省电设置 → 获取 API Key → 执行回写**（下载置顶且第 1 行内联「开始下载」按钮）；五步向导：① USB 调试图文指引 + 设备检测 → ② 手动触发双 APK 并行下载（可暂停/继续，显示作者与来源网页）→ ③ 省电设置独立步骤（应用/核对/恢复，逐步进度）→ ④ 跳转微信读书扫码取 Key → ⑤ 网页内回填 Key 自动回写设备。

**下载不会自动开始**：用户点第 1 行「开始下载」或第 2 步每行按钮才触发；不点则不下载。暂停/继续基于 `curl -C -` 断点续传。

### 关键实现点

- `web/server.js`：Node 原生零依赖后端。按点击触发 `download`，进度写 `web/.runtime/*.json`；`/api/state` 供前端轮询（设备检测间隔 2 秒）；`/api/downloads` 管下载；`/api/power` 单独执行省电（`{action, scope}`，scope=system/apps，两段状态 `power`/`powerApps` 分开）；`/api/configure` 执行五步（选 `steps:[2,3]` 只装两款 App、不回写 Key，供下载卡「开始安装」用）；`/api/adb/status` + `/api/adb/install` 管 adb 缺失兜底。
- **adb 路径自适应**：`resolveAdb()` 按「`ADB` 环境变量 → 技能目录 `platform-tools/` → 用户主目录 `platform-tools/` → PATH」动态查找，bash 侧 `lib.sh` 同策略；Node 调用须用原生绝对路径（Git Bash 的 `/c/...` 会 ENOENT），传给 bash 脚本时再转回 `/c/...`。**没有任何用户名/路径硬编码**。
- **本机缺 adb 的预案**：缺 adb 时页面弹提示并提供「自动安装 adb」；`POST /api/adb/install` 从 Google 官方按平台下载 platform-tools（约 8 MB）→ 解压到技能目录 `platform-tools/` → 动态更新 `ADB`/`ADB_NATIVE`；实测下载+解压+可执行链路 OK。注意 `downloadToFile` 必须 `ws.write(c)` 并做背压，漏写会得到 0 字节文件。
- **Key 安全**：网页输入的 Key 只在内存中，经 stdin 管道喂给 `weread-api.sh --stdin`，不写文件/日志/响应，不进 argv。
- **Key 写入的坑（真机实测）**：S4 默认 PinyinIME 会把 `_`、`.` 等当单词分隔触发句首自动大写，把 `aB3_xY9` 写成 `aB35xY9`，大小写敏感的 Key 直接作废。`weread-api.sh` 现改为：输入前临时切到 **LatinIME** 并关 `auto_caps`/`auto_replace`，用 `input text` 整串一次写入（等效粘贴、不逐字符往返），写完恢复原 IME 与设置。**不要**用 `input keyevent` 逐字符拼符号——该机 SHIFT 组合在连续 keyevent 中不稳定，`_` 会变 `5`。清空旧 Key 用一条 `input keyevent KEYCODE_MOVE_END` + 150 个 DEL（合并成一条命令，避免旧版 shell 循环 60 次 `input` 的卡顿）。真实 `wrk-` 开头 Key 已在真机完整跑通。
- **联网硬校验（仅 Key 步骤）**：`weread-api.sh` 先进入「微信读书 API」页，再检查 `wlan0` 有 IPv4 且 `ping -c 1 -W 2 223.5.5.5` 通；只打开 Wi‑Fi 开关但没连上可上网的网络时退出码 7，**设备停在 API 页**，不输入、不点应用、不回桌面。网页 Step 4 有明确说明，Step 5 显示失败原因。
- **成功判据与回桌面**：点「应用」后回到「图墨桌面设置」页，只有读到 `pref_value = 已填写` 才打印成功文案并执行 `KEYCODE_HOME`；未成功就**停留在配置页**（退出码 6），方便目视排查。输入框文本会被脱敏，不能用回读 Key 当判据。设备侧「应用」按钮文字仍为「应用」，**不会**变成「已获取」；网页 Step 4 下方的「开始配置 →」按钮在回写成功后变为「已获取」，状态栏同步显示「已获取」。
- **完成庆祝**：五步全部执行且全部成功后，页面从左右两侧向中间喷发烟花，并弹出「已配置完成，请尽情享受阅读时光吧。」与署名「小红书@仿生紫棋梦电子泡沫」；单独只回写 Key 不触发。
- **入口路径**：`am start -n com.astraabove.tomo/.SettingsActivity` 直达 Tomo 设置首页（不必从系统桌面第一页慢慢找），再点 `settings_desktop_card` → 文本「微信读书 API」。若启动落错页，会回退到 `LauncherActivity` 并按文字「设置」再进。
- **独立执行**：`/api/configure` 的 `steps` 数组可只执行某几步（如 `[2]` 只装 Tomo、`[1]` 只系统省电、`[5]` 只软件省电）；只有选中 Step 4（回写 Key）时才校验 Key，`{"steps":[2,3]}` 无需 Key。下载卡右上角「开始安装」用的就是 `steps:[2,3]`。第 6 卡（页面最后一张，编号 ⑥）右上角与页面底部悬浮条各有一个「全部执行」，共用同一逻辑：先按顺序校验下载/设备/Key，再统一执行五步；悬浮条常显当前状态一句话（设备/下载/系统省电/Key/软件省电），并在整条正中显示作者署名「小红书@仿生紫棋梦电子泡沫」（宽屏用绝对定位居中，窄屏换行后同样居中且行距收紧到 4px）。
- 前端 `web/public/`（index.html/style.css/app.js）；第 2 步每行按钮按状态切换「开始下载/暂停/继续/重试」，并显示作者与来源（图墨桌面：**ANDYC15** / astraabove.com；微信读书自用版：**OctoberRain** / 原始网页 `https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink`，页面只显示这一个链接）。技能与页面作者为 **仿生紫棋梦电子泡沫**，页面页脚署名。注意 `Mosley-Z/WereadMoji` 是「微读墨记」统计助手，不是自用版本体。
- 第 1 步设备面板显示「最近检测时间 + 每 2 秒刷新」、Wi-Fi 开关状态（关时标注「执行时自动打开」）和可展开的 `adb devices` 原始输出；`status:none` 且原始输出为空即设备未连接（不是同步故障）。
- 省电拆成两张卡片：**第 3 步「系统省电设置」**（6 项 settings 进度，不依赖 App）：右上角「立即省电」可独立「应用/核对/恢复」；**第 5 步「软件省电设置」**（4 项 appops 进度，App 装好后执行）：同样有「立即省电」与独立「应用/核对/恢复」。两张卡片的 `check` 发现不符合项显示黄色提醒（不是失败）；`ignore` 是静默拒绝（应用感知不到），折叠说明只在第 5 卡。页面卡片顺序为 ① 系统省电 ② Tomo ③ 微信读书 ④ Key ⑤ 软件省电 ⑥ 执行与结果（全部执行），「执行与结果」必须排最后。
- 锁屏超时目标值按实机为 **600000（10 分钟）**，apply 与 rollback 原值一致。
- **下载循环坑（真机实测）**：本环境 HTTP 代理对 HEAD 只回 `200 Connection Established`，拿不到 `content-range`；`tomo-deploy.sh` 已改为用带 `Range: bytes=0-0` 的 GET 抓响应头取真实大小，并加「文件 >1MB 且连续 2 轮不增长即视为完成」兜底，避免 `REMOTE_SIZE` 为空导致下载循环白跑 20 轮（曾表现为进度停在「下载 14」卡死）。
- `.gitignore` 必须排除 `.git/`，否则重打包会把提交历史打进分发包。
- 微信读书下载若走备用源，页面进度文案会带「备用站」标记，便于确认当前用的源。
- **Step 4 双按钮**：`btnConfirmKey`「确认填写」是纯本地反馈（只告诉用户 Key 已收到，`keyConfirmed=true`，不请求后端、不碰设备，点后变「已确认」）；`btnConfigure`「配置」才真正写入设备，状态从「配置」→「已配置」（`renderApiKeyButton` 按 `apiKeyConfigured && !apiKeyDirty && !offlineMode` 判定）。改动输入框会重置 `keyConfirmed` 并要求重新确认；成功后清空输入框并复位两个状态。离线/`file://` 模式下两个按钮都禁用。
- **每卡只执行本卡操作**：Step 4「配置」按钮 POST `{ key, steps: [4] }`，只回写 Key（不再连带省电/安装）；全流程归第 6 卡（最后一张）「全部执行」与底部悬浮条，它们 POST `{ key }` 不带 steps 跑全五步。Mac/Windows 单步校验同理。

### 分享给别人

把整个技能目录打包（排除 `cache/`、`web/.runtime/`、`platform-tools/`）发给对方，对方放到 `~/.claude/skills/` 或 `~/.workbuddy/skills/`，执行技能即按 `bash start.sh` 起本地实时向导。**没有静态/在线版**——因为操作设备必须用本机 adb，云端天生做不到。

- **frontmatter 所有字符串值必须加双引号**：WorkBuddy 技能市场用 Go YAML 解析，未加引号的值里只要出现英文冒号+空格（如 `description_en: ... devices: battery...`）就会报 `yaml: line 7: mapping values are not allowed in this context`。`version`、`author`、`display_name*` 等同样加引号，`agent_created: true` 保持布尔。每次改完 frontmatter 都要检查引号闭合。
- **`examples_zh` / `examples_en` 各最多 3 条**：WorkBuddy 技能市场会校验数量，超过报「examples_zh 最多 3 个示例，当前 N 个」。更多触发语写进 `description` / `description_zh` / `description_en` 的自由文本里，这里只留 3 条最典型的（配置/优化、装两款 App），不受限制。
- **WorkBuddy 技能市场上传包必须是两级目录**（根目录 / 二级目录 / 文件，三层以内）。源码树里的 `web/public/` 是三级，上传会报「目录层级超限」。分发包已把 `web/public/*` 提升为 `web/*`：保留 `.claude-plugin/`、`scripts/`、`web/` 三个二级目录，页面文件直接放 `web/` 下；`web/server.js` 会按 `web/public` 是否存在自动选择静态目录，并用 `STATIC_ALLOW` 白名单防止扁平模式下暴露 `server.js`、`package.json`。已实测：解压后 `node web/server.js 8766` 正常，`/` `/app.js` `/style.css` 均为 200，`/server.js` `/package.json` 为 403。

## 用法 A · 一键编排（推荐）

```bash
S="$(cd "$(dirname "$0")" && pwd)/scripts"       # 或在技能根目录：S=./scripts
bash "$S/provision.sh" --dry-run                 # 先预演，不碰设备
bash "$S/provision.sh"                            # 五步全跑，交互提示输入 Key（不回显）
bash "$S/provision.sh" --only 1,2                 # 只跑系统省电 + Tomo
bash "$S/provision.sh" --skip 4                   # 不配 API Key（其余步骤照跑）
bash "$S/provision.sh" -s <序列号> --keep-going   # 指定设备，失败也继续
printf '%s\n' "$KEY" | bash "$S/provision.sh" --api-key-stdin   # Key 走管道，最适合脚本调用
```

编排脚本会：校验设备在线 → 核对型号 → 逐步执行 → 汇总每步结果（完成/跳过/失败/预演）；默认遇错即停，`--keep-going` 可继续。

## 用法 B · 单步执行

### Step 0 · 连接确认

```bash
# ADB 不设则由 lib.sh 自动查找；需要显式指定时：ADB=/path/to/adb
adb devices -l
adb shell getprop ro.product.model      # 应为 S4
```

非 `device` 状态则停下，按铁律提示用户处理。

### Step 1 · 系统省电（6 项，不依赖 App）

```bash
bash "$S/power.sh" apply system [-s SERIAL]    # 应用系统画像（幂等）
bash "$S/power.sh" check system [-s SERIAL]    # 核对，退出码 0=全部符合
bash "$S/power.sh" rollback system [-s SERIAL] # 恢复系统原始值
```

### Step 5 · 软件省电（4 项，App 装好后做）

```bash
bash "$S/power.sh" apply apps [-s SERIAL]      # 应用软件画像（未装的 App 自动跳过）
bash "$S/power.sh" check apps [-s SERIAL]      # 核对
bash "$S/power.sh" rollback apps [-s SERIAL]   # 恢复 appops 原始值
# 省略 scope = all（系统+软件一起），向后兼容：
bash "$S/power.sh" check all [-s SERIAL]
```

画像内容：定位关、`wifi_sleep_policy=0`、锁屏 120s、低电量阈值 20、`wifi_scan_throttle_enabled=1`、
Doze 常量 `inactive_to=300000,...`；应用层限制微信读书后台运行/通知、Tomo 通知。
原始值（回滚目标）：定位 3、WiFi 休眠 2、锁屏 300000，低电量阈值/Doze/扫描节流删除回默认，appops 回 `default`。

> **蓝牙无法用 adb 关闭**（本构建缺 `BLUETOOTH_ADMIN`，`svc bluetooth` 会被 SIGKILL）。提示用户手动关：设置 → 蓝牙。

### Step 2 · 图墨桌面 Tomo

```bash
bash "$S/tomo-deploy.sh" check   [-s SERIAL]
bash "$S/tomo-deploy.sh" install [-s SERIAL]
```

- 自动：抓 `astraabove.com/usetomo/` 最新版 → 与设备 `versionName` 比对 → 不一致才下载（断点续传）→ push 到 `/sdcard/Download` → `adb install` → 删包。
- **首次启动处理**：`install` 模式在**安装完成之后**调用 `tomo-permissions.sh grant`，把存储/位置/附近设备/蓝牙/通知、管理存储/修改系统设置/安装应用/使用情况访问/通知读取/无障碍补齐，设为默认桌面、打开 Tomo，并自动走完 V0.7.0 的 6 步首次引导；已是最新版本也会执行，确保空白设备可用。
- **首次引导实测按钮**（按界面文字识别 + `uiautomator` bounds 取中心点击，不写死坐标）：欢迎页「继续」→ 1/2 桌面布局「下一步」（默认网格）→ 2/2 小组件「完成」（默认开启）→「桌面已调整 / 开始使用」→ 更新说明「我已了解」→ 小组件长按提示「确定」。最终应看到含「书架 / 文件 / 微信读书」的主桌面。
- 单独补点引导：`bash "$S/tomo-permissions.sh" guide [-s SERIAL]`（只处理当前页，不重新打开 App）。注意截图缩放比例可能与 `wm size` 不同，必须用真实 bounds；设备物理分辨率为 480×800。
- 见到 `版本一致，跳过` 即已是最新。

### Step 3 · 微信读书自用版

```bash
bash "$S/weread-deploy.sh" check   [-s SERIAL]
bash "$S/weread-deploy.sh" install [-s SERIAL]
```

- 自动：读 GitHub `Mosley-Z/release-asset-store` 最新 `update.json` → 取 `apkSha256` → 设备 `sha256sum base.apk` 比对 → 不一致才下载（下载后校验 sha256）→ 安装 → 删包。
- **备用下载源（已实现）**：主源 `update.json` 连续 2 次拿不到时，自动切到 `https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink`，从页面里挑最新的 `weread-eink-<版本>.apk`，直链必须拼 `?sharecode=YUYKP7MDMH`（不带会 403）。备用页不提供 sha，脚本内置已知版本哈希（3.9 = `56c8f8ba…`，3.8 = `d49bc498…`），新版本只做大小校验并打印实得 sha。用 `UPD_URL_OVERRIDE=http://127.0.0.1:1/x` 可强制走备用分支自测。
- 来源辨析：`release-asset-store` 的 `update.json` 里 `versionName=5.4` 是**插件**版本，`apkVersionName=3.9` 才是完整包版本；页面 `https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink` 的「下载最新版 · 自用 V3.9」（`apk/weread-eink-3.9.apk`，130472767 字节 / 约 124 MiB / 内核 2.1.2）就是同一个包。`Mosley-Z/WereadMoji` 仓库是「微读墨记」阅读统计助手（包名 `com.inkread.weekread`），**不是**自用版本体。作者：**OctoberRain**。
- ⚠️ 设备 `versionName` 永远是内核 **2.1.2**，别被它骗；真实版本以**整体 APK 哈希**为准。当前最新：**V3.9 / 插件 5.4 / sha256 `56c8f8baf7ccdb84b48fa2f519edf7ae18120d1fbe95b5a0fe4c9dae41882968`**；上一版 V3.8 / 插件 5.3 = `d49bc498d3097b81f56fbf618904cb8c9734b021e24e1a7eb09463a5d4a129fa`。
- 核验命令（用户怀疑没装上新版时用）：
  ```bash
  P=com.tencent.weread.eink
  A=$(adb shell pm path $P | sed -n 's/^package://p' | head -1)
  adb shell "sha256sum '$A'"          # 与上面的 V3.9 哈希比对
  adb shell "stat -c %s '$A'"          # 应为 130472767
  ```
  2026-11-29 实测：设备哈希 `56c8f8ba…`、大小 130472767，与页面当天上午更新的 V3.9 完整包一致。

### Step 4 · 配置微信读书 API

前提：tomo 已安装且是当前桌面。需要用户的微信读书 API Key（来自 `weread.qq.com/r/weread-skills`）。

**先向用户索取 Key**，说明：会以明文输入设备输入框，但不会在对话中回显、不写入任何文件；推荐走管道传入。

```bash
printf '%s\n' "$KEY" | bash "$S/weread-api.sh" --stdin [-s SERIAL]
# 或：WEREAD_API_KEY="$KEY" bash "$S/weread-api.sh" [-s SERIAL]
```

脚本用 UI 自动化按 id 取坐标完成：保持 Wi-Fi → 补权限 → 唤醒屏幕 → 打开 `SettingsActivity` → 点 `settings_desktop_card` → 点「微信读书 API」行 → 聚焦 `weread_key` 清空输入 → 切 LatinIME 整串输入 → 点 `weread_apply` → 回到设置页确认 `pref_value = 已填写` → **只有成功后才回桌面**。

若脚本退出码 6：说明未看到「已填写」，设备会停在配置页，请目视确认后再重试；不要强行回桌面。
若脚本退出码 7：设备 Wi‑Fi 已打开但未连上可上网的网络，脚本停在「微信读书 API」页且不会输入 Key；请先在设备上连好 Wi‑Fi 再重试。网页会在 Step 4 提示该前提，并在 Step 5 显示失败原因。
自测“未连网”场景可设 `WEREAD_NET_CHECK_HOST=192.0.2.1`（TEST-NET，必然不通）后执行回写脚本，正常使用时不要设置。

## 从零验证记录（2026-11-29 · 卸载两个 App 后完整重跑）

一次性卸载 `com.astraabove.tomo` + `com.tencent.weread.eink`，确认设备归零后从头跑 1→5 步：

| 步骤 | 结果 | 备注 |
|------|------|------|
| 1 系统省电 | 6/6 | 蓝牙仍须手动关（本构建无 adb 权限） |
| 2 图墨桌面 | 0.7.0 | 自动点完引导，直达主桌面 |
| 3 微信读书 | 设备 `versionName=2.1.2` | 发布包标 V3.9，两者不同属正常 |
| 4 API Key | 设置页「已填写」 | 成功后回桌面 |
| 5 软件省电 | 4/4 | 四项 appops 均 ignore |

最终 `power.sh check all` **10/10 全绿**，屏幕停在含「书架 / 文件 / 微信读书」的主桌面。

### 本轮踩过的坑（均已固化）

1. **截图比例 ≠ 真实分辨率**：截图看着像 480×960，`wm size` 实为 **480×800**。按截图比例点「继续」会落到屏幕外。所有点击改成读 `uiautomator dump` 的 `bounds` 取中心。
2. **引导步数不固定**：全新安装只有 5 步（**没有**「我已了解」更新说明页），升级安装才有第 6 步。脚本按页面文字循环识别，点无可点即停，不假设固定步数。
3. **授权必须在安装之后**：旧版在 `tomo-deploy.sh install` 开头就 `grant`，实际只授权了旧包；已移到安装完成后的 `post_install()`，且「版本一致跳过」分支同样调用，空白设备同版本也能走完引导。
4. **代理拦截 HTTP 头**：本机代理把 astraabove.com 的 Range GET 和普通 GET 响应头全拦成 `200 Connection Established`，Content-Range / Content-Length 都拿不到。图墨 APK 下载靠「>1MB 且连续 2 轮不增长」兜底判定完成；网页在 `total=0` 时显示已下载字节，不再显示空白百分比。
5. **`wc -c` 遇不存在文件会报 bash 重定向错**：`2>/dev/null` 拦不住重定向建立阶段的失败。统一改成 `[ -f "$file" ] && wc -c < "$file" || echo 0`。
6. **设置页入口已复核**：可直接 `am start -n com.astraabove.tomo/.SettingsActivity`；「图墨桌面设置」卡片位于屏幕底部 `[108,696][400,724]`、无需翻屏，点进去「微信读书 API」在第一屏 `[20,367][344,395]`。脚本仍保留 swipe 兜底以应对改版。

## 完成后自检

- Step 2 / 3 以 `版本一致` 或 `✅` / `已是最新` 结尾
- `bash "$S/power.sh" check all` 退出码 0（或分别 check system / check apps）
- Step 4 后重进微信读书 API 页确认「已填写」
- 可选核对：
  ```bash
  adb shell dumpsys package com.astraabove.tomo | grep versionName
  adb shell dumpsys package com.tencent.weread.eink | grep versionName    # 恒为 2.1.2，仅供参考
  ```

## 回滚 / 排错

- 省电改动一键回滚：`bash "$S/power.sh" rollback all [-s SERIAL]`（或只回滚 `system` / `apps`；旧的 `s4-power-rollback.ps1` 逻辑已并入，回滚后建议重启设备）
- 通用诊断命令见笔记《阅星曈S4 ADB调试与省电调优记录》第九节
- 卸载任一 app 都会清数据，谨慎；微信读书自用版卸载会丢本地阅读记录
- 升级 tomo 大版本后重新抓一次 UI dump 核对控件 id（0.7.0 已复核通过，见「从零验证记录」）

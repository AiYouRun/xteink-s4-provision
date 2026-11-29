---
name: xteink-s4-provision
agent_created: true
display_name: 阅星曈 S4 标准化配置
display_name_en: XTEINK S4 Provisioning
description: "对「阅星曈 S4」(XTEINK S4, Android 11 墨水屏设备) 做标准化配置与优化的一键编排，四步全幂等：① 应用省电设置 ② 安装最新版图墨桌面 Tomo ③ 安装最新版微信读书自用版 ④ 配置微信读书 API。当用户说「配置/初始化/部署/烧录/装配/优化一台 S4」「优化阅星曈」「给我的阅星曈安装微信读书」「给我的阅星曈安装图墨桌面」「帮阅星曈装微信读书/装图墨桌面/tomo」「给我的 S4 装个微信读书自用版」「给新设备做标准配置」「批量配置阅星曈设备」「装好 tomo 和微信读书」「配置微信读书 API」「把这台机器弄成标准样子」等时使用。用户说「配置向导网页」「给我一个 S4 配置页面」「打开 USB 调试指引」「扫码拿 API」等网页相关诉求时也用。也可单独执行其中某一步，例如只装微信读书或只装图墨桌面。仅适用于阅星曈 S4 / XTEINK S4 这类 adb 可达的安卓墨水屏设备。"
description_zh: 一键配置与优化阅星曈 S4 墨水屏设备：省电、装图墨桌面与微信读书自用版、回写微信读书 API Key，并附带本地实时网页向导。
description_en: One-click provisioning and optimization for XTEINK S4 e-ink devices: battery optimization, Tomo launcher and WeRead Eink install, WeRead API key setup, plus a local live web wizard.
examples_zh:
  - "配置我的阅星曈 S4"
  - "优化一下我的阅星曈"
  - "给我的阅星曈安装微信读书"
  - "给我的阅星曈安装图墨桌面"
  - "给新设备装图墨桌面和微信读书"
  - "打开 S4 配置向导网页"
examples_en:
  - "Provision my XTEINK S4"
  - "Optimize my XTEINK S4"
  - "Install WeRead Eink on my XTEINK"
  - "Install Tomo launcher on my XTEINK"
  - "Install Tomo launcher and WeRead on a new device"
  - "Open the S4 setup wizard web page"
version: 1.0.2
author: 仿生紫棋梦电子泡沫
---

# 阅星曈 S4 标准化配置

> 技能与配置向导页面作者：**仿生紫棋梦电子泡沫**

把一台已连接、已授权的 S4 配成标准状态。五步，全部幂等（已是最新则跳过）：**① 系统省电 → ② 装图墨桌面 → ③ 装微信读书 → ④ 回写 API Key → ⑤ 软件省电**。允许只跑其中某几步。

## 铁律

- **先确认设备在线**：`adb devices` 必须是 `device` 状态；`unauthorized` 就在手机上点「允许」；`offline` 就重插线。编排脚本会自动做这一步检查。
- **Wi-Fi 全程常开**：空白设备/省电画像可能把 Wi-Fi 关掉；每个阶段开始前都会 `svc wifi enable` + `settings put global wifi_on 1`。页面设备面板会显示 Wi-Fi 状态。
- **省电分两段（关键）**：系统省电（6 项 `settings`，不依赖 App）先做；软件省电（4 项 `appops`，针对微信读书 / Tomo）必须在两款 App 装好后做，否则设置会落空。`power.sh` 用 `system|apps|all` 区分，省略默认 `all`（向后兼容）；软件段会自动跳过未安装的包。
- **图墨桌面首次启动要授权**：新装后由 `tomo-permissions.sh grant` 静默授予存储/位置/附近设备/蓝牙/通知、管理存储/修改系统设置/安装应用/使用情况访问/通知读取/无障碍，设为默认桌面并打开 Tomo；弹窗按文字自动点掉。可用 `TOMO_KEEP_HOME=1` 跳过设默认桌面。
- **版本比对方可安装**：两个安装脚本自带版本比对，不要绕过它们手动 `adb install`。
- **自签名包不自动卸载**：微信读书自用版是自签名包，覆盖官方版需先卸载（会清数据）。脚本遇签名不符只报错，卸载决定必须交用户。
- **API Key 敏感**：不回显明文、不写进文件/日志/笔记；用 `--stdin` 或 `WEREAD_API_KEY` 传入，避免出现在命令行与进程列表。
- **UI 坐标随版本变**：API 配置走 UI 自动化，按 `resource-id` 动态取坐标；tomo 控件目前在 0.6.3 实测通过，0.7.0 待复核，大版本升级后先确认控件仍存在再点。
- **安装包用完即删**：下载到设备 `/sdcard/Download`，装完删除（与用户既定偏好一致；`KEEP_APK=1` 可保留）。

## 脚本一体化布局

所有脚本都在本技能 `scripts/` 下，自定位（`BASH_SOURCE`），整目录拷走即可用；`scripts/lib.sh` 统一 adb 路径、`-s` 传参与日志。

```
scripts/
├── provision.sh       一键编排入口（推荐）
├── lib.sh             公共函数
├── power.sh           省电 apply/check/rollback（scope: system / apps / all）
├── tomo-deploy.sh     Tomo 版本比对 + 安装（安装后自动授权并打开桌面）
├── tomo-permissions.sh 图墨桌面首次启动：静默授权 / 设默认桌面 / 自动点弹窗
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
- **独立执行**：`/api/configure` 的 `steps` 数组可只执行某几步（如 `[2]` 只装 Tomo、`[1]` 只系统省电、`[5]` 只软件省电）；只有选中 Step 4（回写 Key）时才校验 Key，`{"steps":[2,3]}` 无需 Key。下载卡右上角「开始安装」用的就是 `steps:[2,3]`。第 5 卡右上角与页面底部悬浮条各有一个「全部执行」，共用同一逻辑：先按顺序校验下载/设备/Key，再统一执行五步；悬浮条常显当前状态一句话（设备/下载/系统省电/Key/软件省电）。
- 前端 `web/public/`（index.html/style.css/app.js）；第 2 步每行按钮按状态切换「开始下载/暂停/继续/重试」，并显示作者与来源（图墨桌面：**ANDYC15** / astraabove.com；微信读书自用版：**OctoberRain** / 原始网页 `https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink`，页面只显示这一个链接）。技能与页面作者为 **仿生紫棋梦电子泡沫**，页面页脚署名。注意 `Mosley-Z/WereadMoji` 是「微读墨记」统计助手，不是自用版本体。
- 第 1 步设备面板显示「最近检测时间 + 每 2 秒刷新」、Wi-Fi 开关状态（关时标注「执行时自动打开」）和可展开的 `adb devices` 原始输出；`status:none` 且原始输出为空即设备未连接（不是同步故障）。
- 省电拆成两张卡片：**第 3 步「系统省电设置」**（6 项 settings 进度，不依赖 App）：右上角「立即省电」可独立「应用/核对/恢复」；**第 6 步「软件省电设置」**（4 项 appops 进度，App 装好后执行）：同样有「立即省电」与独立「应用/核对/恢复」。两张卡片的 `check` 发现不符合项显示黄色提醒（不是失败）；`ignore` 是静默拒绝（应用感知不到），折叠说明只在第 6 卡。
- 锁屏超时目标值按实机为 **600000（10 分钟）**，apply 与 rollback 原值一致。
- **下载循环坑（真机实测）**：本环境 HTTP 代理对 HEAD 只回 `200 Connection Established`，拿不到 `content-range`；`tomo-deploy.sh` 已改为用带 `Range: bytes=0-0` 的 GET 抓响应头取真实大小，并加「文件 >1MB 且连续 2 轮不增长即视为完成」兜底，避免 `REMOTE_SIZE` 为空导致下载循环白跑 20 轮（曾表现为进度停在「下载 14」卡死）。
- `.gitignore` 必须排除 `.git/`，否则重打包会把提交历史打进分发包。
- 微信读书下载若走备用源，页面进度文案会带「备用站」标记，便于确认当前用的源。

### 分享给别人

把整个技能目录打包（排除 `cache/`、`web/.runtime/`、`platform-tools/`）发给对方，对方放到 `~/.claude/skills/` 或 `~/.workbuddy/skills/`，执行技能即按 `bash start.sh` 起本地实时向导。**没有静态/在线版**——因为操作设备必须用本机 adb，云端天生做不到。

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
- **首次启动处理**：`install` 模式会先 `tomo-permissions.sh grant`，把存储/位置/附近设备/蓝牙/通知、管理存储/修改系统设置/安装应用/使用情况访问/通知读取/无障碍补齐，设为默认桌面、打开 Tomo 并自动点掉常见首次弹窗；已是最新版本也会执行，确保空白设备可用。
- 见到 `版本一致，跳过` 即已是最新。

### Step 3 · 微信读书自用版

```bash
bash "$S/weread-deploy.sh" check   [-s SERIAL]
bash "$S/weread-deploy.sh" install [-s SERIAL]
```

- 自动：读 GitHub `Mosley-Z/release-asset-store` 最新 `update.json` → 取 `apkSha256` → 设备 `sha256sum base.apk` 比对 → 不一致才下载（下载后校验 sha256）→ 安装 → 删包。
- **备用下载源（已实现）**：主源 `update.json` 连续 2 次拿不到时，自动切到 `https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink`，从页面里挑最新的 `weread-eink-<版本>.apk`，直链必须拼 `?sharecode=YUYKP7MDMH`（不带会 403）。备用页不提供 sha，脚本内置已知版本哈希（3.8 = `d49bc498…`），新版本只做大小校验并打印实得 sha。用 `UPD_URL_OVERRIDE=http://127.0.0.1:1/x` 可强制走备用分支自测。
- 来源辨析：`release-asset-store` 最新 release（3.8-5.3）里的 `package-3.8.apk`（130394707 字节，sha256 `d49bc498…`）**就是**自用版完整包，设备已装包的 sha256 与之完全一致；页面下载页 `https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink` 提供 `apk/weread-eink-3.8.apk`（V3.8 / 内核 2.1.2 / 约 124 MiB），与它是同一个自用版。`Mosley-Z/WereadMoji` 仓库是「微读墨记」阅读统计助手（包名 `com.inkread.weekread`），**不是**自用版本体。作者：**OctoberRain**。
- ⚠️ 设备 `versionName` 永远是内核 **2.1.2**，别被它骗；真实版本以**整体 APK 哈希**为准（V3.8 = 插件 5.3）。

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
- API 脚本文案「tomo 0.6.3 实测 / 0.7.0 待复核」：升级 tomo 大版本后重新抓一次 UI dump 核对控件 id

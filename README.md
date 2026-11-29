# 阅星曈 S4 性能优化+常用软件 · XTEINK S4 Performance & Essential Apps

> 技能与网页向导作者：**仿生紫棋梦电子泡沫**（小红书 @仿生紫棋梦电子泡沫）

把一台已连接、已授权的 **阅星曈 S4 / XTEINK S4**（Android 11 墨水屏）配成标准状态。四步全部幂等，可单独执行其中某一步：

1. **省电设置** — 关定位、Wi‑Fi 休眠策略、锁屏 10 分钟、Doze、后台/通知限制等 10 项，一键应用 / 核对 / 回滚。
2. **图墨桌面 Tomo** — 从官网比对版本后安装，自动补齐首次启动所需权限、设为默认桌面、点掉首次弹窗。
3. **微信读书自用版** — 校验 SHA256 后安装；主源拿不到时自动走备用源。
4. **微信读书 API Key** — 设备端 UI 自动化填入，联网校验通过才写入，成功才回桌面；Key 只走内存、不落盘、不进日志。

附带一个**零依赖的本地实时网页向导**（Node 原生服务，只监听 `127.0.0.1`）：USB 调试图文指引、双 APK 下载进度（可暂停/继续）、设备检测、省电、扫码取 Key、一键执行、完成庆祝。操作设备必须用本机 adb，所以**没有云端静态版**。

## 来源与致谢

| 组成 | 作者 / 来源 |
| --- | --- |
| 图墨桌面 Tomo | **ANDYC15** — astraabove.com/usetomo |
| 微信读书自用版 | **OctoberRain** — 原始网页 wereadmoji.app.workbuddy.host |
| 本技能与网页向导 | **仿生紫棋梦电子泡沫** |

> 说明：`Mosley-Z/WereadMoji` 是「微读墨记」阅读统计助手，不是自用版本体，请勿混淆。

## 前置要求

- **设备**：阅星曈 S4 / XTEINK S4，已开启「开发者选项 → USB 调试」，用可传输数据的数据线连到电脑，并在设备上点「允许」。
- **电脑**：Windows / macOS / Linux 均可；需 Node.js（起网页向导）与 adb（本机缺失时页面提供「自动安装 adb」，从 Google 官方下载 platform-tools）。
- **微信读书 API Key**：在设备端或网页按指引扫码获取（`wrk-` 开头）。

## 安装

### 方式一：Claude Code 插件市场（推荐）

```bash
claude plugin marketplace add AiYouRun/xteink-s4-provision
claude plugin install xteink-s4-provision@fangsheng-s4-skills
```

装好后新开会话，直接说「配置我的阅星曈 S4」即可触发。

### 方式二：直接放进 skills 目录（通用，Claude Code / WorkBuddy 均可）

下载本仓库 Release 里的 zip，解压后把 `xteink-s4-provision/` 整个目录放到：

- Claude Code：`~/.claude/skills/`
- WorkBuddy：`~/.workbuddy/skills/`

然后执行该技能，它会自动在本机启动网页向导。

### 方式三：开发者克隆

```bash
git clone https://github.com/AiYouRun/xteink-s4-provision.git
cd xteink-s4-provision
bash start.sh          # Windows 可双击 start.cmd
```

## 用法

### 网页向导（首选）

```bash
bash start.sh          # 默认 http://127.0.0.1:8765，自定义端口：bash start.sh 8888
```

按页面 ①→⑥ 操作：USB 调试 → 下载 → 系统省电 → 微信读书 API Key → 软件省电 → 执行与结果。第 ⑥ 步「全部执行」会按顺序校验并统一执行；每张卡片也可单独执行本步。

### 命令行编排

```bash
S=./scripts
bash "$S/provision.sh" --dry-run                  # 预演，不碰设备
bash "$S/provision.sh"                            # 四步全跑
printf '%s\n' "$KEY" | bash "$S/provision.sh" --api-key-stdin   # Key 走管道，不回显
bash "$S/provision.sh" --only 1,2                 # 只跑省电 + Tomo
```

单步脚本见 `SKILL.md`。所有脚本支持 `-s <序列号>` 多设备场景。

## 安全与隐私

- API Key 仅在内存中经 stdin 传给写入脚本，不写文件、不写日志、不进命令行参数、不上传云端。
- 网页服务只监听 `127.0.0.1`，数据不出本机。
- 卸载任一 app 都会清数据；微信读书自用版卸载会丢本地阅读记录。
- 省电改动可用 `power.sh rollback` 一键回滚。

## 许可

MIT © 仿生紫棋梦电子泡沫。第三方应用（图墨桌面、微信读书自用版）版权归各自作者所有，本技能仅提供自动化配置方法，不对第三方应用的行为负责。

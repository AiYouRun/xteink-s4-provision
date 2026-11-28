#!/usr/bin/env bash
# lib.sh — xteink-s4-provision 公共函数库（由各脚本 source，不单独执行）
# 统一：adb 路径 / -s 序列号 / 日志 / 设备在线检查

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(cd "$SCRIPTS_DIR/.." && pwd)"

# adb 解析：显式 ADB > 技能目录自带 > 用户目录 > PATH。换机器无需改动。
# 网页向导会自动把 adb 装到技能目录 platform-tools/，这里优先认它。
find_adb() {
  local c
  for c in \
    "$SKILL_DIR/platform-tools/adb.exe" \
    "$SKILL_DIR/platform-tools/adb" \
    "$HOME/platform-tools/adb.exe" \
    "$HOME/platform-tools/adb" \
    "$USERPROFILE/platform-tools/adb.exe" \
    adb
  do
    [ -z "$c" ] && continue
    if [ "$c" = "adb" ]; then
      command -v adb >/dev/null 2>&1 && { command -v adb; return 0; }
    elif [ -x "$c" ]; then
      printf '%s\n' "$c"; return 0
    fi
  done
  return 1
}
if [ -n "${ADB:-}" ]; then
  : # 尊重调用方显式指定
elif ADB_FOUND="$(find_adb)"; then
  ADB="$ADB_FOUND"
else
  ADB="adb"  # 交给网页的「自动安装 adb」兜底
fi
unset ADB_FOUND

if [ -t 1 ]; then
  C_RST=$'\033[0m'; C_RED=$'\033[31m'; C_GRN=$'\033[32m'
  C_YEL=$'\033[33m'; C_BLU=$'\033[36m'; C_BLD=$'\033[1m'
else
  C_RST=''; C_RED=''; C_GRN=''; C_YEL=''; C_BLU=''; C_BLD=''
fi

log()    { printf '%s\n' "$*"; }
log_ok() { printf '%s%s✅%s %s\n' "$C_BLD" "$C_GRN" "$C_RST" "$*"; }
log_warn() { printf '%s%s⚠️%s %s\n' "$C_BLD" "$C_YEL" "$C_RST" "$*" >&2; }
log_err()  { printf '%s%s✗%s %s\n' "$C_BLD" "$C_RED" "$C_RST" "$*" >&2; }
die()      { log_err "$*"; exit "${2:-1}"; }

# 解析 -s SERIAL；其余位置参数留在 SDKEEP 里供调用方继续处理
ADB_ARGS=()
SDKEEP=()
parse_serial() {
  SDKEEP=()
  while [ $# -gt 0 ]; do
    case "$1" in
      -s) [ $# -ge 2 ] || die "-s 缺少序列号"; ADB_ARGS=(-s "$2"); shift 2 ;;
      *) SDKEEP+=("$1"); shift ;;
    esac
  done
}
SER_ARG=()   # 透传给子脚本的 -s 参数
sync_ser_arg() { SER_ARG=(); if [ ${#ADB_ARGS[@]} -gt 0 ]; then SER_ARG=(-s "${ADB_ARGS[1]}"); fi; }

# </dev/null 是必须的：adb shell 会读 stdin，否则会吞掉 `while read ... <<< "$TABLE"` 的后续行
adbs() { MSYS_NO_PATHCONV=1 "$ADB" "${ADB_ARGS[@]}" "$@" </dev/null; }
winpath() { command -v cygpath >/dev/null 2>&1 && cygpath -w "$1" || printf '%s' "$1"; }

require_device() {
  local state serial="" count
  if [ ! -x "$ADB" ] && ! command -v "$ADB" >/dev/null 2>&1; then
    die "adb 不可用：$ADB（检查 ADB 环境变量）"
  fi
  if [ ${#ADB_ARGS[@]} -gt 0 ]; then
    serial="${ADB_ARGS[1]}"
    state=$(MSYS_NO_PATHCONV=1 "$ADB" devices 2>/dev/null | awk -v s="$serial" '$1==s {print $2; exit}')
    [ -n "$state" ] || die "找不到序列号 $serial 的设备，先运行 adb devices -l"
  else
    state=$(MSYS_NO_PATHCONV=1 "$ADB" devices 2>/dev/null | awk 'NR>1 && NF==2 {print $2; exit}')
    [ -n "$state" ] || die "未检测到设备，先运行 adb devices -l"
    count=$(MSYS_NO_PATHCONV=1 "$ADB" devices 2>/dev/null | awk 'NR>1 && NF==2 && $2=="device" {c++} END{print c+0}')
    [ "$count" -le 1 ] || die "检测到 $count 台设备，请用 -s <序列号> 指定目标"
  fi
  case "$state" in
    device) return 0 ;;
    unauthorized) die "设备未授权：请在设备上点「允许」后重试" ;;
    offline) die "设备离线：重插 USB 线后重试" ;;
    *) die "设备状态异常：$state" ;;
  esac
}

# 读取单个 settings 值（去掉 CR）
sget() { adbs shell "settings get $1 $2" 2>/dev/null | tr -d '\r' | head -1; }
sput() { adbs shell "settings put $1 $2 '$3'" >/dev/null 2>&1; }
sdel() { adbs shell "settings delete $1 $2" >/dev/null 2>&1; }
aget() { adbs shell "cmd appops get $1 $2" 2>/dev/null | tr -d '\r' | head -1; }
aset() { adbs shell "cmd appops set $1 $2 $3" >/dev/null 2>&1; }

# 全程保持 Wi-Fi 打开：空白设备/省电脚本可能把 Wi-Fi 关掉，
# 微信读书取 Key 和联网检查都必须有网，所以每个阶段开始前都调用一次。
ensure_wifi_on() {
  local on
  adbs shell 'settings put global airplane_mode_on 0' >/dev/null 2>&1
  adbs shell 'am broadcast -a android.intent.action.AIRPLANE_MODE --ez state false' >/dev/null 2>&1
  adbs shell 'svc wifi enable' >/dev/null 2>&1
  adbs shell 'settings put global wifi_on 1' >/dev/null 2>&1
  sleep 1
  on=$(sget global wifi_on)
  if [ "$on" = "1" ]; then
    log "  → Wi-Fi           已开启"
  else
    log_warn "Wi-Fi 未能开启（wifi_on=$on），请检查设备飞行模式或手动打开 Wi-Fi"
  fi
}

# 进度回调：PROGRESS_FILE 环境变量指向JSON文件，下载脚本逐轮写入供网页读取
# 用法: write_progress downloading 12345 67890 [可选消息]
write_progress() {
  [ -n "${PROGRESS_FILE:-}" ] || return 0
  local st="$1" done="$2" total="$3" msg="${4:-}"
  printf '{"state":"%s","done":%s,"total":%s,"msg":"%s","ts":%s}\n' \
    "$st" "$done" "$total" "$msg" "$(date +%s)" > "$PROGRESS_FILE" 2>/dev/null || true
}

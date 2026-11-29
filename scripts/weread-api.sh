#!/usr/bin/env bash
# weread-api.sh — 通过 UI 自动化给「图墨桌面 Tomo」写入微信读书 API Key
#
# 用法（推荐度从高到低）:
#   printf '%s\n' "$KEY" | weread-api.sh --stdin [-s SERIAL]   # Key 走管道，不进 argv
#   WEREAD_API_KEY="$KEY" weread-api.sh [-s SERIAL]            # Key 走环境变量
#   weread-api.sh "$KEY" [-s SERIAL]                           # 兼容旧用法（Key 会进 argv，不推荐）
#
# 全程按 resource-id / text 动态取坐标（uiautomator dump），不写死像素，
# 以抗 app 小改版。基于 tomo 0.7.0 真机复核控件（0.6.3 起沿用）：
#   settings_desktop_card   设置首页底部卡片
#   文本行「微信读书 API」
#   weread_key              EditText 输入框
#   weread_apply            「应用」按钮
#
# 退出码: 1=参数/Key 缺失 2=找不到桌面卡片 3=找不到API入口 4=找不到输入框 5=找不到应用按钮 6=点应用后未出现成功文案「已填写」（此时不回桌面） 7=Wi-Fi 未连接到可上网的网络（停在 API 页面）

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

STDIN_MODE=0
ARGS=()
for a in "$@"; do
  case "$a" in
    --stdin) STDIN_MODE=1 ;;
    *) ARGS+=("$a") ;;
  esac
done
set -- "${ARGS[@]}"
parse_serial "$@"
set -- "${SDKEEP[@]}"

KEY="${1:-}"
if [ "$STDIN_MODE" -eq 1 ]; then
  KEY=""; IFS= read -r KEY || true
elif [ -z "$KEY" ]; then
  KEY="${WEREAD_API_KEY:-}"
else
  [ $# -le 1 ] || die "多余参数；用 --stdin 或 WEREAD_API_KEY 传 Key"
fi
[ -n "$KEY" ] || die "API Key 为空（用 --stdin / WEREAD_API_KEY / 位置参数传入）"

DUMPSRC="/sdcard/_weread_ui_$$.xml"
cleanup() { adbs shell "rm -f $DUMPSRC" >/dev/null 2>&1; }
trap cleanup EXIT

dump_ui() {
  adbs shell "uiautomator dump $DUMPSRC >/dev/null 2>&1"
  adbs shell "cat $DUMPSRC"
}

tap_match() {
  local pat="$1" line b nums
  line=$(dump_ui | tr '>' '\n' | grep -m1 "$pat")
  [ -n "$line" ] || return 1
  b=$(printf '%s' "$line" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | head -1)
  [ -n "$b" ] || return 1
  nums=$(printf '%s' "$b" | grep -oE '[0-9]+')
  set -- $nums
  adbs shell "input tap $(( (${1:-0}+${3:-0})/2 )) $(( (${2:-0}+${4:-0})/2 ))"
}

wait_tap() {
  local pat="$1" i
  for i in 1 2 3 4 5 6 7 8; do
    tap_match "$pat" && return 0
    sleep 1
  done
  return 1
}

# 成功判据用 setting 页的「已填写」，输入框文本可能被脱敏，不能靠回读 Key 判断。
pref_value() {
  dump_ui | tr '>' '\n' | grep 'resource-id="com.astraabove.tomo:id/pref_value"' \
    | grep -oE 'text="[^"]*"' | head -1 | sed -E 's/^text="(.*)"$/\1/'
}

wait_pref_filled() {
  local i ui val
  for i in 1 2 3 4 5; do
    sleep 1
    ui=$(dump_ui)
    if printf '%s' "$ui" | grep -q 'text="图墨桌面设置"'; then
      val=$(printf '%s' "$ui" | tr '>' '\n' | grep 'resource-id="com.astraabove.tomo:id/pref_value"' \
        | grep -oE 'text="[^"]*"' | head -1 | sed -E 's/^text="(.*)"$/\1/')
      if [ "$val" = "已填写" ]; then
        log "  设置页显示：已填写"
        return 0
      fi
    elif printf '%s' "$ui" | grep -q 'text="微信读书 API"'; then
      # 还在详情页，退回设置页再看状态
      adbs shell 'input keyevent KEYCODE_BACK' >/dev/null 2>&1
    elif printf '%s' "$ui" | grep -q 'resource-id="com.astraabove.tomo:id/settings_hub_title"'; then
      wait_tap 'resource-id="com.astraabove.tomo:id/settings_desktop_card"' >/dev/null 2>&1 || true
    fi
  done
  return 1
}

# API Key 校验必须真能联网：只把 Wi-Fi 开关打开、但没连上任何网络时不算通过。
# 有 wlan0 地址 + 能通公网 DNS 才放行；否则停在 API 页，不输入、不点应用、不回桌面。
wifi_online() {
  local ip
  ip=$(adbs shell 'ip -4 addr show wlan0 2>/dev/null' 2>/dev/null \
    | grep -oE 'inet ([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1)
  [ -n "$ip" ] || return 1
  # 可用 WEREAD_NET_CHECK_HOST 覆盖探测目标（自测“未连网”场景）
  adbs shell "ping -c 1 -W 2 '${WEREAD_NET_CHECK_HOST:-223.5.5.5}'" >/dev/null 2>&1
}

require_device
log "→ 全程保持 Wi-Fi 开启"
ensure_wifi_on
log "→ 补齐图墨桌面首次启动所需授权"
bash "$HERE/tomo-permissions.sh" grant-only "${ADB_ARGS[@]}" >/dev/null 2>&1 \
  || log_warn "权限补齐跳过失败，若页面索要授权请手动允许"

log "→ 唤醒屏幕并打开 tomo 设置"
adbs shell "input keyevent KEYCODE_WAKEUP" >/dev/null 2>&1
adbs shell "am start -n com.astraabove.tomo/.SettingsActivity" >/dev/null 2>&1
sleep 2
if ! dump_ui | grep -q 'resource-id="com.astraabove.tomo:id/settings_desktop_card"'; then
  log_warn "未直接落到设置页，尝试从桌面进入"
  adbs shell "am start -n com.astraabove.tomo/.LauncherActivity" >/dev/null 2>&1
  sleep 2
  wait_tap 'resource-id="com.astraabove.tomo:id/settings_hub_title"' || true
fi

log "→ 进入「图墨桌面设置」"
if ! wait_tap 'resource-id="com.astraabove.tomo:id/settings_desktop_card"'; then
  adbs shell 'input swipe 240 620 240 220' >/dev/null 2>&1
  wait_tap 'resource-id="com.astraabove.tomo:id/settings_desktop_card"' || die "找不到桌面设置卡片（tomo 版本/UI 可能已变）" 2
fi
sleep 2

log "→ 进入「微信读书 API」"
if ! wait_tap 'text="微信读书 API"'; then
  adbs shell 'input swipe 240 620 240 220' >/dev/null 2>&1
  wait_tap 'text="微信读书 API"' || die "找不到微信读书 API 入口" 3
fi
sleep 2

log "→ 校验设备已连接到可上网的 Wi-Fi"
if ! wifi_online; then
  log_err "Wi-Fi 已开启，但设备未连接到可上网的网络；微信读书 API Key 校验需要联网。"
  log_err "已停留在「微信读书 API」页面，请先在设备上连接 Wi-Fi 后重新执行。"
  unset KEY
  exit 7
fi
log_ok "Wi-Fi 已连接网络"

log "→ 聚焦输入框并全选清除"
wait_tap 'resource-id="com.astraabove.tomo:id/weread_key"' || die "找不到输入框 weread_key" 4
sleep 1
# 全选清除：先 MOVE_END 移到末尾，再一次性发足够多的 DEL。
# 关键性能点：input 支持一条命令带多个 keycode（同一进程内连续发送），
# 1 个和 150 个 DEL 的 adb 往返耗时几乎相同（~1.7s）；
# 旧做法在 shell 里 while 循环 60 次 `input`（60 个独立进程）才会明显卡顿。
# 用 150 个保证覆盖任意长度的旧 Key，且不受 uiautomator 脱敏读不到文本的影响。
DELS=""
i=0
while [ "$i" -lt 150 ]; do DELS="$DELS 67"; i=$((i+1)); done
# shellcheck disable=SC2086
adbs shell "input keyevent KEYCODE_MOVE_END$DELS" >/dev/null 2>&1
log "  已全选清除输入框"

log "→ 整串输入 Key 并点「应用」"
# 关键：S4 默认的 PinyinIME 会把 `_`、`.` 等当单词分隔并触发句首自动大写，
# 导致大小写敏感的 Key 被写错（实测 aB3_xY9 → aB35xY9）。
# 解决：临时切到 LatinIME 并关掉自动大写/自动替换，`input text` 整串一次写入
# （等效「粘贴」，一条命令、不逐字符往返），写完再恢复用户原来的输入法。
ORIG_IME=$(adbs shell 'settings get secure default_input_method' 2>/dev/null | tr -d '\r')
ORIG_CAPS=$(adbs shell 'settings get secure auto_caps' 2>/dev/null | tr -d '\r')
ORIG_REPLACE=$(adbs shell 'settings get secure auto_replace' 2>/dev/null | tr -d '\r')
LATIN_IME="com.android.inputmethod.latin/.LatinIME"
if adbs shell 'ime list -s' 2>/dev/null | grep -q 'LatinIME'; then
  adbs shell "ime set $LATIN_IME" >/dev/null 2>&1
  adbs shell 'settings put secure auto_caps 0' >/dev/null 2>&1
  adbs shell 'settings put secure auto_replace 0' >/dev/null 2>&1
  adbs shell 'settings put secure auto_punctuate 0' >/dev/null 2>&1
  SWITCHED_IME=1
else
  SWITCHED_IME=0
  log_warn "未找到 LatinIME，使用当前输入法输入（特殊字符可能被自动改写）"
fi
adbs shell "input text '$KEY'"
sleep 1
# 恢复输入法设置
if [ "$SWITCHED_IME" = 1 ]; then
  [ -n "$ORIG_IME" ] && [ "$ORIG_IME" != "null" ] && adbs shell "ime set $ORIG_IME" >/dev/null 2>&1
  if [ "$ORIG_CAPS" = "null" ] || [ -z "$ORIG_CAPS" ]; then
    adbs shell 'settings delete secure auto_caps' >/dev/null 2>&1
  else
    adbs shell "settings put secure auto_caps $ORIG_CAPS" >/dev/null 2>&1
  fi
  if [ "$ORIG_REPLACE" = "null" ] || [ -z "$ORIG_REPLACE" ]; then
    adbs shell 'settings delete secure auto_replace' >/dev/null 2>&1
  else
    adbs shell "settings put secure auto_replace $ORIG_REPLACE" >/dev/null 2>&1
  fi
  adbs shell 'settings delete secure auto_punctuate' >/dev/null 2>&1
fi
wait_tap 'resource-id="com.astraabove.tomo:id/weread_apply"' || die "找不到应用按钮 weread_apply" 5
sleep 2

log "→ 校验成功文案「已填写」"
if wait_pref_filled; then
  log_ok "微信读书 API Key 配置成功（设备设置页显示：已填写）"
  unset KEY
  adbs shell "input keyevent KEYCODE_HOME" >/dev/null 2>&1
  exit 0
else
  if ! wifi_online; then
    log_err "Wi-Fi 连接中断或当前网络不可上网，Key 校验失败；已停留在配置页，不返回桌面"
  else
    log_err "点「应用」后未看到成功文案「已填写」；已停留在配置页，不返回桌面"
  fi
  unset KEY
  exit 6
fi

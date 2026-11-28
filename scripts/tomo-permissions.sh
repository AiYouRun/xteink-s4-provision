#!/usr/bin/env bash
# tomo-permissions.sh — 空白设备安装图墨桌面后的首次启动与授权
#
# 用法:
#   tomo-permissions.sh grant      [-s SERIAL]   # 预授权 + 设为桌面 + 打开 Tomo + 自动点掉常见首次弹窗
#   tomo-permissions.sh grant-only [-s SERIAL]   # 只预授权，不切桌面（供 API 回写内部调用）
#   tomo-permissions.sh check      [-s SERIAL]   # 核对关键权限/桌面状态
#   tomo-permissions.sh open       [-s SERIAL]   # 只打开图墨桌面（已授权时用）
#
# 环境变量：
#   TOMO_KEEP_HOME=1  不把 Tomo 设为默认桌面（默认会设置，方便新设备直接进 Tomo）
#
# 说明：不写死坐标；弹窗按文字识别，权限优先用 adb 静默授予，
# 只有设置页才能给的「通知读取/无障碍/使用情况访问/修改系统设置/管理存储」走 settings/appops。

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

CMD="${1:-grant}"
[ $# -gt 0 ] && shift || true
parse_serial "$@"
[ ${#SDKEEP[@]} -eq 0 ] || die "未知参数：${SDKEEP[*]}"
case "$CMD" in
  grant|grant-only|check|open) ;;
  -h|--help|help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) die "用法: tomo-permissions.sh {grant|grant-only|check|open} [-s SERIAL]" ;;
esac

TOMO="com.astraabove.tomo"
NOTIFY_COMP="$TOMO/com.astraabove.tomo.notify.TomoNotificationService"
A11Y_COMP="$TOMO/com.astraabove.tomo.overlay.TomoAccessibilityService"

require_device

dump_ui() {
  adbs shell 'uiautomator dump /sdcard/_tomo_perm_ui.xml >/dev/null 2>&1'
  adbs shell 'cat /sdcard/_tomo_perm_ui.xml'
}

# 首次启动可能出现的系统/应用弹窗，能自动点的就点掉；点不掉留给页面提示。
dismiss_tomo_dialogs() {
  local i line b nums
  for i in 1 2 3 4; do
    line=$(dump_ui | tr '>' '\n' | grep -m1 -E 'text="(允许|始终允许|仅这一次|确定|知道了|下一步|跳过|完成|OK)"' || true)
    [ -n "$line" ] || return 0
    b=$(printf '%s' "$line" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | head -1)
    [ -n "$b" ] || return 0
    nums=$(printf '%s' "$b" | grep -oE '[0-9]+')
    set -- $nums
    adbs shell "input tap $(( (${1:-0}+${3:-0})/2 )) $(( (${2:-0}+${4:-0})/2 ))" >/dev/null 2>&1
    sleep 1
  done
}

grant_permissions() {
  log "→ 静默授予图墨桌面运行所需权限"
  local p
  for p in \
    READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE READ_MEDIA_IMAGES \
    ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION NEARBY_WIFI_DEVICES \
    BLUETOOTH_CONNECT POST_NOTIFICATION
  do
    adbs shell "pm grant $TOMO android.permission.$p" >/dev/null 2>&1
  done
  print_ok "存储 / 位置 / 附近设备 / 蓝牙 / 通知" "已授予"

  adbs shell "cmd appops set $TOMO MANAGE_EXTERNAL_STORAGE allow" >/dev/null 2>&1
  adbs shell "cmd appops set $TOMO WRITE_SETTINGS allow" >/dev/null 2>&1
  adbs shell "cmd appops set $TOMO REQUEST_INSTALL_PACKAGES allow" >/dev/null 2>&1
  adbs shell "cmd appops set $TOMO GET_USAGE_STATS allow" >/dev/null 2>&1
  print_ok "管理存储 / 修改系统设置 / 安装应用 / 使用情况访问" "已允许"

  local cur
  cur=$(adbs shell 'settings get secure enabled_notification_listeners' 2>/dev/null | tr -d '\r')
  case ":$cur:" in
    *":$NOTIFY_COMP:"*) ;;
    *) if [ -z "$cur" ] || [ "$cur" = "null" ]; then cur="$NOTIFY_COMP"; else cur="$cur:$NOTIFY_COMP"; fi
       adbs shell "settings put secure enabled_notification_listeners '$cur'" >/dev/null 2>&1 ;;
  esac
  cur=$(adbs shell 'settings get secure enabled_accessibility_services' 2>/dev/null | tr -d '\r')
  case ":$cur:" in
    *":$A11Y_COMP:"*) ;;
    *) if [ -z "$cur" ] || [ "$cur" = "null" ]; then cur="$A11Y_COMP"; else cur="$cur:$A11Y_COMP"; fi
       adbs shell "settings put secure enabled_accessibility_services '$cur'" >/dev/null 2>&1 ;;
  esac
  adbs shell 'settings put secure accessibility_enabled 1' >/dev/null 2>&1
  print_ok "通知读取 / 无障碍" "已开启"
}

print_ok() { printf '  ✓ %-42s %s\n' "$1" "$2"; }

activate_tomo() {
  adbs shell 'input keyevent KEYCODE_WAKEUP' >/dev/null 2>&1
  if [ "${TOMO_KEEP_HOME:-0}" != "1" ]; then
    adbs shell "cmd package set-home-activity $TOMO/.LauncherActivity" >/dev/null 2>&1 \
      && print_ok "设为默认桌面" "图墨桌面" \
      || log_warn "设为默认桌面失败；可在弹窗里选「图墨桌面」并勾选始终"
  fi
  adbs shell "am start -n $TOMO/.LauncherActivity" >/dev/null 2>&1
  sleep 2
  dismiss_tomo_dialogs
  log_ok "图墨桌面已打开"
}

case "$CMD" in
  grant)
    grant_permissions
    activate_tomo
    ;;
  grant-only)
    grant_permissions
    ;;
  open)
    activate_tomo
    ;;
  check)
    echo "== 图墨桌面首次启动状态 =="
    local_home=$(adbs shell 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' 2>/dev/null | tr -d '\r' | tail -1)
    case "$local_home" in *"$TOMO"*) print_ok "默认桌面" "图墨桌面" ;; *) printf '  ⚠ %-42s %s\n' "默认桌面" "${local_home:-未知}" ;; esac
    adbs shell "dumpsys package $TOMO" 2>/dev/null | grep -E 'android.permission.(READ_EXTERNAL_STORAGE|ACCESS_FINE_LOCATION|WRITE_EXTERNAL_STORAGE): granted=' \
      | sed -E 's/.*permission.([A-Z_]+): granted=(true|false).*/  \2 \1/' | while read -r st perm; do
        [ "$st" = "true" ] && print_ok "$perm" "已授予" || printf '  ⚠ %-42s %s\n' "$perm" "未授予"
      done
    for pair in "MANAGE_EXTERNAL_STORAGE:管理存储" "WRITE_SETTINGS:修改系统设置" "REQUEST_INSTALL_PACKAGES:安装应用" "GET_USAGE_STATS:使用情况访问"; do
      op="${pair%%:*}"; label="${pair##*:}"
      out=$(adbs shell "cmd appops get $TOMO $op" 2>/dev/null | grep -m1 "$op" || true)
      case "$out" in *allow*) print_ok "$label" "已允许" ;; *) printf '  ⚠ %-42s %s\n' "$label" "未允许" ;; esac
    done
    nls=$(adbs shell 'settings get secure enabled_notification_listeners' 2>/dev/null | tr -d '\r')
    case "$nls" in *"$NOTIFY_COMP"*) print_ok "通知读取" "已开启" ;; *) printf '  ⚠ %-42s %s\n' "通知读取" "未开启" ;; esac
    a11y=$(adbs shell 'settings get secure enabled_accessibility_services' 2>/dev/null | tr -d '\r')
    case "$a11y" in *"$A11Y_COMP"*) print_ok "无障碍" "已开启" ;; *) printf '  ⚠ %-42s %s\n' "无障碍" "未开启" ;; esac
    ;;
esac

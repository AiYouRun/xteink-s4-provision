#!/usr/bin/env bash
# power.sh — 阅星曈 S4 省电画像：apply / check / rollback
#
# 用法:
#   power.sh {apply|check|rollback} [system|apps|all] [-s SERIAL]
#   power.sh apply   system  [-s SERIAL]  只应用系统省电（6 项，不依赖 App）
#   power.sh apply   apps    [-s SERIAL]  只应用软件省电（4 项，App 必须已安装）
#   power.sh apply   all     [-s SERIAL]  两项都应用（省略 scope 时等价于 all，向后兼容）
#   power.sh check   system  [-s SERIAL]  核对系统项，退出码 0=全部符合
#   power.sh rollback system  [-s SERIAL]  恢复原始值（与 s4-power-rollback.ps1 一致）
#
# 为什么拆开：软件省电（appops）针对微信读书 / 图墨桌面，空白设备还没装这两个 App
# 时设置会落空；所以编排里先做 system，装好 App 后再做 apps。
#
# 数据表说明（SETTINGS / APPOPS）：
#   SETTINGS: 命名空间|键|目标值|回滚动作(set/delete)|回滚值|中文标签
#   APPOPS:   包名|操作|目标模式|回滚模式|中文标签
# 原始值来源：s4-power-rollback.ps1（2026-09-22）。
# 锁屏超时：按用户实机改为 600000（10 分钟），目标与回滚值一致（2026-11-28）。
# 蓝牙无法用 adb 关闭，apply 不改动它，rollback 也无需恢复。

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

CMD="${1:-apply}"
[ $# -gt 0 ] && shift || true
# 第一个位置参数若是 scope（system/apps/all）就取出，其余交给 parse_serial
SCOPE="all"
if [ $# -gt 0 ]; then
  case "$1" in
    system|apps|all) SCOPE="$1"; shift ;;
  esac
fi
parse_serial "$@"
[ ${#SDKEEP[@]} -eq 0 ] || die "未知参数：${SDKEEP[*]}"
case "$CMD" in
  apply|check|rollback) ;;
  -h|--help|help)
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
    exit 0 ;;
  *) die "用法: power.sh {apply|check|rollback} [system|apps|all] [-s SERIAL]" ;;
esac
case "$SCOPE" in
  system|apps|all) ;;
  *) die "未知 scope：$SCOPE（可用 system / apps / all）" ;;
esac
DO_SYSTEM=0; DO_APPS=0
if [ "$SCOPE" = "system" ] || [ "$SCOPE" = "all" ]; then DO_SYSTEM=1; fi
if [ "$SCOPE" = "apps" ]   || [ "$SCOPE" = "all" ]; then DO_APPS=1; fi
echo "== 省电画像 · $CMD · $SCOPE =="

read -r -d '' SETTINGS <<'EOF' || true
secure|location_mode|0|set|3|定位模式
global|wifi_sleep_policy|0|set|2|WiFi休眠策略
system|screen_off_timeout|600000|set|600000|锁屏超时
global|low_power_trigger_level|20|delete||低电量触发阈值
global|wifi_scan_throttle_enabled|1|delete||WiFi扫描节流
global|device_idle_constants|inactive_to=300000,idle_after_inactive_to=300000,light_after_inactive_to=60000,sensing_to=0,locating_to=0|delete||Doze参数
EOF

read -r -d '' APPOPS <<'EOF' || true
com.tencent.weread.eink|RUN_IN_BACKGROUND|ignore|default|微信读书后台运行
com.tencent.weread.eink|RUN_ANY_IN_BACKGROUND|ignore|default|微信读书任意后台
com.tencent.weread.eink|POST_NOTIFICATION|ignore|default|微信读书通知
com.astraabove.tomo|POST_NOTIFICATION|ignore|default|Tomo通知
EOF

require_device

case "$CMD" in
apply)
  ensure_wifi_on
  if [ "$DO_SYSTEM" -eq 1 ]; then
    while IFS='|' read -r ns key val _act _orig label; do
      [ -z "$ns" ] && continue
      cur=$(sget "$ns" "$key")
      if [ "$cur" = "$val" ]; then
        printf '  = %-18s 已是 %s\n' "$label" "$val"
      else
        sput "$ns" "$key" "$val" && printf '  ✓ %-18s %s -> %s\n' "$label" "${cur:-<空>}" "$val" || log_err "$label 写入失败"
      fi
    done <<< "$SETTINGS"
  fi
  if [ "$DO_APPS" -eq 1 ]; then
    while IFS='|' read -r pkg op mode _restore label; do
      [ -z "$pkg" ] && continue
      installed=$(adbs shell "pm path $pkg" 2>/dev/null | grep -c 'package:')
      if [ "$installed" -eq 0 ]; then
        log_warn "未安装 $pkg，跳过「$label」（装好 App 后再跑 apps）"
        continue
      fi
      cur=$(aget "$pkg" "$op")
      case "$cur" in *"$mode"*) printf '  = %-18s 已是 %s\n' "$label" "$mode" ;;
        *) aset "$pkg" "$op" "$mode" && printf '  ✓ %-18s -> %s\n' "$label" "$mode" || log_err "$label 写入失败" ;;
      esac
    done <<< "$APPOPS"
  fi
  log_warn "蓝牙无法用 adb 关闭，请手动：设置 → 蓝牙"
  log_ok "省电画像已应用（$SCOPE，可运行 power.sh check $SCOPE 核对）"
  ;;

check)
  ensure_wifi_on
  bad=0
  if [ "$DO_SYSTEM" -eq 1 ]; then
    while IFS='|' read -r ns key val _act _orig label; do
      [ -z "$ns" ] && continue
      cur=$(sget "$ns" "$key")
      if [ "$cur" = "$val" ]; then
        printf '  ✅ %-18s %s\n' "$label" "$cur"
      else
        printf '  ✗  %-18s 期望 %s，实得 %s\n' "$label" "$val" "${cur:-<空>}"; bad=1
      fi
    done <<< "$SETTINGS"
  fi
  if [ "$DO_APPS" -eq 1 ]; then
    while IFS='|' read -r pkg op mode _restore label; do
      [ -z "$pkg" ] && continue
      installed=$(adbs shell "pm path $pkg" 2>/dev/null | grep -c 'package:')
      if [ "$installed" -eq 0 ]; then
        log_warn "未安装 $pkg，跳过「$label」"
        continue
      fi
      cur=$(aget "$pkg" "$op")
      case "$cur" in *"$mode"*) printf '  ✅ %-18s %s\n' "$label" "$mode" ;;
        *) printf '  ✗  %-18s 期望 %s，实得 %s\n' "$label" "$mode" "${cur:-<空>}"; bad=1 ;;
      esac
    done <<< "$APPOPS"
  fi
  if [ "$bad" -eq 0 ]; then log_ok "全部符合省电画像（$SCOPE）"; else log_warn "有条目不符合画像（$SCOPE）"; fi
  exit "$bad"
  ;;

rollback)
  if [ "$DO_SYSTEM" -eq 1 ]; then
    while IFS='|' read -r ns key _val act orig label; do
      [ -z "$ns" ] && continue
      if [ "$act" = "delete" ]; then
        sdel "$ns" "$key" && printf '  ✓ %-18s 已删除（恢复默认）\n' "$label"
      else
        sput "$ns" "$key" "$orig" && printf '  ✓ %-18s -> %s\n' "$label" "$orig"
      fi
    done <<< "$SETTINGS"
  fi
  if [ "$DO_APPS" -eq 1 ]; then
    while IFS='|' read -r pkg op _mode restore label; do
      [ -z "$pkg" ] && continue
      aset "$pkg" "$op" "$restore" && printf '  ✓ %-18s -> %s\n' "$label" "$restore"
    done <<< "$APPOPS"
  fi
  sdel global auto_sync
  log_ok "已恢复原始值（$SCOPE）；建议重启设备让 Doze 参数完全复位"
  ;;
esac

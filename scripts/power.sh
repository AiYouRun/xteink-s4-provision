#!/usr/bin/env bash
# power.sh — 阅星曈 S4 省电画像：apply / check / rollback
#
# 用法:
#   power.sh apply   [-s SERIAL]   应用省电画像（幂等，已是目标值则跳过）
#   power.sh check   [-s SERIAL]   核对当前值是否符合画像，退出码 0=全部符合
#   power.sh rollback [-s SERIAL]  恢复原始值（与 s4-power-rollback.ps1 一致）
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
parse_serial "$@"
[ ${#SDKEEP[@]} -eq 0 ] || die "未知参数：${SDKEEP[*]}"
case "$CMD" in
  apply|check|rollback) ;;
  -h|--help|help)
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit 0 ;;
  *) die "用法: power.sh {apply|check|rollback} [-s SERIAL]" ;;
esac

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

echo "== 省电画像 · $CMD =="
require_device

case "$CMD" in
apply)
  ensure_wifi_on
  while IFS='|' read -r ns key val _act _orig label; do
    [ -z "$ns" ] && continue
    cur=$(sget "$ns" "$key")
    if [ "$cur" = "$val" ]; then
      printf '  = %-18s 已是 %s\n' "$label" "$val"
    else
      sput "$ns" "$key" "$val" && printf '  ✓ %-18s %s -> %s\n' "$label" "${cur:-<空>}" "$val" || log_err "$label 写入失败"
    fi
  done <<< "$SETTINGS"

  while IFS='|' read -r pkg op mode _restore label; do
    [ -z "$pkg" ] && continue
    cur=$(aget "$pkg" "$op")
    case "$cur" in *"$mode"*) printf '  = %-18s 已是 %s\n' "$label" "$mode" ;;
      *) aset "$pkg" "$op" "$mode" && printf '  ✓ %-18s -> %s\n' "$label" "$mode" || log_err "$label 写入失败" ;;
    esac
  done <<< "$APPOPS"

  log_warn "蓝牙无法用 adb 关闭，请手动：设置 → 蓝牙"
  log_ok "省电画像已应用（可运行 power.sh check 核对）"
  ;;

check)
  ensure_wifi_on
  bad=0
  while IFS='|' read -r ns key val _act _orig label; do
    [ -z "$ns" ] && continue
    cur=$(sget "$ns" "$key")
    if [ "$cur" = "$val" ]; then
      printf '  ✅ %-18s %s\n' "$label" "$cur"
    else
      printf '  ✗  %-18s 期望 %s，实得 %s\n' "$label" "$val" "${cur:-<空>}"; bad=1
    fi
  done <<< "$SETTINGS"

  while IFS='|' read -r pkg op mode _restore label; do
    [ -z "$pkg" ] && continue
    cur=$(aget "$pkg" "$op")
    case "$cur" in *"$mode"*) printf '  ✅ %-18s %s\n' "$label" "$mode" ;;
      *) printf '  ✗  %-18s 期望 %s，实得 %s\n' "$label" "$mode" "${cur:-<空>}"; bad=1 ;;
    esac
  done <<< "$APPOPS"

  if [ "$bad" -eq 0 ]; then log_ok "全部符合省电画像"; else log_warn "有条目不符合画像"; fi
  exit "$bad"
  ;;

rollback)
  while IFS='|' read -r ns key _val act orig label; do
    [ -z "$ns" ] && continue
    if [ "$act" = "delete" ]; then
      sdel "$ns" "$key" && printf '  ✓ %-18s 已删除（恢复默认）\n' "$label"
    else
      sput "$ns" "$key" "$orig" && printf '  ✓ %-18s -> %s\n' "$label" "$orig"
    fi
  done <<< "$SETTINGS"

  while IFS='|' read -r pkg op _mode restore label; do
    [ -z "$pkg" ] && continue
    aset "$pkg" "$op" "$restore" && printf '  ✓ %-18s -> %s\n' "$label" "$restore"
  done <<< "$APPOPS"

  sdel global auto_sync
  log_ok "已恢复原始值；建议重启设备让 Doze 参数完全复位"
  ;;
esac

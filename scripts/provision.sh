#!/usr/bin/env bash
# provision.sh — 阅星曈 S4 标准化配置一键编排（五步，幂等）
#
# 用法:
#   provision.sh [选项]
#     --only 1,2        只跑指定步骤（默认全部）
#     --skip 4          跳过指定步骤
#     --dry-run         只打印计划，不改动设备
#     --keep-going      某步失败后继续执行后续步骤
#     --api-key-stdin   从标准输入读取微信读书 API Key（推荐）
#     --api-key-env NAME 从环境变量 NAME 读取 Key（默认 WEREAD_API_KEY）
#     -s SERIAL         指定设备序列号
#     -h, --help        显示帮助
#
# Key 安全：只通过管道/环境变量传给子脚本，不写入任何文件、不回显、不进命令行参数。

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

ONLY=""; SKIP=""; DRY=0; KEEP_GOING=0; KEY_MODE="auto"; KEY_ENV="WEREAD_API_KEY"
parse_serial "$@"
set -- "${SDKEEP[@]}"

while [ $# -gt 0 ]; do
  case "$1" in
    --only)        [ $# -ge 2 ] || die "--only 缺少参数"; ONLY="$2"; shift 2 ;;
    --skip)        [ $# -ge 2 ] || die "--skip 缺少参数"; SKIP="$2"; shift 2 ;;
    --dry-run)     DRY=1; shift ;;
    --keep-going)  KEEP_GOING=1; shift ;;
    --api-key-stdin) KEY_MODE=stdin; shift ;;
    --api-key-env) [ $# -ge 2 ] || die "--api-key-env 缺少参数"; KEY_ENV="$2"; KEY_MODE=env; shift 2 ;;
    -h|--help|help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "未知参数：$1（用 --help 查看用法）" ;;
  esac
done
sync_ser_arg

for spec in "$ONLY" "$SKIP"; do
  [ -z "$spec" ] && continue
  case ",$spec," in *[!0-9,]*) die "步骤编号只能是 1-5，用逗号分隔：--only 1,3" ;; esac
done

NAMES=( "系统省电" "图墨桌面 Tomo" "微信读书自用版" "微信读书 API" "软件省电" )
STATUS=( "" "" "" "" "" )

selected() {
  local i="$1"
  if [ -n "$ONLY" ]; then case ",$ONLY," in *",$i,"*) ;; *) return 1 ;; esac; fi
  if [ -n "$SKIP" ]; then case ",$SKIP," in *",$i,"*) return 1 ;; esac; fi
  return 0
}

read_key() {
  local k=""
  case "$KEY_MODE" in
    stdin) IFS= read -r k || true ;;
    env)   k="$(printenv "$KEY_ENV" 2>/dev/null || true)" ;;
    auto)
      if [ ! -t 0 ]; then
        IFS= read -r k || true
      else
        printf '请输入微信读书 API Key（输入不回显）: ' >&2
        IFS= read -rs k || true
        printf '\n' >&2
      fi
      ;;
  esac
  [ -n "$k" ] || die "API Key 为空"
  printf '%s\n' "$k"
}

echo "== 阅星曈 S4 标准化配置 =="
[ ${#SER_ARG[@]} -gt 0 ] && echo "目标设备: ${SER_ARG[1]}" || echo "目标设备: 默认设备"
[ "$DRY" -eq 1 ] && echo "模式: dry-run（只打印计划）"

if [ "$DRY" -eq 0 ]; then
  require_device
  log "→ 全程保持 Wi-Fi 开启"
  ensure_wifi_on
  model=$(adbs shell getprop ro.product.model 2>/dev/null | tr -d '\r')
  echo "设备型号: ${model:-<未知>}"
  case "$model" in *S4*|*s4*) ;; *) log_warn "型号不是 S4，请确认目标设备是否正确" ;; esac
fi

for i in 1 2 3 4 5; do
  if ! selected "$i"; then STATUS[$((i-1))]="跳过"; continue; fi
  printf '\n[%d/5] %s\n' "$i" "${NAMES[$((i-1))]}"
  if [ "$DRY" -eq 1 ]; then
    case "$i" in
      1) printf '  $ power.sh apply system %s\n' "${SER_ARG[*]}" ;;
      2) printf '  $ tomo-deploy.sh install %s\n' "${SER_ARG[*]}" ;;
      3) printf '  $ weread-deploy.sh install %s\n' "${SER_ARG[*]}" ;;
      4) printf '  $ weread-api.sh --stdin %s   (Key 经管道传入)\n' "${SER_ARG[*]}" ;;
      5) printf '  $ power.sh apply apps %s\n' "${SER_ARG[*]}" ;;
    esac
    STATUS[$((i-1))]="预演"
    continue
  fi

  rc=0
  case "$i" in
    1) bash "$HERE/power.sh" apply system "${SER_ARG[@]}"; rc=$? ;;
    2) bash "$HERE/tomo-deploy.sh" install "${SER_ARG[@]}"; rc=$? ;;
    3) bash "$HERE/weread-deploy.sh" install "${SER_ARG[@]}"; rc=$? ;;
    4)
      key=$(read_key); kr=$?
      if [ "$kr" -eq 0 ]; then
        printf '%s\n' "$key" | bash "$HERE/weread-api.sh" --stdin "${SER_ARG[@]}"
        rc=$?
      else
        rc=$kr
      fi
      unset key
      ;;
    5) bash "$HERE/power.sh" apply apps "${SER_ARG[@]}"; rc=$? ;;
  esac
  if [ "$rc" -eq 0 ]; then
    STATUS[$((i-1))]="完成"; log_ok "步骤 $i 完成"
  else
    STATUS[$((i-1))]="失败(${rc})"; log_err "步骤 $i 失败（退出码 $rc）"
    [ "$KEEP_GOING" -eq 1 ] || { echo "默认遇错即停；需要继续请加 --keep-going"; break; }
  fi
done

printf '\n===== 结果汇总 =====\n'
failed=0
for i in 1 2 3 4 5; do
  st="${STATUS[$((i-1))]}"
  [ -n "$st" ] || st="未执行"
  case "$st" in 失败*) failed=1 ;; esac
  printf '  [%d] %-18s %s\n' "$i" "${NAMES[$((i-1))]}" "$st"
done
if [ "$DRY" -eq 0 ] && [ "$failed" -eq 0 ]; then
  echo "自检建议: bash \"$HERE/power.sh\" check all ${SER_ARG[*]}"
fi
exit "$failed"

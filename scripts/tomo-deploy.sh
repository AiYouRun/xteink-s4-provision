#!/usr/bin/env bash
# tomo-deploy.sh — 拉取最新版「图墨桌面」，比对设备版本，按需下载/推送/安装/清理
#
# 用法:
#   tomo-deploy.sh download           只下载最新版到缓存（不依赖设备，供网页提前预下载）
#   tomo-deploy.sh check              只检查版本
#   tomo-deploy.sh install            检查 + 版本不同才下载安装（自动复用 download 缓存）
#   tomo-deploy.sh install -s SERIAL  指定设备
#   KEEP_APK=1 tomo-deploy.sh install 保留安装包
# 环境变量: PROGRESS_FILE=路径  逐轮写入下载进度 JSON（网页读取）
#
# 固化下来的几个坑:
#   1. 该站点大文件会中途断流 —— 用 Range 续传循环，直到拉满 Content-Range 总长
#   2. Git Bash 会把 /sdcard/... 改写成 C:/Program Files/Git/... —— 只对 adb 关路径转换
#   3. 安装包必须先落到设备 /sdcard/Download；但 pm install 读 /sdcard 会被 SELinux 拒
#      (system_server 无 fuse 读权限) —— 实际安装走 adb install 流式安装
#   4. 装完按需删除设备 Download 与本地缓存里的安装包

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

PAGE="https://astraabove.com/usetomo/"
PKG="com.astraabove.tomo"
CACHE="${CACHE_DIR:-$HERE/cache}"
KEEP_APK="${KEEP_APK:-0}"

mkdir -p "$CACHE"

CMD="${1:-check}"; shift || true
parse_serial "$@"
[ ${#SDKEEP[@]} -eq 0 ] || die "未知参数：${SDKEEP[*]}"

# ---------- 1. 解析最新版本 ----------
fetch_page() {
  local out="$1" i code size
  for i in 1 2 3 4; do
    code=$(curl -sL --max-time 30 -o "$out" -w "%{http_code}" "$PAGE" 2>/dev/null)
    size=$([ -f "$out" ] && wc -c < "$out" 2>/dev/null || echo 0)
    [ "$code" = "200" ] && [ "$size" -gt 1000 ] && return 0
    sleep 2
  done
  return 1
}

PAGE_TMP="$HERE/.page.html"
if ! fetch_page "$PAGE_TMP"; then
  write_progress error 0 0 "无法访问版本页"
  die "无法访问 $PAGE（已重试 4 次）" 2
fi
APK_URL=$(grep -oE 'https://[a-zA-Z0-9./_-]*tomo-launcher-[0-9]+\.[0-9]+\.[0-9]+\.apk' "$PAGE_TMP" | head -1)
LATEST=$(printf '%s' "$APK_URL" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
rm -f "$PAGE_TMP"
[ -n "$APK_URL" ] || { write_progress error 0 0 "页面没找到APK链接"; die "页面里没找到 APK 链接" 3; }

log "最新版本 : $LATEST"
log "APK 链接 : $APK_URL"

# ---------- 2. 断点续传下载 ----------
# 注意：本机 HTTP 代理对 HEAD 只回 "200 Connection Established"，拿不到 content-range。
# 必须用带 Range 的 GET 抓响应头 (-D - -o /dev/null) 才能拿到真实总长；否则 REMOTE_SIZE
# 为空会让下载循环的 `sz >= REMOTE_SIZE` 永远不成立，白跑 20 轮。
# 实测坑：本机 HTTP 代理把 astraabove.com 的所有「只要头」请求都拦成
# "HTTP/1.1 200 Connection Established"，Content-Range / Content-Length 全都拿不到
# （Range GET 也一样，不能只修 HEAD）。所以 REMOTE_SIZE 为空是预期情况，不是失败；
# 下载循环靠「>1MB 且连续 2 轮不增长」兜底判定完成，网页 total=0 时不显示百分比。
REMOTE_SIZE=$(curl -sL -H "Range: bytes=0-0" --max-time 20 -D - -o /dev/null "$APK_URL" 2>/dev/null \
  | grep -i 'content-range' | tail -1 | grep -oE '/[0-9]+' | tr -d '/')
[ -n "$REMOTE_SIZE" ] || REMOTE_SIZE=$(curl -sL --max-time 20 -D - -o /dev/null "$APK_URL" 2>/dev/null \
  | grep -i 'content-length' | tail -1 | tr -d '\r' | grep -oE '[0-9]+')
APK_FILE="$CACHE/tomo-launcher-$LATEST.apk"
log "目标大小 : ${REMOTE_SIZE:-未知（代理拦截响应头，改用文件大小稳定判定）} 字节"

download_apk() {
  local stall=0 sz new
  for i in $(seq 1 20); do
    sz=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
    [ -n "$REMOTE_SIZE" ] && [ "$sz" -ge "$REMOTE_SIZE" ] && break
    # 兜底：文件已 >1MB 且连续 2 轮不再增长，视为已完整，不再空转
    if [ "$sz" -gt 1048576 ] && [ "$stall" -ge 2 ]; then
      log "大小连续 2 轮未增长，视为下载完成（$sz 字节）"
      break
    fi
    curl -sL -C - --max-time 45 --connect-timeout 10 -o "$APK_FILE" "$APK_URL" 2>/dev/null
    new=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
    printf "  下载 %2d: %8d / %s\n" "$i" "$new" "${REMOTE_SIZE:-?}"
    write_progress downloading "$new" "${REMOTE_SIZE:-0}" "第 $i 轮"
    if [ "$new" -le "$sz" ]; then stall=$((stall+1)); sleep 1; else stall=0; fi
  done
  SZ=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
  if [ -n "$REMOTE_SIZE" ] && [ "$SZ" -lt "$REMOTE_SIZE" ]; then
    write_progress error "$SZ" "${REMOTE_SIZE:-0}" "下载不完整"
    die "下载不完整 ($SZ/$REMOTE_SIZE)" 4
  fi
  log_ok "下载完成 : $SZ 字节"
  write_progress done "$SZ" "${REMOTE_SIZE:-$SZ}" "已下载"
}

# download 模式：只下载到缓存，保留包，不碰设备
if [ "$CMD" = "download" ]; then
  write_progress downloading 0 "${REMOTE_SIZE:-0}" "准备下载"
  download_apk
  printf 'DOWNLOAD_OK version=%s size=%s path=%s\n' "$LATEST" "$SZ" "$APK_FILE"
  exit 0
fi

require_device
ensure_wifi_on

# 新装/升级后自动打开图墨桌面，并静默处理首次启动授权 + 6 步引导（空白设备关键步骤）。
# 必须在「安装完成」之后调用：安装前调只会授权旧包，首次启动的引导页没人点。
post_install() {
  [ "$CMD" = "install" ] || return 0
  log "→ 图墨桌面首次启动与授权"
  bash "$HERE/tomo-permissions.sh" grant "${ADB_ARGS[@]}" \
    || log_warn "自动授权未完全成功，请在设备上手动允许弹窗"
}

INSTALLED=$(adbs shell dumpsys package "$PKG" 2>/dev/null \
  | grep -m1 versionName | sed 's/.*versionName=//' | tr -d '\r ')
log "设备已装 : ${INSTALLED:-<未安装>}"

if [ "$INSTALLED" = "$LATEST" ]; then
  log_ok "版本一致，跳过。"
  write_progress done 0 0 "设备已是最新"
  post_install   # 同版本也可能是空白设备：仍要走首次引导
  exit 0
fi
log ">>> 需要更新：${INSTALLED:-无} -> $LATEST"
[ "$CMD" = "install" ] || { log "（check 模式，未安装。安装请运行: $0 install）"; exit 0; }

# install 复用 download 缓存：缓存完整则跳过下载
CACHE_SZ=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
if [ -s "$APK_FILE" ] && { { [ -n "$REMOTE_SIZE" ] && [ "$CACHE_SZ" -ge "$REMOTE_SIZE" ]; } || [ "$CACHE_SZ" -gt 1048576 ]; }; then
  log "命中预下载缓存：$APK_FILE（跳过下载）"
  write_progress done "$CACHE_SZ" "${REMOTE_SIZE:-$CACHE_SZ}" "复用缓存"
else
  download_apk
fi

# ---------- 3. 推送到设备 Download ----------
DEV="/sdcard/Download/tomo-launcher-$LATEST.apk"
log "推送到设备 : $DEV"
adbs push "$(winpath "$APK_FILE")" "$DEV" 2>&1 | tail -1

# ---------- 4. 安装（adb install，绕开 SELinux 对 /sdcard 的限制）----------
log "安装中..."
"$ADB" "${ADB_ARGS[@]}" install -r "$(winpath "$APK_FILE")" 2>&1 | tail -2
RC=${PIPESTATUS[0]}

# ---------- 5. 清理 ----------
if [ "$KEEP_APK" != "1" ]; then
  adbs shell "rm -f $DEV" 2>/dev/null
  rm -f "$APK_FILE"
  log "已清理安装包（设备 Download + 本地缓存）"
fi

# ---------- 6. 结果 ----------
NEW=$(adbs shell dumpsys package "$PKG" 2>/dev/null \
  | grep -m1 versionName | sed 's/.*versionName=//' | tr -d '\r ')
log ">>> 当前设备版本: ${NEW:-?}"
[ "$NEW" = "$LATEST" ] && log_ok "升级成功" || log_warn "版本未达预期"
post_install
exit "$RC"

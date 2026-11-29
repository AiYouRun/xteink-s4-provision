#!/usr/bin/env bash
# weread-deploy.sh — 检查/更新设备上的「微信读书自用版」(com.tencent.weread.eink)
#
# 用法:
#   weread-deploy.sh download           只下载最新版到缓存并校验（不依赖设备，供网页提前预下载）
#   weread-deploy.sh check              只比对哈希，不下载
#   weread-deploy.sh install            不一致才下载安装（自动复用 download 缓存）
#   weread-deploy.sh install -s SERIAL  指定设备
#   KEEP_APK=1 weread-deploy.sh install 保留安装包
# 环境变量: PROGRESS_FILE=路径  逐轮写入下载进度 JSON（网页读取）
#
# 数据来源（关键）:
#   官网直链对 curl 返回 403（防盗链），不可用。主源用 GitHub 仓库
#   Mosley-Z/release-asset-store 的 latest/download/update.json，机器可读。
#   备用源：https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink
#   主源拿不到 update.json 时改从该页解析最新版 APK；APK 直链必须带 sharecode 参数，
#   否则 403。备用页不提供 sha256，已知版本用内置哈希校验，新版本只校验大小。
#
# 版本真相:
#   设备 `versionName` 永远是内核版 2.1.2。真实版本以「APK 整体 sha256」为准。
#
# 注意: 自签名包。mod→mod 覆盖安装用 adb install -r 即可（同签名升级）；
#       若签名不符装不上，脚本只报错、绝不自动卸载（卸载会清掉本地阅读数据）。

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

PKG="com.tencent.weread.eink"
UPD_URL="${UPD_URL_OVERRIDE:-https://github.com/Mosley-Z/release-asset-store/releases/latest/download/update.json}"
FALLBACK_PAGE="https://wereadmoji.app.workbuddy.host/?sharecode=YUYKP7MDMH#weread-eink"
FALLBACK_APK_BASE="https://wereadmoji.app.workbuddy.host/apk/"
FALLBACK_SC="sharecode=YUYKP7MDMH"
CACHE="${CACHE_DIR:-$HERE/cache}"
KEEP_APK="${KEEP_APK:-0}"

mkdir -p "$CACHE"

CMD="${1:-check}"; shift || true
parse_serial "$@"
[ ${#SDKEEP[@]} -eq 0 ] || die "未知参数：${SDKEEP[*]}"

jstr() { grep -oE "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" "$2" | head -1 | sed -E 's/.*:[[:space:]]*"([^"]*)"$/\1/'; }
jnum() { grep -oE "\"$1\"[[:space:]]*:[[:space:]]*[0-9]+" "$2" | head -1 | grep -oE '[0-9]+$'; }

# ---------- 1. 取远端清单（主源 GitHub，失败切备用站） ----------
fallback_manifest() {
  local page="$HERE/.eink-page.html" code size rel i
  for i in 1 2 3; do
    code=$(curl -sL --max-time 30 -o "$page" -w "%{http_code}" "$FALLBACK_PAGE" 2>/dev/null)
    size=$(wc -c < "$page" 2>/dev/null || echo 0)
    [ "$code" = "200" ] && [ "$size" -gt 1000 ] && break
    sleep 2
  done
  if [ "$code" != "200" ] || [ "$size" -le 1000 ]; then
    rm -f "$page"
    write_progress error 0 0 "主源与备用源都不可达"
    die "主源与备用源都拿不到版本信息" 2
  fi
  # 只挑纯版本号的完整包，跳过 3.5-plugin-5.1-local 这类兼容捆绑包
  rel=$(grep -oE 'apk/weread-eink-[0-9]+\.[0-9]+\.apk' "$page" \
        | sed -E 's#apk/weread-eink-([0-9]+\.[0-9]+)\.apk#\1#' | sort -V | tail -1)
  rm -f "$page"
  [ -n "$rel" ] || { write_progress error 0 0 "备用页没找到APK"; die "备用页没找到 weread-eink APK" 3; }
  SOURCE_TAG="备用站"
  REMOTE_VER="V$rel"
  # 直链必须带 sharecode，否则 403
  REMOTE_URL="${FALLBACK_APK_BASE}weread-eink-${rel}.apk?${FALLBACK_SC}"
  REMOTE_SIZE=$(curl -sI -H "Range: bytes=0-0" --max-time 20 "$REMOTE_URL" 2>/dev/null \
    | grep -i 'content-range' | grep -oE '/[0-9]+' | tr -d '/')
  [ -n "$REMOTE_SIZE" ] || REMOTE_SIZE=$(curl -sI --max-time 20 "$REMOTE_URL" 2>/dev/null \
    | grep -i 'content-length' | tail -1 | grep -oE '[0-9]+')
  REMOTE_SHA=""
  PLUGIN_VER="备用源未标注"
  # 备用页不提供 sha256；已知版本用主源记录过的哈希做校验
  case "$rel" in
    3.9) REMOTE_SHA="56c8f8baf7ccdb84b48fa2f519edf7ae18120d1fbe95b5a0fe4c9dae41882968" ;;
    3.8) REMOTE_SHA="d49bc498d3097b81f56fbf618904cb8c9734b021e24e1a7eb09463a5d4a129fa" ;;
  esac
  log_warn "GitHub 清单不可用，已切备用源：$FALLBACK_PAGE"
}

J="$HERE/.upd.json"
ok=0
for i in 1 2; do
  code=$(curl -sL --max-time 30 -o "$J" -w "%{http_code}" "$UPD_URL" 2>/dev/null)
  [ "$code" = "200" ] && [ -s "$J" ] && { ok=1; break; }
  sleep 2
done

SOURCE_TAG="GitHub"
if [ "$ok" = 1 ]; then
  REMOTE_VER=$(jstr apkVersionName "$J")
  REMOTE_SIZE=$(jnum apkSize "$J")
  REMOTE_SHA=$(jstr apkSha256 "$J")
  REMOTE_URL=$(jstr apkUrl "$J")
  PLUGIN_VER=$(jstr versionName "$J")
  rm -f "$J"
  [ -n "$REMOTE_SHA" ] && [ -n "$REMOTE_URL" ] || { write_progress error 0 0 "update.json解析失败"; die "update.json 解析失败" 3; }
else
  rm -f "$J"
  fallback_manifest
fi

log "来源     : $SOURCE_TAG"
log "远端版本 : ${REMOTE_VER:-?} / 插件 ${PLUGIN_VER:-?}"
log "远端 APK : $REMOTE_SIZE 字节"
log "远端哈希 : ${REMOTE_SHA:-<该源未提供，下载后记录>}"

APK_FILE="$CACHE/weread-$REMOTE_VER.apk"

download_apk() {
  # 已有文件先判定：完整且哈希正确 → 直接复用；否则删掉从零开始。
  # 关键：绝不在「来源不明的半成品」上续传——被污染的前半段续传后哈希必不符，
  # 且可能与并发进程写同一个文件，出现「报哈希不符但文件却是好的」竞态。
  if [ -f "$APK_FILE" ]; then
    cur=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
    cur_sha=$(sha256sum "$APK_FILE" 2>/dev/null | awk '{print $1}')
    if [ -n "$REMOTE_SHA" ] && [ "$cur" -ge "$REMOTE_SIZE" ] && [ "$cur_sha" = "$REMOTE_SHA" ]; then
      log_ok "已有完整包且哈希一致，直接复用：$APK_FILE"
      write_progress done "$cur" "$REMOTE_SIZE" "复用已下载 · $SOURCE_TAG"
      return 0
    fi
    log "已有文件 $cur 字节（哈希不符或未完成），删除后从头下载，避免续传污染"
    rm -f "$APK_FILE"
  fi
  write_progress downloading 0 "${REMOTE_SIZE:-0}" "准备下载 · $SOURCE_TAG"
  for i in $(seq 1 30); do
    sz=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
    [ "$sz" -ge "$REMOTE_SIZE" ] && break
    curl -sL -C - --max-time 60 --connect-timeout 10 -o "$APK_FILE" "$REMOTE_URL" 2>/dev/null
    new=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
    printf "  下载 %2d: %8d / %s\n" "$i" "$new" "$REMOTE_SIZE"
    write_progress downloading "$new" "${REMOTE_SIZE:-0}" "第 $i 轮 · $SOURCE_TAG"
    [ "$new" -le "$sz" ] && sleep 1
  done
  sz=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
  if [ "$sz" -lt "$REMOTE_SIZE" ]; then write_progress error "$sz" "$REMOTE_SIZE" "下载不完整"; die "下载不完整 ($sz/$REMOTE_SIZE)" 4; fi
  GOT_SHA=$(sha256sum "$APK_FILE" | awk '{print $1}')
  if [ -n "$REMOTE_SHA" ] && [ "$GOT_SHA" != "$REMOTE_SHA" ]; then
    log_err "下载哈希不符：期望 $REMOTE_SHA，实得 $GOT_SHA"
    rm -f "$APK_FILE"; write_progress error 0 "$REMOTE_SIZE" "哈希不符"; exit 5
  fi
  if [ -z "$REMOTE_SHA" ]; then
    log_warn "该源未提供 sha256，仅完成大小校验；实得 sha256：$GOT_SHA"
    log "（建议用备用页公布的信息再核对一次）"
  else
    log_ok "下载完成并校验通过: $sz 字节"
  fi
  write_progress done "$sz" "${REMOTE_SIZE:-$sz}" "已下载 · $SOURCE_TAG"
}

# download 模式：只下载+校验，保留包，不碰设备
if [ "$CMD" = "download" ]; then
  download_apk
  printf 'DOWNLOAD_OK version=%s size=%s sha=%s path=%s\n' "$REMOTE_VER" "$REMOTE_SIZE" "$REMOTE_SHA" "$APK_FILE"
  exit 0
fi

require_device
ensure_wifi_on

# ---------- 2. 设备当前哈希 ----------
APK_PATH=$(adbs shell pm path "$PKG" 2>/dev/null | tr -d '\r' | sed -n 's/^package://p' | head -1)
if [ -n "$APK_PATH" ]; then
  DEV_SHA=$(adbs shell "sha256sum '$APK_PATH' 2>/dev/null" | tr -d '\r' | awk '{print $1}')
else
  DEV_SHA=""
fi

log "设备已装 : ${DEV_SHA:-<未安装或取不到>}"

if [ -n "$REMOTE_SHA" ] && [ -n "$DEV_SHA" ] && [ "$DEV_SHA" = "$REMOTE_SHA" ]; then
  log_ok "哈希一致，已是最新，跳过。"
  write_progress done 0 0 "设备已是最新"
  exit 0
fi
if [ -z "$REMOTE_SHA" ] && [ -n "$DEV_SHA" ]; then
  log_warn "备用源未提供哈希，无法确认设备上是否已是同一版本，将按清单继续。"
fi
log ">>> 需要更新。"
[ "$CMD" = "install" ] || { log "（check 模式，未安装。安装请运行: $0 install）"; exit 0; }

# install 复用 download 缓存：有哈希则校验，无哈希则只比大小
CACHE_OK=0
if [ -f "$APK_FILE" ]; then
  CACHE_SZ=$([ -f "$APK_FILE" ] && wc -c < "$APK_FILE" || echo 0)
  if [ "$CACHE_SZ" -ge "$REMOTE_SIZE" ]; then
    if [ -z "$REMOTE_SHA" ] || [ "$(sha256sum "$APK_FILE" | awk '{print $1}')" = "$REMOTE_SHA" ]; then
      CACHE_OK=1
    fi
  fi
fi
if [ "$CACHE_OK" = 1 ]; then
  log "命中预下载缓存：$APK_FILE（跳过下载）"
  write_progress done "$REMOTE_SIZE" "$REMOTE_SIZE" "复用缓存"
else
  download_apk
fi

# ---------- 4. 推送到设备 Download ----------
DEV_APK="/sdcard/Download/weread-$REMOTE_VER.apk"
log "推送到设备 : $DEV_APK"
adbs push "$(winpath "$APK_FILE")" "$DEV_APK" 2>&1 | tail -1

# ---------- 5. 安装 ----------
log "安装中（adb install -r）..."
INS=$(MSYS_NO_PATHCONV=1 "$ADB" "${ADB_ARGS[@]}" install -r "$(winpath "$APK_FILE")" 2>&1)
echo "$INS" | tail -3
if ! echo "$INS" | grep -qi success; then
  log_warn "安装失败。若提示签名不符，说明设备上是不同签名版本。"
  log_warn "自签名包覆盖官方版需先卸载（会清数据）—— 脚本不会自动卸载，请手动决定。"
fi

# ---------- 6. 清理 ----------
if [ "$KEEP_APK" != "1" ]; then
  adbs shell "rm -f $DEV_APK" 2>/dev/null
  rm -f "$APK_FILE"
  log "已清理安装包（设备 Download + 本地缓存）"
fi

# ---------- 7. 结果 ----------
NEW_PATH=$(adbs shell pm path "$PKG" 2>/dev/null | tr -d '\r' | sed -n 's/^package://p' | head -1)
NEW_SHA=$(adbs shell "sha256sum '$NEW_PATH' 2>/dev/null" | tr -d '\r' | awk '{print $1}')
log ">>> 设备当前哈希: ${NEW_SHA:-?}"
[ "$NEW_SHA" = "$REMOTE_SHA" ] && log_ok "已是 $REMOTE_VER" || log_warn "哈希仍未达预期"

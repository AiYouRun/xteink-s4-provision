#!/usr/bin/env bash
# 阅星曈 S4 配置向导 · 一键启动（Git Bash / macOS / Linux）
# 用法：bash start.sh [端口]   默认 8765
# 执行后在本机启动实时向导：下载 / 设备检测 / 省电 / Key 回写都能真实操作。
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="${1:-${S4_PORT:-8765}}"

# ---------- 找 Node ----------
find_node() {
  if command -v node >/dev/null 2>&1; then command -v node; return 0; fi
  local c
  for c in \
    "$HOME/.workbuddy/binaries/node/versions"/*/node \
    "$LOCALAPPDATA/Programs/nodejs/node.exe" \
    "/c/Program Files/nodejs/node.exe"
  do
    [ -x "$c" ] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}
NODE="$(find_node || true)"
if [ -z "$NODE" ]; then
  echo "✗ 未找到 Node.js。请先安装 Node 18+：https://nodejs.org/" >&2
  echo "  安装后重新运行：bash start.sh" >&2
  exit 1
fi
echo "Node: $NODE"

# ---------- 端口探测（用 Node 自带 http，避免 curl 受 HTTP_PROXY 影响） ----------
probe() {
  "$NODE" -e '
    const http=require("http");
    const req=http.get({host:"127.0.0.1",port:Number(process.argv[1]),path:"/api/health",timeout:1200},r=>{
      let b="";r.on("data",c=>b+=c);r.on("end",()=>process.exit(b.includes("\"ok\":true")?0:1));
    });
    req.on("error",()=>process.exit(1));req.on("timeout",()=>req.destroy());
  ' "$PORT" >/dev/null 2>&1
}

if probe; then
  echo "✓ 向导已在 http://127.0.0.1:$PORT 运行，直接打开即可。"
else
  echo "▶ 启动本地向导服务（端口 $PORT）…"
  ( cd "$HERE/web" && "$NODE" server.js "$PORT" ) &
  SRV_PID=$!
  for i in $(seq 1 20); do
    probe && break
    sleep 0.5
  done
  if ! probe; then
    echo "✗ 服务启动失败（PID $SRV_PID）。请检查端口 $PORT 是否被占用。" >&2
    exit 1
  fi
fi

URL="http://127.0.0.1:$PORT"
echo "✓ 向导已就绪：$URL"
# 尽量打开浏览器；失败也不影响服务运行（用户可手动打开）
if command -v start >/dev/null 2>&1; then start "" "$URL" 2>/dev/null || true
elif command -v open >/dev/null 2>&1; then open "$URL" 2>/dev/null || true
elif command -v xdg-open >/dev/null 2>&1; then xdg-open "$URL" 2>/dev/null || true
fi
echo
echo "设备操作提示：用数据线连接 S4，开启 USB 调试并在设备上点「允许」。"
echo "停止服务：Ctrl+C 或关闭本窗口。"
wait $SRV_PID 2>/dev/null || true

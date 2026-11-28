@echo off
chcp 65001 >nul
title 阅星曈 S4 配置向导
cd /d "%~dp0"
set "PORT=%~1"
if "%PORT%"=="" set "PORT=8765"

echo ============================================
echo   阅星曈 S4 配置向导 - 本地实时版
echo ============================================
echo.

REM ---------- 找 Node ----------
set "NODE_EXE="
where node >nul 2>&1 && set "NODE_EXE=node"
if "%NODE_EXE%"=="" (
  if exist "%USERPROFILE%\.workbuddy\binaries\node\versions\*\node.exe" (
    for /d %%D in ("%USERPROFILE%\.workbuddy\binaries\node\versions\*") do (
      if exist "%%D\node.exe" set "NODE_EXE=%%D\node.exe"
    )
  )
)
if "%NODE_EXE%"=="" if exist "%ProgramFiles%\nodejs\node.exe" set "NODE_EXE=%ProgramFiles%\nodejs\node.exe"
if "%NODE_EXE%"=="" (
  echo [X] 未找到 Node.js。请先安装 Node 18+: https://nodejs.org/
  pause
  exit /b 1
)
echo [OK] Node: %NODE_EXE%

REM ---------- 检查是否已运行（用 Node 探测，避免代理影响 curl） ----------
"%NODE_EXE%" -e "const h=require('http');const r=h.get({host:'127.0.0.1',port:%PORT%,path:'/api/health',timeout:1200},x=>{let b='';x.on('data',c=>b+=c);x.on('end',()=>process.exit(b.includes('\"ok\":true')?0:1))});r.on('error',()=>process.exit(1));r.on('timeout',()=>r.destroy())" >nul 2>&1
if %errorlevel%==0 (
  echo [OK] 向导已在运行，正在打开浏览器...
  start "" "http://127.0.0.1:%PORT%"
  pause
  exit /b 0
)

echo [>] 启动本地服务（端口 %PORT%）...
start "S4向导服务" /min cmd /c ""%NODE_EXE%" "%~dp0web\server.js" %PORT%"

REM 等待服务就绪
set /a TRY=0
:waitloop
"%NODE_EXE%" -e "const h=require('http');const r=h.get({host:'127.0.0.1',port:%PORT%,path:'/api/health',timeout:1200},x=>{let b='';x.on('data',c=>b+=c);x.on('end',()=>process.exit(b.includes('\"ok\":true')?0:1))});r.on('error',()=>process.exit(1));r.on('timeout',()=>r.destroy())" >nul 2>&1
if %errorlevel%==0 goto ready
set /a TRY+=1
if %TRY% GEQ 20 (
  echo [X] 服务启动失败，请检查端口 %PORT% 是否被占用。
  pause
  exit /b 1
)
ping -n 2 127.0.0.1 >nul
goto waitloop

:ready
echo [OK] 向导已就绪: http://127.0.0.1:%PORT%
start "" "http://127.0.0.1:%PORT%"
echo.
echo 设备提示: 用数据线连接 S4，开启 USB 调试并在设备上点「允许」。
echo 关闭服务: 关闭名为「S4向导服务」的最小化窗口。
echo.
pause

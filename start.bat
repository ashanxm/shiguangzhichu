@echo off
chcp 65001 >nul
cd /d "%~dp0"
title 食光智厨 - 一键启动

echo ============================================
echo   食光智厨  一键启动
echo   前端 + API 由后端统一托管，访问 :3001
echo   关闭本窗口即可停止服务
echo ============================================
echo.

where node >nul 2>&1
if errorlevel 1 goto :noNode

if not exist "node_modules" goto :installDeps
goto :checkEnv

:installDeps
echo [启动] 首次运行，正在安装依赖...
call npm.cmd install
if errorlevel 1 goto :npmFail
goto :checkEnv

:checkEnv
if not exist ".env" (
    echo [警告] 未找到 .env，AI 功能将不可用。
    echo        请复制 .env.example 为 .env 并填入 GLM_API_KEY。
)

if not exist "dist\index.html" goto :buildFrontend
goto :checkPort

:buildFrontend
echo [启动] 首次运行，正在构建前端...
call npm.cmd run build
if errorlevel 1 goto :buildFail
goto :checkPort

:checkPort
netstat -ano | findstr ":3001 " | findstr "LISTENING" >nul 2>&1
if not errorlevel 1 goto :openOnly

echo [启动] 启动后端服务（端口 3001）...
ping -n 2 127.0.0.1 >nul
start "" "http://localhost:3001/"
echo [运行中] 服务已启动，浏览器已打开。关闭本窗口停止服务。
echo.
node server\index.js
goto :eof

:openOnly
echo [提示] 端口 3001 已有服务在运行，直接打开浏览器。
start "" "http://localhost:3001/"
goto :eof

:noNode
echo [错误] 未检测到 Node.js，请先安装 Node.js 并加入 PATH。
pause
exit /b 1

:npmFail
echo [错误] 依赖安装失败，请检查网络后重试。
pause
exit /b 1

:buildFail
echo [错误] 前端构建失败。
pause
exit /b 1
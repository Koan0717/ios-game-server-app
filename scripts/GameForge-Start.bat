@echo off
chcp 65001 >nul
title GameForge Windows Desktop Launcher
cd /d "%~dp0"

set RUNTIME_MODE=native
set PORT=8080
set DATA_DIR=%~dp0data

if not exist "%DATA_DIR%" mkdir "%DATA_DIR%"

if exist "%~dp0gameforge-backend.exe" (
  echo [GameForge] Starting native backend on http://127.0.0.1:%PORT% ...
  start "GameForge Backend" /min "%~dp0gameforge-backend.exe"
  timeout /t 2 /nobreak >nul
)

if exist "%~dp0gameforge_app.exe" (
  start "" "%~dp0gameforge_app.exe"
) else (
  echo [ERROR] gameforge_app.exe not found in %~dp0
  pause
)

@echo off
chcp 65001 >nul
title Servidor On-PC - Monitoramento de Rede
cd /d "%~dp0"

rem Permite ao servidor se reiniciar sozinho ao trocar a porta pelo painel
set ONPC_LAUNCHER=1

:inicio
echo ==============================================================
echo           INICIANDO SERVIDOR ON-PC NETWORK MONITOR
echo ==============================================================
echo.

node server/index.js

rem Codigo 75 = reinicio solicitado pelo painel (troca de porta)
if %errorlevel%==75 (
  echo.
  echo Reiniciando com as novas configuracoes...
  timeout /t 1 /nobreak >nul
  goto inicio
)

pause

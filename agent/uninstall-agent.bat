@echo off
chcp 65001 >nul
title Desinstalador do Agente On-PC

net session >nul 2>&1
if %errorLevel% neq 0 (
    echo [ERRO] Execute como ADMINISTRADOR para desinstalar.
    pause
    exit /b 1
)

echo ==============================================================
echo        DESINSTALANDO AGENTE ON-PC
echo ==============================================================

echo [*] Removendo tarefa agendada...
schtasks /delete /tn "OnPcAgentTask" /f >nul 2>&1

echo [*] Finalizando processos do agente...
taskkill /F /FI "WINDOWTITLE eq *agent.ps1*" >nul 2>&1
taskkill /F /IM wscript.exe >nul 2>&1

echo [*] Removendo pastas de instalacao...
if exist "C:\OnPcAgent" rmdir /S /Q "C:\OnPcAgent"
if exist "C:\ProgramData\OnPcAgent" rmdir /S /Q "C:\ProgramData\OnPcAgent"

echo.
echo [SUCESSO] Agente On-PC removido completamente deste computador!
pause

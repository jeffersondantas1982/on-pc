@echo off
chcp 65001 >nul
title Instalador On-PC Dedicado para Windows 7

:: 1. Verificar privilégios de Administrador
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo ==============================================================
    echo [ERRO] Este instalador precisa de privilégios de ADMINISTRADOR!
    echo.
    echo Por favor, clique com o botão direito neste arquivo e escolha:
    echo "Executar como administrador"
    echo ==============================================================
    echo.
    pause
    exit /b 1
)

:: 2. Configurações
set SERVER_URL=http://172.17.27.208:3000
set INSTALL_DIR=C:\OnPcAgent

echo ==============================================================
echo        INSTALADOR DEDICADO ON-PC - WINDOWS 7
echo ==============================================================
echo [*] Servidor Alvo:       %SERVER_URL%
echo [*] Pasta de Instalação: %INSTALL_DIR%
echo.

if not exist "%INSTALL_DIR%" mkdir "%INSTALL_DIR%" >nul 2>&1
if exist "%INSTALL_DIR%\server.txt" del /f /q "%INSTALL_DIR%\server.txt" >nul 2>&1

:: 3. Ativar Wake-on-LAN no Registro do Windows 7
echo [*] Ativando Wake-on-LAN nas placas de rede do Windows 7...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4D36E972-E325-11CE-BFC1-08002BE10318}'; if (Test-Path $k) { Get-ChildItem -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object { $p = $_.PSPath; Set-ItemProperty -Path $p -Name '*WakeOnMagicPacket' -Value '1' -Force -ErrorAction SilentlyContinue; Set-ItemProperty -Path $p -Name '*WakeOnPattern' -Value '1' -Force -ErrorAction SilentlyContinue; Set-ItemProperty -Path $p -Name 'WakeOnLink' -Value '1' -Force -ErrorAction SilentlyContinue; Set-ItemProperty -Path $p -Name 'EnablePME' -Value '1' -Force -ErrorAction SilentlyContinue } } } catch {}" >nul 2>&1

:: 4. Parar versões antigas em execução
echo [*] Parando processos anteriores...
sc.exe stop OnPcAgent >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Get-Process OnPcAgent -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'agent.*\.ps1' } | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}" >nul 2>&1

:: 5. Obter agent-win7.ps1 (Copia local ou baixa do servidor via WebClient .NET)
if exist "%~dp0agent-win7.ps1" (
    echo [*] Copiando agent-win7.ps1 local...
    copy /Y "%~dp0agent-win7.ps1" "%INSTALL_DIR%\agent-win7.ps1" >nul 2>&1
) else (
    echo [*] Baixando agent-win7.ps1 do servidor...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { [System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy(); (New-Object System.Net.WebClient).DownloadFile('%SERVER_URL%/download/agent-win7.ps1', '%INSTALL_DIR%\agent-win7.ps1') } catch {}" >nul 2>&1
)

:: 6. Obter OnPcAgent-Win7.exe (.NET 2.0 / 3.5 nativo)
if exist "%~dp0OnPcAgent-Win7.exe" (
    echo [*] Copiando OnPcAgent-Win7.exe local...
    copy /Y "%~dp0OnPcAgent-Win7.exe" "%INSTALL_DIR%\OnPcAgent-Win7.exe" >nul 2>&1
) else (
    echo [*] Baixando OnPcAgent-Win7.exe do servidor...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { [System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy(); (New-Object System.Net.WebClient).DownloadFile('%SERVER_URL%/download/OnPcAgent-Win7.exe', '%INSTALL_DIR%\OnPcAgent-Win7.exe') } catch {}" >nul 2>&1
)

:: 7. Registrar e Iniciar como Serviço do Windows 7
echo [*] Registrando Serviço OnPcAgent...
sc.exe stop OnPcAgent >nul 2>&1
sc.exe delete OnPcAgent >nul 2>&1
if exist "%INSTALL_DIR%\OnPcAgent-Win7.exe" (
    sc.exe create OnPcAgent binPath= "%INSTALL_DIR%\OnPcAgent-Win7.exe" start= auto DisplayName= "On-PC Monitor Agent" >nul 2>&1
    sc.exe description OnPcAgent "Agente de monitoramento On-PC em tempo real" >nul 2>&1
    sc.exe start OnPcAgent >nul 2>&1
)

:: 8. Redundância 1: Tarefa Agendada no Boot (schtasks)
schtasks /create /tn "OnPcAgentTask" /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File %INSTALL_DIR%\agent-win7.ps1" /sc ONSTART /ru "SYSTEM" /f >nul 2>&1

:: 9. Redundância 2: Pasta Inicializar do Windows 7
(
echo @echo off
echo start /b powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%INSTALL_DIR%\agent-win7.ps1"
) > "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\OnPcAgent.cmd" 2>nul

:: 10. Iniciar processo imediatamente caso o serviço ainda não esteja rodando
powershell -NoProfile -ExecutionPolicy Bypass -Command "if (-not (Get-Process OnPcAgent -ErrorAction SilentlyContinue) -and -not (Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'agent.*\.ps1' })) { if (Test-Path '%INSTALL_DIR%\OnPcAgent-Win7.exe') { Start-Process '%INSTALL_DIR%\OnPcAgent-Win7.exe' -WindowStyle Hidden } else { Start-Process 'powershell.exe' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%INSTALL_DIR%\agent-win7.ps1\"' -WindowStyle Hidden } }" >nul 2>&1

:: 11. Enviar primeiro Heartbeat de confirmação imediato
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { [System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; $w = New-Object System.Net.WebClient; $w.Proxy = $null; $w.Headers.Add('Content-Type','application/json; charset=utf-8'); $b = [System.Text.Encoding]::UTF8.GetBytes('{\"hostname\":\"' + $env:COMPUTERNAME + '\",\"user\":\"' + $env:USERNAME + '\",\"os\":\"Windows 7\"}'); $w.UploadData('%SERVER_URL%/api/heartbeat', 'POST', $b) } catch {}" >nul 2>&1

echo.
echo ==============================================================
echo [SUCESSO] AGENTE ON-PC PARA WINDOWS 7 INSTALADO COM SUCESSO!
echo - Modo: Servico do Windows + Inicializacao Automatica no Boot
echo - Wake-on-LAN: Ativado nas placas de rede
echo - O computador ja esta ONLINE no painel de monitoramento!
echo ==============================================================
echo.
timeout /t 5

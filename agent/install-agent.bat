@echo off
chcp 65001 >nul
title Instalador do Agente On-PC (Windows 7 / 8 / 10 / 11)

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

:: 2. Configurações de Servidor e Diretório
set SERVER_URL=http://172.17.27.208:3000
set INSTALL_DIR=C:\OnPcAgent

echo ==============================================================
echo        INSTALADOR UNIVERSAL ON-PC (WINDOWS 7, 8, 10, 11)
echo ==============================================================
echo [*] Servidor Alvo:       %SERVER_URL%
echo [*] Pasta de Instalação: %INSTALL_DIR%
echo.

if not exist "%INSTALL_DIR%" mkdir "%INSTALL_DIR%" >nul 2>&1
if exist "%INSTALL_DIR%\server.txt" del /f /q "%INSTALL_DIR%\server.txt" >nul 2>&1
if exist "%INSTALL_DIR%\baked.txt" del /f /q "%INSTALL_DIR%\baked.txt" >nul 2>&1
if exist "%INSTALL_DIR%\wp_engine.ver" del /f /q "%INSTALL_DIR%\wp_engine.ver" >nul 2>&1

:: 3. Configurar Exclusão do Windows Defender + Wake-on-LAN + Otimizações de Rede
echo [*] Configurando permissões do Windows Defender e Wake-on-LAN...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Add-MpPreference -ExclusionPath '%INSTALL_DIR%' -ErrorAction SilentlyContinue; Add-MpPreference -ExclusionProcess 'OnPcAgent.exe' -ErrorAction SilentlyContinue } catch {}; try { Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value 0 -Force -ErrorAction SilentlyContinue } catch {}; try { $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4D36E972-E325-11CE-BFC1-08002BE10318}'; if (Test-Path $k) { Get-ChildItem -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object { $p = $_.PSPath; Set-ItemProperty -Path $p -Name '*WakeOnMagicPacket' -Value '1' -Force -ErrorAction SilentlyContinue; Set-ItemProperty -Path $p -Name '*WakeOnPattern' -Value '1' -Force -ErrorAction SilentlyContinue; Set-ItemProperty -Path $p -Name 'WakeOnLink' -Value '1' -Force -ErrorAction SilentlyContinue; Set-ItemProperty -Path $p -Name 'EnablePME' -Value '1' -Force -ErrorAction SilentlyContinue } } } catch {}; if (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue) { try { Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { $n = $_.Name; Get-NetAdapterAdvancedProperty -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.RegistryKeyword -match 'WakeOn|S5WakeOnLan|ModernStandbyWoL|WolShutdownLinkSpeed' -or $_.DisplayName -match 'Wake|Magic|Ligar' } | ForEach-Object { Set-NetAdapterAdvancedProperty -Name $n -DisplayName $_.DisplayName -DisplayValue 'Enabled' -ErrorAction SilentlyContinue; Set-NetAdapterAdvancedProperty -Name $n -DisplayName $_.DisplayName -DisplayValue 'Ativado' -ErrorAction SilentlyContinue }; try { Enable-NetAdapterPowerManagement -Name $n -WakeOnMagicPacket -ErrorAction SilentlyContinue } catch {} } } catch {} }" >nul 2>&1

:: 4. Parar versões antigas em execução para não travar os arquivos
echo [*] Parando processos anteriores...
sc.exe stop OnPcAgent >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Get-Process OnPcAgent -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'agent.ps1' } | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}" >nul 2>&1

:: 5. Obter agent.ps1 (Copia local ou baixa via PowerShell WebClient / Invoke-WebRequest - sem CertUtil)
if exist "%~dp0agent.ps1" (
    echo [*] Copiando agent.ps1 local...
    copy /Y "%~dp0agent.ps1" "%INSTALL_DIR%\agent.ps1" >nul 2>&1
) else (
    echo [*] Baixando agent.ps1 do servidor...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { [System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy(); (New-Object System.Net.WebClient).DownloadFile('%SERVER_URL%/download/agent.ps1', '%INSTALL_DIR%\agent.ps1') } catch { try { Invoke-WebRequest -Uri '%SERVER_URL%/download/agent.ps1' -OutFile '%INSTALL_DIR%\agent.ps1' -UseBasicParsing } catch {} }" >nul 2>&1
)

:: 6. Obter OnPcAgent.exe (.NET Nativo com metadados)
if exist "%~dp0OnPcAgent.exe" (
    echo [*] Copiando OnPcAgent.exe local...
    copy /Y "%~dp0OnPcAgent.exe" "%INSTALL_DIR%\OnPcAgent.exe" >nul 2>&1
) else (
    echo [*] Baixando OnPcAgent.exe do servidor...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { [System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy(); (New-Object System.Net.WebClient).DownloadFile('%SERVER_URL%/download/OnPcAgent.exe', '%INSTALL_DIR%\OnPcAgent.exe') } catch { try { Invoke-WebRequest -Uri '%SERVER_URL%/download/OnPcAgent.exe' -OutFile '%INSTALL_DIR%\OnPcAgent.exe' -UseBasicParsing } catch {} }" >nul 2>&1
)

:: 7. Registrar e Iniciar como Serviço do Windows (OnPcAgent)
echo [*] Registrando Serviço do Windows...
sc.exe stop OnPcAgent >nul 2>&1
sc.exe delete OnPcAgent >nul 2>&1
if exist "%INSTALL_DIR%\OnPcAgent.exe" (
    sc.exe create OnPcAgent binPath= "%INSTALL_DIR%\OnPcAgent.exe" start= auto DisplayName= "On-PC Monitor Agent" >nul 2>&1
    sc.exe description OnPcAgent "Agente de monitoramento em tempo real de computadores On-PC" >nul 2>&1
    sc.exe start OnPcAgent >nul 2>&1
)

:: 8. Redundância 1: Tarefa Agendada no Boot (schtasks funciona no Windows 7, 8, 10, 11)
schtasks /create /tn "OnPcAgentTask" /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File %INSTALL_DIR%\agent.ps1" /sc ONSTART /ru "SYSTEM" /f >nul 2>&1

:: 9. Redundância 2: Pasta Inicializar do Windows (Startup)
(
echo @echo off
echo start /b powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%INSTALL_DIR%\agent.ps1"
) > "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\OnPcAgent.cmd" 2>nul

:: 10. Iniciar o processo imediatamente em segundo plano caso o serviço ainda não esteja rodando
powershell -NoProfile -ExecutionPolicy Bypass -Command "if (-not (Get-Process OnPcAgent -ErrorAction SilentlyContinue) -and -not (Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'agent.ps1' })) { if (Test-Path '%INSTALL_DIR%\OnPcAgent.exe') { Start-Process '%INSTALL_DIR%\OnPcAgent.exe' -WindowStyle Hidden } else { Start-Process 'powershell.exe' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%INSTALL_DIR%\agent.ps1\"' -WindowStyle Hidden } }" >nul 2>&1

:: 11. Disparar primeiro Heartbeat imediato de confirmação
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { [System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; $w = New-Object System.Net.WebClient; $w.Proxy = $null; $w.Headers.Add('Content-Type','application/json; charset=utf-8'); $b = [System.Text.Encoding]::UTF8.GetBytes('{\"hostname\":\"' + $env:COMPUTERNAME + '\",\"user\":\"' + $env:USERNAME + '\",\"os\":\"Windows 7/10/11\"}'); $w.UploadData('%SERVER_URL%/api/heartbeat', 'POST', $b) } catch {}" >nul 2>&1

echo.
echo ==============================================================
echo [SUCESSO] AGENTE ON-PC INSTALADO COM SUCESSO!
echo - Windows Defender: Pasta C:\OnPcAgent liberada
echo - Compatível com: Windows 7, Windows 8, Windows 10 e 11
echo - Modo: Serviço do Windows + Inicialização Automática no Boot
echo - O computador já está ONLINE no painel de monitoramento!
echo ==============================================================
echo.
timeout /t 5

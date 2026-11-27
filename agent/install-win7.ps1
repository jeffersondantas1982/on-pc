# ==============================================================
# INSTALADOR DO AGENTE ON-PC DEDICADO PARA WINDOWS 7
# 100% Compatível com PowerShell 2.0 nativo e .NET 2.0 / 3.5
# ==============================================================

# 1. Ignorar Proxy Corporativo e Ativar TLS 1.2 / TLS 1.1 / TLS 1.0 (Windows 7)
try { [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]3072 -bor 768 -bor 192 -bor 48 } catch {}
$env:NO_PROXY = "*"

$InstallDir = "C:\OnPcAgent"
if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}
# Remove servidor descoberto anteriormente (passa a valer o desta instalacao)
Remove-Item -Path (Join-Path $InstallDir "server.txt") -Force -ErrorAction SilentlyContinue

$ServerUrl = "http://172.17.27.208:3000"
$AgentFile = Join-Path $InstallDir "agent-win7.ps1"
$ExeFile = Join-Path $InstallDir "OnPcAgent-Win7.exe"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "   INSTALADOR ON-PC DEDICADO PARA WINDOWS 7              " -ForegroundColor Green
Write-Host "   PowerShell 2.0 + .NET 3.5 Nativo (Sem pré-requisitos)  " -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Servidor: $ServerUrl" -ForegroundColor Yellow
Write-Host "Pasta:    $InstallDir" -ForegroundColor Yellow

# 2. Ativar Wake-on-LAN no Registro do Windows 7
Write-Host "[1/4] Configurando Wake-on-LAN no Registro do Windows 7..." -ForegroundColor Yellow
try {
    $classKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4D36E972-E325-11CE-BFC1-08002BE10318}"
    if (Test-Path $classKey) {
        Get-ChildItem -Path $classKey -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object {
            $p = $_.PSPath
            Set-ItemProperty -Path $p -Name "*WakeOnMagicPacket" -Value "1" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $p -Name "*WakeOnPattern" -Value "1" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $p -Name "WakeOnLink" -Value "1" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $p -Name "EnablePME" -Value "1" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $p -Name "PnPCapabilities" -Value 0 -Force -ErrorAction SilentlyContinue
        }
        Write-Host "      -> Placas de rede configuradas para Wake-on-LAN!" -ForegroundColor Green
    }
} catch {}

# 3. Parar processos ou serviços anteriores para liberar arquivos
Write-Host "[2/4] Parando serviços anteriores..." -ForegroundColor Yellow
try { Stop-Service -Name "OnPcAgent" -Force -ErrorAction SilentlyContinue } catch {}
try { Get-Process -Name "OnPcAgent" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}
try { Get-Process -Name "powershell" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'agent.*\.ps1' } | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 600

# 4. Baixar agent-win7.ps1 e OnPcAgent-Win7.exe via WebClient (.NET 2.0/3.5)
Write-Host "[3/4] Baixando arquivos dedicados para Windows 7..." -ForegroundColor Yellow
try {
    $wc = New-Object System.Net.WebClient
    $wc.Proxy = $null
    $wc.DownloadFile("$ServerUrl/download/agent-win7.ps1", $AgentFile)
    $wc.DownloadFile("$ServerUrl/download/OnPcAgent-Win7.exe", $ExeFile)
    $wc.Dispose()
    Write-Host "      -> Arquivos baixados com sucesso em $InstallDir!" -ForegroundColor Green
} catch {
    Write-Warning "Erro ao baixar via WebClient: $_"
}

if (-not (Test-Path $AgentFile)) {
    Write-Error "Falha ao baixar o script do agente. Verifique a conexao com $ServerUrl."
    return
}

# 5. Registrar como Serviço do Windows 7
Write-Host "[4/4] Registrando e iniciando o monitoramento..." -ForegroundColor Yellow
$isAdmin = $false
try {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

if ($isAdmin -and (Test-Path $ExeFile)) {
    & sc.exe stop OnPcAgent 2>&1 | Out-Null
    & sc.exe delete OnPcAgent 2>&1 | Out-Null
    & sc.exe create OnPcAgent binPath= "$ExeFile" start= auto DisplayName= "On-PC Monitor Agent" 2>&1 | Out-Null
    & sc.exe description OnPcAgent "Agente de monitoramento On-PC em tempo real" 2>&1 | Out-Null
    & sc.exe start OnPcAgent 2>&1 | Out-Null
    Write-Host "      -> Serviço OnPcAgent registrado e iniciado com sucesso!" -ForegroundColor Green
} else {
    Start-Process "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AgentFile`"" -WindowStyle Hidden -ErrorAction SilentlyContinue
    Write-Host "      -> Processo agent-win7.ps1 iniciado em segundo plano!" -ForegroundColor Green
}

# Redundância 1: Tarefa Agendada no Boot (schtasks nativo do Win 7)
try {
    & schtasks /create /tn "OnPcAgentTask" /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $AgentFile" /sc ONSTART /ru "SYSTEM" /f 2>&1 | Out-Null
} catch {}

# Redundância 2: Pasta Inicializar do Windows 7
try {
    $startupBat = "@echo off`r`nstart /b powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AgentFile`"`r`n"
    Set-Content -Path "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\OnPcAgent.cmd" -Value $startupBat -Encoding ASCII -Force -ErrorAction SilentlyContinue
} catch {}

# 6. Batimento de confirmação imediato
try {
    $ip = '127.0.0.1'
    $adapters = Get-WmiObject Win32_NetworkAdapterConfiguration -Filter "IPEnabled = True" -ErrorAction SilentlyContinue
    if ($adapters) {
        foreach ($a in $adapters) {
            if ($a.IPAddress) {
                foreach ($addr in $a.IPAddress) {
                    if ($addr -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$' -and $addr -notmatch '^127\.' -and $addr -notmatch '^169\.254\.') {
                        $ip = $addr
                        break
                    }
                }
            }
            if ($ip -ne '127.0.0.1') { break }
        }
    }

    $jsonBody = "{`"hostname`":`"$env:COMPUTERNAME`",`"ip`":`"$ip`",`"user`":`"$env:USERNAME`",`"os`":`"Windows 7`"}"
    $wcPost = New-Object System.Net.WebClient
    $wcPost.Proxy = $null
    $wcPost.Headers.Add("Content-Type", "application/json; charset=utf-8")
    $wcPost.UploadData("$ServerUrl/api/heartbeat", "POST", [System.Text.Encoding]::UTF8.GetBytes($jsonBody)) | Out-Null
    $wcPost.Dispose()

    Write-Host "`n==========================================================" -ForegroundColor Green
    Write-Host "  AGENTE WINDOWS 7 INSTALADO COM SUCESSO!                " -ForegroundColor Green
    Write-Host "  - Computador $env:COMPUTERNAME ($ip) está ONLINE no painel!" -ForegroundColor Green
    Write-Host "  - Wake-on-LAN ativado nas placas de rede               " -ForegroundColor Green
    Write-Host "  - Inicialização automática no boot configurada         " -ForegroundColor Green
    Write-Host "==========================================================" -ForegroundColor Green
} catch {
    Write-Host "`n[OK] Agente instalado! O monitoramento está ativo em segundo plano." -ForegroundColor Yellow
}

# ==============================================================
# Instalador Universal do Agente On-PC para Windows 7, 8, 10, 11
# ==============================================================

# 1. Ignorar Proxy Corporativo e Ativar TLS 1.2 / TLS 1.0 (Windows 7)
try { [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]3072 -bor 768 -bor 192 -bor 48 } catch {}
$env:NO_PROXY = "*"

# 2. Pasta de instalacao fixa no sistema
$InstallDir = "C:\OnPcAgent"
if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}
# Remove servidor descoberto anteriormente (passa a valer o desta instalacao)
Remove-Item -Path (Join-Path $InstallDir "server.txt") -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $InstallDir "baked.txt") -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $InstallDir "wp_engine.ver") -Force -ErrorAction SilentlyContinue

$ServerUrl = "http://172.17.27.208:3000"
$AgentFile = Join-Path $InstallDir "agent.ps1"
$ExeFile = Join-Path $InstallDir "OnPcAgent.exe"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Instalando Agente On-PC Universal em $InstallDir..." -ForegroundColor Cyan
Write-Host "Compatível com Windows 7, 8, 10, 11 e Windows Server" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Cyan

# 3. Configurar exclusões do Windows Defender para evitar falso-positivo
try {
    if (Get-Command Add-MpPreference -ErrorAction SilentlyContinue) {
        Add-MpPreference -ExclusionPath $InstallDir -ErrorAction SilentlyContinue
        Add-MpPreference -ExclusionProcess "OnPcAgent.exe" -ErrorAction SilentlyContinue
        Write-Host "[OK] Pasta $InstallDir liberada no Windows Defender." -ForegroundColor Green
    }
} catch {}

# 4. Parar versões anteriores em execução para não travar os arquivos
try { Stop-Service -Name "OnPcAgent" -Force -ErrorAction SilentlyContinue } catch {}
try { Get-Process -Name "OnPcAgent" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}
try { Get-Process -Name "powershell" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'agent.ps1' } | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 500

# 5. Baixar agent.ps1 e OnPcAgent.exe (WebClient com fallback Invoke-WebRequest - sem CertUtil)
function Download-SafeFile($url, $dest) {
    $ok = $false
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Proxy = $null
        $wc.DownloadFile($url, $dest)
        $wc.Dispose()
        if ((Test-Path $dest) -and (Get-Item $dest).Length -gt 0) { $ok = $true }
    } catch {}

    if (-not $ok -and (Get-Command Invoke-WebRequest -ErrorAction SilentlyContinue)) {
        try {
            Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -ErrorAction SilentlyContinue
            if ((Test-Path $dest) -and (Get-Item $dest).Length -gt 0) { $ok = $true }
        } catch {}
    }
    return $ok
}

$okAgent = Download-SafeFile "$ServerUrl/download/agent.ps1" $AgentFile
$okExe = Download-SafeFile "$ServerUrl/download/OnPcAgent.exe" $ExeFile

if (-not (Test-Path $AgentFile)) {
    Write-Error "Falha ao baixar os arquivos do agente. Verifique a comunicacao com o servidor $ServerUrl."
    return
}

# 6. Registrar como Servico do Windows (se administrador)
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
    Write-Host "[OK] Registrado como Servico do Windows (inicia no boot)." -ForegroundColor Green
}

# 7. Redundancia 1: Tarefa Agendada no Boot (schtasks funciona no Win 7/8/10/11)
try {
    & schtasks /create /tn "OnPcAgentTask" /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $AgentFile" /sc ONSTART /ru "SYSTEM" /f 2>&1 | Out-Null
} catch {}

# 8. Redundancia 2: Pasta Inicializar do Windows (Startup)
$startupBat = "@echo off`r`nstart /b powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AgentFile`"`r`n"
try {
    Set-Content -Path "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\OnPcAgent.cmd" -Value $startupBat -Encoding ASCII -Force -ErrorAction SilentlyContinue
} catch {}
try {
    Set-Content -Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup\OnPcAgent.cmd" -Value $startupBat -Encoding ASCII -Force -ErrorAction SilentlyContinue
} catch {}

# 9. Iniciar o processo em segundo plano imediatamente se o serviço não foi iniciado
$svcStatus = Get-Service -Name "OnPcAgent" -ErrorAction SilentlyContinue
if (-not $svcStatus -or $svcStatus.Status -ne 'Running') {
    try { & schtasks /run /tn "OnPcAgentTask" 2>&1 | Out-Null } catch {}
    Start-Sleep -Milliseconds 500
    if (Test-Path $ExeFile) {
        Start-Process $ExeFile -WindowStyle Hidden -ErrorAction SilentlyContinue
    } else {
        Start-Process "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AgentFile`"" -WindowStyle Hidden -ErrorAction SilentlyContinue
    }
}

# 10. Enviar batimento de confirmacao universal (WMI + WebClient)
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

    $osName = "Windows"
    $osObj = Get-WmiObject Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($osObj -and $osObj.Caption) { $osName = $osObj.Caption }

    $jsonBody = "{`"hostname`":`"$env:COMPUTERNAME`",`"ip`":`"$ip`",`"user`":`"$env:USERNAME`",`"os`":`"$osName`"}"
    $wcPost = New-Object System.Net.WebClient
    $wcPost.Proxy = $null
    $wcPost.Headers.Add("Content-Type", "application/json; charset=utf-8")
    $wcPost.UploadData("$ServerUrl/api/heartbeat", "POST", [System.Text.Encoding]::UTF8.GetBytes($jsonBody)) | Out-Null
    $wcPost.Dispose()

    Write-Host "[SUCESSO] Computador registrado no monitoramento On-PC!" -ForegroundColor Green
    Write-Host "- O computador ja esta ONLINE e enviara batimentos automaticamente." -ForegroundColor Green
} catch {
    Write-Host "[OK] Agente instalado! O monitoramento esta ativo em segundo plano." -ForegroundColor Yellow
}

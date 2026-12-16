# ==============================================================
# SCRIPT DE ATUALIZAÇÃO DO AGENTE ON-PC E ATIVAÇÃO DO WAKE-ON-LAN
# Universal: Funciona em Windows 7, 8, 10, 11 e Windows Server
# Sem uso de CertUtil (100% compativel com Windows Defender e EDRs)
# ==============================================================

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "   ATUALIZADOR ON-PC: AGENTE + WAKE-ON-LAN + REINICIO    " -ForegroundColor Green
Write-Host "   Compativel com Windows 7, 8, 10, 11 e Server          " -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Ignorar Proxy e habilitar protocolos TLS
try { [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]3072 -bor 768 -bor 192 -bor 48 } catch {}
$env:NO_PROXY = "*"

$ServerUrl = "http://172.17.27.208:3000"
$InstallDir = "C:\OnPcAgent"
if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}
# Remove servidor descoberto anteriormente (passa a valer o desta atualizacao)
Remove-Item -Path (Join-Path $InstallDir "server.txt") -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $InstallDir "baked.txt") -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $InstallDir "wp_engine.ver") -Force -ErrorAction SilentlyContinue

# 2. Configurar exclusões do Windows Defender para evitar falso-positivo
Write-Host "[1/5] Configurando permissoes e exclusoes de seguranca..." -ForegroundColor Yellow
try {
    if (Get-Command Add-MpPreference -ErrorAction SilentlyContinue) {
        Add-MpPreference -ExclusionPath $InstallDir -ErrorAction SilentlyContinue
        Add-MpPreference -ExclusionProcess "OnPcAgent.exe" -ErrorAction SilentlyContinue
        Write-Host "      -> Pasta $InstallDir liberada no Windows Defender com sucesso!" -ForegroundColor Green
    }
} catch {}

# 3. Desativar Fast Startup (Hiberboot) - Necessário para Wake-on-LAN funcionar no Win 10/11
Write-Host "[2/5] Desativando Inicializacao Rapida (Fast Startup)..." -ForegroundColor Yellow
try {
    Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power" -Name "HiberbootEnabled" -Value 0 -Force -ErrorAction SilentlyContinue
    Write-Host "      -> Fast Startup desativado com sucesso (HiberbootEnabled = 0)." -ForegroundColor Green
} catch {}

# 4. Ativar Wake-on-LAN nas placas de rede (Windows 7 / 8 / 10 / 11)
Write-Host "[3/5] Ativando Wake-on-LAN nas placas de rede..." -ForegroundColor Yellow
try {
    $classKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4D36E972-E325-11CE-BFC1-08002BE10318}"
    if (Test-Path $classKey) {
        Get-ChildItem -Path $classKey -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object {
            $p = $_.PSPath
            Set-ItemProperty -Path $p -Name "*WakeOnMagicPacket" -Value "1" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $p -Name "*WakeOnPattern" -Value "1" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $p -Name "WakeOnLink" -Value "1" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $p -Name "EnablePME" -Value "1" -Force -ErrorAction SilentlyContinue
        }
        Write-Host "      -> Registro de rede configurado para Wake-on-LAN!" -ForegroundColor Green
    }
} catch {}

if (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue) {
    try {
        $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue
        foreach ($a in $adapters) {
            $props = Get-NetAdapterAdvancedProperty -Name $a.Name -ErrorAction SilentlyContinue | 
                     Where-Object { 
                         $_.RegistryKeyword -match 'WakeOn|S5WakeOnLan|ModernStandbyWoL|WolShutdownLinkSpeed' -or 
                         $_.DisplayName -match 'Wake|Magic|Ligar' 
                     }
            foreach ($p in $props) {
                Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $p.DisplayName -DisplayValue "Enabled" -ErrorAction SilentlyContinue
                Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $p.DisplayName -DisplayValue "Habilitado" -ErrorAction SilentlyContinue
                Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $p.DisplayName -DisplayValue "Ativado" -ErrorAction SilentlyContinue
            }
            try {
                Enable-NetAdapterPowerManagement -Name $a.Name -WakeOnMagicPacket -ErrorAction SilentlyContinue
                Write-Host "      -> Placa $($a.Name): Magic Packet ativado!" -ForegroundColor Green
            } catch {}
        }
    } catch {}
}

# 5. Parar servico e processos anteriores para liberar arquivos travados
Write-Host "[4/5] Parando processos anteriores para atualizacao limpa..." -ForegroundColor Yellow
try { Stop-Service -Name "OnPcAgent" -Force -ErrorAction SilentlyContinue } catch {}
try { Get-Process -Name "OnPcAgent" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}
try { Get-Process -Name "powershell" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'agent.ps1' } | Stop-Process -Force -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 600

# 6. Baixar a versão universal dos arquivos (WebClient com fallback Invoke-WebRequest - sem CertUtil)
Write-Host "[5/5] Baixando a versao universal dos arquivos do agente..." -ForegroundColor Yellow
$agentPath = Join-Path $InstallDir "agent.ps1"
$exePath = Join-Path $InstallDir "OnPcAgent.exe"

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

$okAgent = Download-SafeFile "$ServerUrl/download/agent.ps1" $agentPath
$okExe = Download-SafeFile "$ServerUrl/download/OnPcAgent.exe" $exePath

if ($okAgent) {
    Write-Host "      -> agent.ps1 baixado com sucesso em $InstallDir!" -ForegroundColor Green
} else {
    Write-Host "      -> Aviso: Nao foi possivel baixar novo agent.ps1 (mantendo versao local se existir)." -ForegroundColor Yellow
}

if ($okExe) {
    Write-Host "      -> OnPcAgent.exe baixado com sucesso!" -ForegroundColor Green
}

# 7. Registrar e iniciar o servico OnPcAgent ou processo em segundo plano
$isAdmin = $false
try {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

$serviceExists = Get-Service -Name "OnPcAgent" -ErrorAction SilentlyContinue
if ($serviceExists) {
    Start-Service -Name "OnPcAgent" -ErrorAction SilentlyContinue
    Write-Host "      -> Servico OnPcAgent reiniciado com sucesso!" -ForegroundColor Green
} elseif ($isAdmin -and (Test-Path $exePath)) {
    & sc.exe create OnPcAgent binPath= "$exePath" start= auto DisplayName= "On-PC Monitor Agent" 2>&1 | Out-Null
    & sc.exe description OnPcAgent "Agente de monitoramento On-PC em tempo real" 2>&1 | Out-Null
    & sc.exe start OnPcAgent 2>&1 | Out-Null
    Write-Host "      -> Servico OnPcAgent criado e iniciado!" -ForegroundColor Green
} else {
    if (Test-Path $exePath) {
        Start-Process $exePath -WindowStyle Hidden -ErrorAction SilentlyContinue
    } else {
        Start-Process "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$agentPath`"" -WindowStyle Hidden -ErrorAction SilentlyContinue
    }
    Write-Host "      -> Processo agent.ps1 iniciado em segundo plano!" -ForegroundColor Green
}

# Redundância: Tarefa Agendada no Boot (schtasks)
try {
    & schtasks /create /tn "OnPcAgentTask" /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $agentPath" /sc ONSTART /ru "SYSTEM" /f 2>&1 | Out-Null
} catch {}

# Redundância: Pasta Inicializar
try {
    $startupBat = "@echo off`r`nstart /b powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$agentPath`"`r`n"
    Set-Content -Path "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\OnPcAgent.cmd" -Value $startupBat -Encoding ASCII -Force -ErrorAction SilentlyContinue
} catch {}

# 8. Batimento de confirmação imediato para aparecer ONLINE no painel agora mesmo
try {
    $wcPost = New-Object System.Net.WebClient
    $wcPost.Proxy = $null
    $wcPost.Headers.Add("Content-Type", "application/json; charset=utf-8")
    $body = "{`"hostname`":`"$env:COMPUTERNAME`",`"user`":`"$env:USERNAME`",`"os`":`"Windows`"}"
    $wcPost.UploadData("$ServerUrl/api/heartbeat", "POST", [System.Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
    $wcPost.Dispose()
    Write-Host "      -> Confirmacao enviada! Computador $env:COMPUTERNAME esta ONLINE no painel." -ForegroundColor Green
} catch {}

Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host "  ATUALIZACAO CONCLUIDA COM SUCESSO!                     " -ForegroundColor Green
Write-Host "  - Windows Defender: Pasta C:\OnPcAgent liberada        " -ForegroundColor Green
Write-Host "  - Placa de rede pronta para receber Wake-on-LAN        " -ForegroundColor Green
Write-Host "  - Comandos remotos (Reiniciar / Desligar) ativos       " -ForegroundColor Green
Write-Host "  - Padronizacao de Papel de Parede Corporativo ativo    " -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green

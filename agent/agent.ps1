<#
.SYNOPSIS
    Agente de Monitoramento On-PC Universal para Windows (Windows 7, 8, 10, 11 e Server).
.DESCRIPTION
    Coleta informações do computador (Hostname, IP, MAC, Usuário Logado, CPU, RAM, Uptime, Espaço em Disco)
    e envia um Heartbeat periódico para o servidor On-PC.
    Compatível com PowerShell 2.0+ (Windows 7 SP1 nativo) e PowerShell 5.1/7.x (Windows 10/11).
    Gerencia Wake-on-LAN e padronização remota de Papel de Parede Corporativo.
#>

[CmdletBinding()]
param (
    [string]$ServerUrl = "http://172.17.27.208:3000/api/heartbeat",
    [int]$IntervalSeconds = 15
)

$ErrorActionPreference = 'SilentlyContinue'

# 1. Ignorar Proxy Corporativo para comunicação local e ativar TLS 1.2 / TLS 1.0 (Windows 7)
try { [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]3072 -bor 768 -bor 192 -bor 48 } catch {}
$env:NO_PROXY = "*"

# 1.1 Configurar exclusão do Windows Defender (Windows 10/11)
try {
    if (Get-Command Add-MpPreference -ErrorAction SilentlyContinue) {
        Add-MpPreference -ExclusionPath "C:\OnPcAgent" -ErrorAction SilentlyContinue
        Add-MpPreference -ExclusionProcess "OnPcAgent.exe" -ErrorAction SilentlyContinue
    }
} catch {}

# 2. Compilar WinAPI para troca imediata do papel de parede
$winApiCode = @"
using System;
using System.Runtime.InteropServices;
public class WinAPI {
    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
"@
try {
    Add-Type -TypeDefinition $winApiCode -ErrorAction SilentlyContinue
} catch {}

# 3. Serializador / Desserializador JSON Universal (Compatível com PowerShell 2.0 do Win 7 e PS 5.1+)
function To-Json($data) {
    if (Get-Command ConvertTo-Json -ErrorAction SilentlyContinue) {
        try { return ($data | ConvertTo-Json -Compress) } catch {}
    }
    try {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction SilentlyContinue
        $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        return $js.Serialize($data)
    } catch {
        $parts = @()
        foreach ($k in $data.Keys) {
            $v = $data[$k]
            if ($null -eq $v) { $parts += "`"$k`":null" }
            elseif ($v -is [bool]) { $parts += "`"$k`":" + ($v.ToString().ToLower()) }
            elseif ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [float]) { $parts += "`"$k`":$v" }
            else {
                $clean = "$v" -replace '\\', '\\' -replace '"', '\"'
                $parts += "`"$k`":`"$clean`""
            }
        }
        return "{" + ($parts -join ",") + "}"
    }
}

function From-Json($str) {
    if (-not $str) { return $null }
    if (Get-Command ConvertFrom-Json -ErrorAction SilentlyContinue) {
        try { return ($str | ConvertFrom-Json) } catch {}
    }
    try {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction SilentlyContinue
        $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        return $js.DeserializeObject($str)
    } catch {
        return $null
    }
}

# 4. Coleta Universal de Métricas do Sistema (WMI puro, funciona desde o Windows 7 até o 11)
function Get-SystemMetrics {
    $hostname = $env:COMPUTERNAME

    # 1. IP e MAC Address Universal via WMI
    $ip = '127.0.0.1'
    $mac = '00-00-00-00-00-00'
    try {
        $adapters = Get-WmiObject Win32_NetworkAdapterConfiguration -Filter "IPEnabled = True" -ErrorAction SilentlyContinue
        if ($adapters) {
            foreach ($a in $adapters) {
                if ($a.IPAddress) {
                    foreach ($addr in $a.IPAddress) {
                        if ($addr -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$' -and $addr -notmatch '^127\.' -and $addr -notmatch '^169\.254\.') {
                            $ip = $addr
                            if ($a.MACAddress) { $mac = $a.MACAddress }
                            break
                        }
                    }
                }
                if ($ip -ne '127.0.0.1') { break }
            }
        }
    } catch {}

    # Fallback moderno se WMI não trouxe IP válido (Windows 10/11)
    if ($ip -eq '127.0.0.1' -and (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue)) {
        try {
            $found = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | 
                     Where-Object { $_.InterfaceAlias -notmatch 'Loopback|vEthernet|Virtual' -and $_.IPAddress -notmatch '^169\.254|^127\.' } | 
                     Select-Object -First 1
            if ($found) { $ip = $found.IPAddress }
        } catch {}
    }

    # 2. Usuário Logado
    $user = $env:USERNAME
    try {
        $cs = Get-WmiObject Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($cs -and $cs.UserName) {
            $u = $cs.UserName
            if ($u -match '\\') { $u = $u.Split('\')[1] }
            if ($u) { $user = $u }
        }
    } catch {}

    # 3. Sistema Operacional
    $os = "Windows"
    $osObj = $null
    try {
        $osObj = Get-WmiObject Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($osObj -and $osObj.Caption) { $os = $osObj.Caption }
    } catch {}

    # 4. Uso de Processador (CPU %)
    $cpu = 0
    try {
        $proc = Get-WmiObject Win32_Processor -ErrorAction SilentlyContinue | Measure-Object -Property LoadPercentage -Average
        if ($proc -and $proc.Average -ne $null) { $cpu = [math]::Round($proc.Average, 1) }
    } catch {}

    # 5. Uso de Memória RAM %
    $memUsage = 0
    try {
        if ($osObj -and $osObj.TotalVisibleMemorySize -gt 0) {
            $totalMem = $osObj.TotalVisibleMemorySize
            $freeMem = $osObj.FreePhysicalMemory
            $memUsage = [math]::Round((($totalMem - $freeMem) / $totalMem) * 100, 1)
        }
    } catch {}

    # 6. Uso do Disco C:
    $diskUsage = 0
    $diskFree = ""
    try {
        $disk = Get-WmiObject Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction SilentlyContinue
        if ($disk -and $disk.Size -gt 0) {
            $diskUsage = [math]::Round((($disk.Size - $disk.FreeSpace) / $disk.Size) * 100, 1)
            $freeGb = [math]::Round($disk.FreeSpace / 1GB, 1)
            $totalGb = [math]::Round($disk.Size / 1GB, 1)
            $diskFree = "$freeGb GB livres de $totalGb GB"
        }
    } catch {}

    # 7. Temperatura ACPI (se sensor disponível)
    $temp = $null
    try {
        $tz = Get-WmiObject -Namespace "root/wmi" -Class MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($tz -and $tz.CurrentTemperature -gt 2732) {
            $temp = [math]::Round(($tz.CurrentTemperature - 2732) / 10, 1)
        }
    } catch {}

    # 8. Uptime (Segundos de atividade)
    $uptime = 0
    try {
        if ($osObj -and $osObj.LastBootUpTime) {
            $bootTime = $osObj.ConvertToDateTime($osObj.LastBootUpTime)
            $uptime = [math]::Round(((Get-Date) - $bootTime).TotalSeconds)
        }
    } catch {}

    # 9. Versão do Papel de Parede Sincronizada Localmente
    $wpVer = 0
    try {
        if (Test-Path "C:\OnPcAgent\wallpaper.ver") {
            $val = (Get-Content -Path "C:\OnPcAgent\wallpaper.ver" -Raw).Trim()
            if ($val -match '^\d+$') { $wpVer = [int64]$val }
        }
    } catch {}

    return @{
        hostname              = $hostname
        ip                    = $ip
        mac                   = $mac
        user                  = $user
        os                    = $os
        cpu_usage             = $cpu
        memory_usage          = $memUsage
        disk_usage            = $diskUsage
        disk_free             = $diskFree
        temperature           = $temp
        uptime                = $uptime
        wallpaper_synced_ver  = $wpVer
    }
}

# 5. Habilitar Wake-on-LAN de forma compatível com Windows 7, 8, 10 e 11
function Enable-WakeOnLanFeatures {
    # Fast Startup (Windows 10/11)
    try {
        Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power" -Name "HiberbootEnabled" -Value 0 -Force -ErrorAction SilentlyContinue
    } catch {}

    # Habilitar no Registro para todos os Adaptadores de Rede (Windows 7, 8, 10, 11)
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
        }
    } catch {}

    # Habilitar via Cmdlets Modernos se disponíveis (Windows 10/11)
    if (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue) {
        try {
            $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue
            foreach ($adapter in $adapters) {
                $props = Get-NetAdapterAdvancedProperty -Name $adapter.Name -ErrorAction SilentlyContinue | 
                         Where-Object { 
                             $_.RegistryKeyword -match 'WakeOn|S5WakeOnLan|ModernStandbyWoL|WolShutdownLinkSpeed' -or 
                             $_.DisplayName -match 'Wake|Magic|Ligar' 
                         }
                foreach ($p in $props) {
                    Set-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $p.DisplayName -DisplayValue "Enabled" -ErrorAction SilentlyContinue
                    Set-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $p.DisplayName -DisplayValue "Habilitado" -ErrorAction SilentlyContinue
                    Set-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $p.DisplayName -DisplayValue "Ativado" -ErrorAction SilentlyContinue
                }
                try { Enable-NetAdapterPowerManagement -Name $adapter.Name -WakeOnMagicPacket -ErrorAction SilentlyContinue } catch {}
            }
        } catch {}
    }
}

# 6. Definir Papel de Parede Corporativo (compatível com Win 7, 8, 10, 11)
function Set-DesktopWallpaper {
    param(
        [string]$ImageUrl,
        [string]$Style = "Fill"
    )

    try {
        $destDir = "C:\OnPcAgent"
        if (-not (Test-Path $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        $destFile = Join-Path $destDir "wallpaper.jpg"

        # Baixar imagem via WebClient (funciona em todos os Windows)
        $wc = New-Object System.Net.WebClient
        $wc.Proxy = $null
        $wc.DownloadFile($ImageUrl, $destFile)
        $wc.Dispose()

        if (-not (Test-Path $destFile)) { return }

        $StyleVal = "10" # Fill
        $TileVal = "0"
        if ($Style -eq "Fit") { $StyleVal = "6" }
        elseif ($Style -eq "Stretch") { $StyleVal = "2" }
        elseif ($Style -eq "Center") { $StyleVal = "0" }
        elseif ($Style -eq "Tile") { $StyleVal = "0"; $TileVal = "1" }

        # 1. Registro do Usuário Atual (HKCU)
        try {
            Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name Wallpaper -Value $destFile -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name WallpaperStyle -Value $StyleVal -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name TileWallpaper -Value $TileVal -Force -ErrorAction SilentlyContinue
        } catch {}

        # 2. Registro de todos os perfis ativos (HKEY_USERS)
        try {
            Get-ChildItem -Path "Registry::HKEY_USERS" -ErrorAction SilentlyContinue | 
                Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notmatch '_Classes$' } | 
                ForEach-Object {
                    $userKey = "Registry::HKEY_USERS\$($_.PSChildName)\Control Panel\Desktop"
                    if (Test-Path $userKey) {
                        Set-ItemProperty -Path $userKey -Name Wallpaper -Value $destFile -Force -ErrorAction SilentlyContinue
                        Set-ItemProperty -Path $userKey -Name WallpaperStyle -Value $StyleVal -Force -ErrorAction SilentlyContinue
                        Set-ItemProperty -Path $userKey -Name TileWallpaper -Value $TileVal -Force -ErrorAction SilentlyContinue
                    }
                }
        } catch {}

        # 3. Política global de máquina (PersonalizationCSP no Windows 10/11)
        try {
            $cspKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP"
            if (-not (Test-Path $cspKey)) { New-Item -Path $cspKey -Force | Out-Null }
            Set-ItemProperty -Path $cspKey -Name "DesktopImagePath" -Value $destFile -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $cspKey -Name "DesktopImageUrl" -Value $destFile -Force -ErrorAction SilentlyContinue
        } catch {}

        # 4. WinAPI SystemParametersInfo para alteração imediata da área de trabalho
        try {
            [WinAPI]::SystemParametersInfo(0x0014, 0, $destFile, 0x01 -bor 0x02) | Out-Null
        } catch {}

        # 5. Forçar Explorer a redesenhar a tela
        try {
            & rundll32.exe user32.dll,UpdatePerUserSystemParameters 1, True
        } catch {}

        Write-Host "[$([DateTime]::Now.ToString('HH:mm:ss'))] [OK] Papel de parede corporativo aplicado com sucesso!" -ForegroundColor Green
    } catch {
        Write-Warning "Falha ao definir papel de parede: $_"
    }
}

# ==============================================================
# DESCOBERTA AUTOMATICA DO SERVIDOR (troca de rede / IP / porta)
# Compativel com PowerShell 2.0 (Windows 7) ate PowerShell 7
# ==============================================================
$ServerId = "__ONPC_SERVER_ID__"
$DiscoveryPort = 41234
$AgentListenPort = 41235
$ServerFile = "C:\OnPcAgent\server.txt"
$BakedServerUrl = $ServerUrl
$script:FailCount = 0
$script:SavedServerUrl = $null
$script:Listener = $null

function Read-SavedServer {
    try {
        if (Test-Path $ServerFile) {
            $v = ([System.IO.File]::ReadAllText($ServerFile)).Trim()
            if ($v -match '^https?://\S+/api/heartbeat$') { return $v }
        }
    } catch {}
    return $null
}

function Save-ServerUrl($url) {
    if ($script:SavedServerUrl -eq $url) { return }
    try {
        if (-not (Test-Path "C:\OnPcAgent")) { New-Item -ItemType Directory -Path "C:\OnPcAgent" -Force | Out-Null }
        [System.IO.File]::WriteAllText($ServerFile, $url)
        $script:SavedServerUrl = $url
    } catch {}
}

function Test-IdAccepted($id) {
    # Agente sem ID gravado aceita qualquer servidor On-PC
    if ($ServerId -notmatch '^[0-9a-f]{16}$') { return $true }
    return ($id -eq $ServerId)
}

function Parse-Announce($text) {
    if ($text -match '^ONPC_SERVER\|([0-9a-zA-Z]*)\|(https?://\S+/api/heartbeat)\s*$') {
        $id = $matches[1]
        $url = $matches[2]
        if (Test-IdAccepted $id) { return $url }
    }
    return $null
}

function Test-OnPcServer($heartbeatUrl) {
    # Confirma via HTTP que a URL e realmente o servidor On-PC deste agente
    try {
        $base = $heartbeatUrl -replace '/api/heartbeat/?$', ''
        $wcT = New-Object System.Net.WebClient
        $wcT.Proxy = $null
        $txt = $wcT.DownloadString("$base/api/agent/hello")
        $wcT.Dispose()
        if ($txt -match '"serverId"\s*:\s*"([^"]+)"') {
            return (Test-IdAccepted $matches[1])
        }
    } catch {}
    return $false
}

function Set-ActiveServer($url, $reason) {
    if (-not $url) { return }
    if ($url -ne $script:ServerUrl) {
        $script:ServerUrl = $url
        $script:serverBase = $url -replace '/api/heartbeat/?$', ''
        try { Write-Host "[$([DateTime]::Now.ToString('HH:mm:ss'))] Servidor On-PC encontrado ($reason): $url" -ForegroundColor Cyan } catch {}
    }
    Save-ServerUrl $url
}

function Get-BroadcastTargets {
    $list = @('255.255.255.255')
    try {
        $nics = Get-WmiObject Win32_NetworkAdapterConfiguration -Filter "IPEnabled = True" -ErrorAction SilentlyContinue
        foreach ($n in $nics) {
            if (-not $n.IPAddress -or -not $n.IPSubnet) { continue }
            for ($i = 0; $i -lt $n.IPAddress.Count; $i++) {
                $addr = [string]$n.IPAddress[$i]
                $mask = [string]$n.IPSubnet[$i]
                if ($addr -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or $addr -match '^127\.|^169\.254\.') { continue }
                if ($mask -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { continue }
                $ipB = ([System.Net.IPAddress]::Parse($addr)).GetAddressBytes()
                $mB = ([System.Net.IPAddress]::Parse($mask)).GetAddressBytes()
                $bc = @()
                for ($j = 0; $j -lt 4; $j++) { $bc += ([int]$ipB[$j] -bor (255 -bxor [int]$mB[$j])) }
                $list += ($bc -join '.')
            }
        }
    } catch {}
    return ($list | Select-Object -Unique)
}

# Pergunta na rede (broadcast UDP) onde esta o servidor On-PC
function Find-ServerByBroadcast {
    $udp = $null
    try {
        $udp = New-Object System.Net.Sockets.UdpClient
        $udp.EnableBroadcast = $true
        $udp.Client.ReceiveTimeout = 1500
        $msg = [System.Text.Encoding]::ASCII.GetBytes("ONPC_DISCOVER|$ServerId")
        foreach ($bc in (Get-BroadcastTargets)) {
            try { [void]$udp.Send($msg, $msg.Length, [string]$bc, $DiscoveryPort) } catch {}
        }
        $deadline = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $deadline) {
            try {
                $ep = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
                $data = $udp.Receive([ref]$ep)
                $url = Parse-Announce ([System.Text.Encoding]::ASCII.GetString($data))
                if ($url -and (Test-OnPcServer $url)) { return $url }
            } catch { break }
        }
    } catch {
    } finally {
        if ($udp) { try { $udp.Close() } catch {} }
    }
    return $null
}

# Chamado quando o heartbeat falha: tenta URL original e depois broadcast
function Invoke-ServerDiscovery {
    $script:FailCount++
    if ($script:FailCount -lt 2) { return }
    $found = $null
    if ($BakedServerUrl -ne $script:ServerUrl -and (Test-OnPcServer $BakedServerUrl)) { $found = $BakedServerUrl }
    if (-not $found) { $found = Find-ServerByBroadcast }
    if ($found) {
        Set-ActiveServer $found "descoberta automatica"
        $script:FailCount = 0
    }
}

# Libera no Firewall do Windows a porta UDP de anuncios (servico roda como SYSTEM)
function Enable-DiscoveryFirewall {
    try {
        $ruleName = "OnPcAgent Descoberta UDP $AgentListenPort"
        $null = & netsh advfirewall firewall show rule name="$ruleName" 2>&1
        if ($LASTEXITCODE -ne 0) {
            $null = & netsh advfirewall firewall add rule name="$ruleName" dir=in action=allow protocol=UDP localport=$AgentListenPort 2>&1
        }
    } catch {}
}

function Start-AnnounceListener {
    try {
        $script:Listener = New-Object System.Net.Sockets.UdpClient($AgentListenPort)
    } catch {
        $script:Listener = $null # outra instancia do agente ja esta escutando
    }
}

# Substitui o Start-Sleep: espera o intervalo escutando anuncios do servidor
function Wait-Interval($seconds) {
    if (-not $script:Listener) { Start-Sleep -Seconds $seconds; return }
    $deadline = (Get-Date).AddSeconds($seconds)
    while ($true) {
        $remaining = [int](($deadline - (Get-Date)).TotalMilliseconds)
        if ($remaining -le 0) { return }
        try {
            $script:Listener.Client.ReceiveTimeout = $remaining
            $ep = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
            $data = $script:Listener.Receive([ref]$ep)
            $url = Parse-Announce ([System.Text.Encoding]::ASCII.GetString($data))
            if ($url -and $url -ne $script:ServerUrl -and (Test-OnPcServer $url)) {
                Set-ActiveServer $url "anuncio de $($ep.Address)"
                $script:FailCount = 0
                return
            }
        } catch {
            if ((Get-Date) -ge $deadline) { return }
            Start-Sleep -Milliseconds 200
        }
    }
}

# Servidor descoberto anteriormente tem prioridade sobre o gravado no script
$savedUrl = Read-SavedServer
if ($savedUrl) {
    $ServerUrl = $savedUrl
    $script:SavedServerUrl = $savedUrl
}
Enable-DiscoveryFirewall
Start-AnnounceListener
# ==============================================================

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Iniciando Agente de Monitoramento On-PC Universal" -ForegroundColor Green
Write-Host "Compatibilidade: Windows 7, Windows 8, Windows 10, Windows 11" -ForegroundColor Green
Write-Host "Servidor Alvo: $ServerUrl" -ForegroundColor Yellow
Write-Host "Intervalo: ${IntervalSeconds}s" -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Cyan

# Ativar suporte a Wake-on-LAN na inicialização
Enable-WakeOnLanFeatures

$serverBase = $ServerUrl -replace '/api/heartbeat/?$', ''

while ($true) {
    try {
        $payload = Get-SystemMetrics
        $json = To-Json $payload
        
        # Envio HTTP POST compatível com PowerShell 2.0 (Windows 7) até PowerShell 7.x
        $wc = New-Object System.Net.WebClient
        $wc.Proxy = $null
        $wc.Encoding = [System.Text.Encoding]::UTF8
        $wc.Headers.Add("Content-Type", "application/json; charset=utf-8")
        
        $postBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $resBytes = $wc.UploadData($ServerUrl, "POST", $postBytes)
        $resStr = [System.Text.Encoding]::UTF8.GetString($resBytes)
        $wc.Dispose()

        $response = From-Json $resStr
        $script:FailCount = 0
        Save-ServerUrl $ServerUrl
        $timeStr = [DateTime]::Now.ToString('HH:mm:ss')
        try { Write-Host "[$timeStr] Heartbeat OK | Host: $($payload.hostname) | IP: $($payload.ip) | CPU: $($payload.cpu_usage)% | RAM: $($payload.memory_usage)%" -ForegroundColor Green } catch {}

        # Sincronização do Papel de Parede Corporativo
        if ($response -and $response.wallpaper -and $response.wallpaper.enabled) {
            $wpUrl = [string]$response.wallpaper.url
            $wpVer = [string]$response.wallpaper.version
            $wpStyle = [string]$response.wallpaper.style
            $verFile = "C:\OnPcAgent\wallpaper.ver"
            $curVer = ""
            if (Test-Path $verFile) { $curVer = (Get-Content -Path $verFile -Raw).Trim() }

            if ($curVer -ne $wpVer -and $wpUrl) {
                try {
                    Write-Host "[$timeStr] Novo papel de parede corporativo detectado (v$wpVer). Aplicando..." -ForegroundColor Magenta
                    Set-DesktopWallpaper -ImageUrl $wpUrl -Style $wpStyle
                    Set-Content -Path $verFile -Value $wpVer -Force
                } catch {
                    Write-Warning "Erro ao sincronizar papel de parede: $_"
                }
            }
        }

        # Executar comando remoto recebido do painel On-PC
        if ($response -and $response.command) {
            $cmd = [string]$response.command
            if ($cmd -eq 'restart') {
                try { Write-Host "[$timeStr] ORDEM RECEBIDA: Reiniciando computador..." -ForegroundColor Red } catch {}
                & "$env:SystemRoot\System32\shutdown.exe" /r /t 2 /f /c "Reinicio solicitado pelo painel On-PC" 2>&1 | Out-Null
            }
            elseif ($cmd -eq 'shutdown') {
                try { Write-Host "[$timeStr] ORDEM RECEBIDA: Desligando computador..." -ForegroundColor Red } catch {}
                & "$env:SystemRoot\System32\shutdown.exe" /s /t 2 /f /c "Desligamento solicitado pelo painel On-PC" 2>&1 | Out-Null
            }
            elseif ($cmd -eq 'enable_wol') {
                try { Write-Host "[$timeStr] ORDEM RECEBIDA: Reconfigurando Wake-on-LAN..." -ForegroundColor Cyan } catch {}
                Enable-WakeOnLanFeatures
            }
            elseif ($cmd -eq 'update') {
                try {
                    Write-Host "[$timeStr] ORDEM RECEBIDA: Atualizando script do agente..." -ForegroundColor Cyan
                    $updateUrl = "$serverBase/download/agent.ps1"
                    $selfFile = "C:\OnPcAgent\agent.ps1"
                    $wcUp = New-Object System.Net.WebClient
                    $wcUp.Proxy = $null
                    $newCode = $wcUp.DownloadString($updateUrl)
                    $wcUp.Dispose()
                    if ($newCode -and $newCode.Length -gt 1000) {
                        Set-Content -Path $selfFile -Value $newCode -Encoding UTF8 -Force
                        exit 0
                    }
                } catch {}
            }
        }
    }
    catch {
        $timeStr = [DateTime]::Now.ToString('HH:mm:ss')
        try { Write-Warning "[$timeStr] Servidor inacessivel ($ServerUrl). Tentando novamente em ${IntervalSeconds}s..." } catch {}
        Invoke-ServerDiscovery
    }

    # Auto-atualização periódica do agente (a cada ~7 minutos)
    $loopCount++
    if ($loopCount -ge 28) {
        $loopCount = 0
        try {
            $updateUrl = "$serverBase/download/agent.ps1"
            $selfFile = "C:\OnPcAgent\agent.ps1"
            if (Test-Path $selfFile) {
                $wcAuto = New-Object System.Net.WebClient
                $wcAuto.Proxy = $null
                $newCode = $wcAuto.DownloadString($updateUrl)
                $wcAuto.Dispose()
                if ($newCode -and $newCode.Length -gt 1000 -and $newCode -ne (Get-Content -Path $selfFile -Raw)) {
                    Set-Content -Path $selfFile -Value $newCode -Encoding UTF8 -Force
                    exit 0 # Faz com que o OnPcService reinicie o script com o novo codigo
                }
            }
        } catch {}
    }

    Wait-Interval $IntervalSeconds
}

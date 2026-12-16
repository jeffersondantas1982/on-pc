# ==============================================================
# AGENTE ON-PC ESPECIAL PARA WINDOWS 7 (PowerShell 2.0 / .NET 3.5)
# Ultra-leve, 100% nativo WMI, sem dependências de PS 3+ / PS 5
# Compatível com Windows 7 SP1 (32-bit e 64-bit), Windows 8 e Server 2008 R2
# ==============================================================

param (
    [string]$ServerUrl = "http://172.17.27.208:3000/api/heartbeat",
    [int]$IntervalSeconds = 15
)

$ErrorActionPreference = 'SilentlyContinue'

# 1. Ignorar Proxy Corporativo e Ativar TLS 1.2 / TLS 1.1 / TLS 1.0
try { [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]3072 -bor 768 -bor 192 -bor 48 } catch {}
$env:NO_PROXY = "*"

# 2. Compilar WinAPI para troca imediata do papel de parede no Windows 7
$winApiCode = @"
using System;
using System.Runtime.InteropServices;
public class WinAPI7 {
    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
"@
try {
    Add-Type -TypeDefinition $winApiCode -ErrorAction SilentlyContinue
} catch {}

# 3. Serializador JSON Nativo para PowerShell 2.0 (Windows 7 puro)
function Build-Json7($hash) {
    if (Get-Command ConvertTo-Json -ErrorAction SilentlyContinue) {
        try { return ($hash | ConvertTo-Json -Compress) } catch {}
    }
    try {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction SilentlyContinue
        $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        return $js.Serialize($hash)
    } catch {
        $items = @()
        foreach ($k in $hash.Keys) {
            $v = $hash[$k]
            if ($null -eq $v) { 
                $items += "`"$k`":null" 
            } elseif ($v -is [bool]) { 
                $items += "`"$k`":" + ($v.ToString().ToLower()) 
            } elseif ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [float]) { 
                $items += "`"$k`":$v" 
            } else {
                $clean = "$v" -replace '\\', '\\' -replace '"', '\"' -replace "`r", '' -replace "`n", ' '
                $items += "`"$k`":`"$clean`""
            }
        }
        return "{" + ($items -join ",") + "}"
    }
}

# 4. Desserializador de Resposta do Servidor para PowerShell 2.0
function Parse-Response7($jsonStr) {
    if (-not $jsonStr) { return $null }
    if (Get-Command ConvertFrom-Json -ErrorAction SilentlyContinue) {
        try { return ($jsonStr | ConvertFrom-Json) } catch {}
    }
    try {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction SilentlyContinue
        $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        return $js.DeserializeObject($jsonStr)
    } catch {
        $res = @{}
        if ($jsonStr -match '"command"\s*:\s*"([^"]+)"') {
            $res["command"] = $matches[1]
        }
        if ($jsonStr -match '"wallpaper"\s*:\s*\{([^}]+)\}') {
            $wpBlock = $matches[1]
            $wp = @{}
            if ($wpBlock -match '"enabled"\s*:\s*(true|false)') { $wp["enabled"] = ($matches[1] -eq "true") }
            if ($wpBlock -match '"url"\s*:\s*"([^"]+)"') { $wp["url"] = $matches[1] }
            if ($wpBlock -match '"version"\s*:\s*([0-9]+)') { $wp["version"] = $matches[1] }
            if ($wpBlock -match '"style"\s*:\s*"([^"]+)"') { $wp["style"] = $matches[1] }
            $res["wallpaper"] = $wp
        }
        return $res
    }
}

# 5. Coleta de Métricas 100% WMI (compatibilidade total com Win 7 SP1)
function Get-MetricsWin7 {
    $hostname = $env:COMPUTERNAME

    # IP e MAC Address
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

    # Usuário
    $user = $env:USERNAME
    try {
        $cs = Get-WmiObject Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($cs -and $cs.UserName) {
            $u = $cs.UserName
            if ($u -match '\\') { $u = $u.Split('\')[1] }
            if ($u) { $user = $u }
        }
    } catch {}

    # SO
    $os = "Windows 7"
    $osObj = $null
    try {
        $osObj = Get-WmiObject Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($osObj -and $osObj.Caption) { $os = $osObj.Caption }
    } catch {}

    # CPU %
    $cpu = 0
    try {
        $proc = Get-WmiObject Win32_Processor -ErrorAction SilentlyContinue | Measure-Object -Property LoadPercentage -Average
        if ($proc -and $proc.Average -ne $null) { $cpu = [math]::Round($proc.Average, 1) }
    } catch {}

    # RAM %
    $memUsage = 0
    try {
        if ($osObj -and $osObj.TotalVisibleMemorySize -gt 0) {
            $tot = $osObj.TotalVisibleMemorySize
            $free = $osObj.FreePhysicalMemory
            $memUsage = [math]::Round((($tot - $free) / $tot) * 100, 1)
        }
    } catch {}

    # Disco C:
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

    # Uptime
    $uptime = 0
    try {
        if ($osObj -and $osObj.LastBootUpTime) {
            $bootTime = $osObj.ConvertToDateTime($osObj.LastBootUpTime)
            $uptime = [math]::Round(((Get-Date) - $bootTime).TotalSeconds)
        }
    } catch {}

    # Versão do Papel de Parede Local
    $wpVer = 0
    try {
        if (Test-Path "C:\OnPcAgent\wallpaper.ver") {
            $val = (Get-Content -Path "C:\OnPcAgent\wallpaper.ver" -Raw).Trim()
            if ($val -match '^\d+$') { $wpVer = [int64]$val }
        }
    } catch {}

    return @{
        hostname             = $hostname
        ip                   = $ip
        mac                  = $mac
        user                 = $user
        os                   = $os
        cpu_usage            = $cpu
        memory_usage         = $memUsage
        disk_usage           = $diskUsage
        disk_free            = $diskFree
        temperature          = $null
        uptime               = $uptime
        wallpaper_synced_ver = $wpVer
    }
}

# 6. Ativar Wake-on-LAN nativo no Registro do Windows 7
function Enable-WakeOnLanWin7 {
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
}

# 7. Troca de Papel de Parede no Windows 7
function Set-DesktopWallpaperWin7($imageUrl, $style) {
    try {
        $destDir = "C:\OnPcAgent"
        if (-not (Test-Path $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        $destFile = Join-Path $destDir "wallpaper.jpg"

        $wc = New-Object System.Net.WebClient
        $wc.Proxy = $null
        $wc.DownloadFile($imageUrl, $destFile)
        $wc.Dispose()

        if (-not (Test-Path $destFile)) { return }

        $styleVal = "10" # Fill
        $tileVal = "0"
        if ($style -eq "Fit") { $styleVal = "6" }
        elseif ($style -eq "Stretch") { $styleVal = "2" }
        elseif ($style -eq "Center") { $styleVal = "0" }
        elseif ($style -eq "Tile") { $styleVal = "0"; $tileVal = "1" }

        # Registro do Usuário Atual (HKCU)
        try {
            Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name Wallpaper -Value $destFile -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name WallpaperStyle -Value $styleVal -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name TileWallpaper -Value $tileVal -Force -ErrorAction SilentlyContinue
        } catch {}

        # Todos os perfis ativos (HKEY_USERS) + remover politica antiga que bloqueia wallpaper
        try {
            Get-ChildItem -Path "Registry::HKEY_USERS" -ErrorAction SilentlyContinue | 
                Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notmatch '_Classes$' } | 
                ForEach-Object {
                    $pKey = "Registry::HKEY_USERS\$($_.PSChildName)\Software\Microsoft\Windows\CurrentVersion\Policies\System"
                    if (Test-Path $pKey) {
                        try {
                            $oldPolImg = (Get-ItemProperty -Path $pKey -Name "Wallpaper" -ErrorAction SilentlyContinue).Wallpaper
                            if ($oldPolImg -and $oldPolImg -match '^[A-Za-z]:\\.+\.(jpg|jpeg|png|bmp)$' -and $oldPolImg -notmatch '^C:\\Windows\\' -and ($oldPolImg -ne $destFile)) {
                                Copy-Item -Path $destFile -Destination $oldPolImg -Force -ErrorAction SilentlyContinue
                            }
                        } catch {}
                        Remove-ItemProperty -Path $pKey -Name "Wallpaper" -ErrorAction SilentlyContinue
                        Remove-ItemProperty -Path $pKey -Name "WallpaperStyle" -ErrorAction SilentlyContinue
                    }
                    $uKey = "Registry::HKEY_USERS\$($_.PSChildName)\Control Panel\Desktop"
                    if (Test-Path $uKey) {
                        Set-ItemProperty -Path $uKey -Name Wallpaper -Value $destFile -Force -ErrorAction SilentlyContinue
                        Set-ItemProperty -Path $uKey -Name WallpaperStyle -Value $styleVal -Force -ErrorAction SilentlyContinue
                        Set-ItemProperty -Path $uKey -Name TileWallpaper -Value $tileVal -Force -ErrorAction SilentlyContinue
                    }
                }
        } catch {}

        # WinAPI SystemParametersInfo
        try {
            [WinAPI7]::SystemParametersInfo(0x0014, 0, $destFile, 0x01 -bor 0x02) | Out-Null
        } catch {}

        # Forçar atualização de tela
        try {
            & rundll32.exe user32.dll,UpdatePerUserSystemParameters 1, True
        } catch {}
    } catch {}
}

# ==============================================================
# DESCOBERTA AUTOMATICA DO SERVIDOR (troca de rede / IP / porta)
# Compativel com PowerShell 2.0 (Windows 7) ate PowerShell 7
# ==============================================================
$ServerId = "__ONPC_SERVER_ID__"
$DiscoveryPort = 41234
$AgentListenPort = 41235
$ServerFile = "C:\OnPcAgent\server.txt"
$BakedFile = "C:\OnPcAgent\baked.txt"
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

function Test-IdAccepted($id, $allowAny) {
    if ($allowAny) { return $true }
    # Agente sem ID gravado aceita qualquer servidor On-PC
    if ($ServerId -notmatch '^[0-9a-f]{16}$') { return $true }
    return ($id -eq $ServerId)
}

function Parse-Announce($text, $allowAny) {
    if ($text -match '^ONPC_SERVER\|([0-9a-zA-Z]*)\|(https?://\S+/api/heartbeat)\s*$') {
        $id = $matches[1]
        $url = $matches[2]
        if (Test-IdAccepted $id $allowAny) { return $url }
    }
    return $null
}

function Test-OnPcServer($heartbeatUrl, $allowAny) {
    # Confirma via HTTP que a URL e realmente um servidor On-PC valido
    try {
        $base = $heartbeatUrl -replace '/api/heartbeat/?$', ''
        $wcT = New-Object System.Net.WebClient
        $wcT.Proxy = $null
        $txt = $wcT.DownloadString("$base/api/agent/hello")
        $wcT.Dispose()
        if ($txt -match '"app"\s*:\s*"on-pc"') {
            if ($allowAny) { return $true }
            if ($txt -match '"serverId"\s*:\s*"([^"]+)"') {
                return (Test-IdAccepted $matches[1] $false)
            }
            return $true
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
                $url = Parse-Announce ([System.Text.Encoding]::ASCII.GetString($data)) $true
                if ($url -and (Test-OnPcServer $url $true)) { return $url }
            } catch { break }
        }
    } catch {
    } finally {
        if ($udp) { try { $udp.Close() } catch {} }
    }
    return $null
}

# Chamado quando o heartbeat falha: tenta URL original e depois broadcast (aceita novo servidor se o antigo caiu)
function Invoke-ServerDiscovery {
    $script:FailCount++
    if ($script:FailCount -lt 2) { return }
    $found = $null
    if ($BakedServerUrl -ne $script:ServerUrl -and (Test-OnPcServer $BakedServerUrl $true)) { $found = $BakedServerUrl }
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
            $orphaned = ($script:FailCount -ge 2)
            $url = Parse-Announce ([System.Text.Encoding]::ASCII.GetString($data)) $orphaned
            if ($url -and $url -ne $script:ServerUrl -and (Test-OnPcServer $url $true)) {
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

# Se o script foi atualizado/migrado para um novo servidor, limpa o server.txt antigo e usa o novo
$prevBaked = ""
try { if (Test-Path $BakedFile) { $prevBaked = ([System.IO.File]::ReadAllText($BakedFile)).Trim() } } catch {}
if ($prevBaked -ne $BakedServerUrl) {
    try { Remove-Item -Path $ServerFile -Force -ErrorAction SilentlyContinue } catch {}
    try {
        if (-not (Test-Path "C:\OnPcAgent")) { New-Item -ItemType Directory -Path "C:\OnPcAgent" -Force | Out-Null }
        [System.IO.File]::WriteAllText($BakedFile, $BakedServerUrl)
    } catch {}
} else {
    $savedUrl = Read-SavedServer
    if ($savedUrl) {
        $ServerUrl = $savedUrl
        $script:SavedServerUrl = $savedUrl
    }
}
Enable-DiscoveryFirewall
Start-AnnounceListener
# ==============================================================

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Iniciando Agente Especial Windows 7 (On-PC)" -ForegroundColor Green
Write-Host "Compatibilidade: Windows 7 SP1 / Windows 8 / Server 2008 R2" -ForegroundColor Green
Write-Host "Servidor: $ServerUrl" -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Cyan

# Ativar WoL no Registro
Enable-WakeOnLanWin7

$serverBase = $ServerUrl -replace '/api/heartbeat/?$', ''
$loopCount = 0

while ($true) {
    try {
        $payload = Get-MetricsWin7
        $json = Build-Json7 $payload

        $wc = New-Object System.Net.WebClient
        $wc.Proxy = $null
        $wc.Encoding = [System.Text.Encoding]::UTF8
        $wc.Headers.Add("Content-Type", "application/json; charset=utf-8")

        $postBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $resBytes = $wc.UploadData($ServerUrl, "POST", $postBytes)
        $resStr = [System.Text.Encoding]::UTF8.GetString($resBytes)
        $wc.Dispose()

        $resp = Parse-Response7 $resStr
        $script:FailCount = 0
        Save-ServerUrl $ServerUrl
        $timeStr = [DateTime]::Now.ToString('HH:mm:ss')
        Write-Host "[$timeStr] Heartbeat OK | Host: $($payload.hostname) | IP: $($payload.ip) | RAM: $($payload.memory_usage)%" -ForegroundColor Green

        # Sincronização do Papel de Parede (respeita exceção local C:\OnPcAgent\wallpaper.ignore)
        $ignoreWp = Test-Path "C:\OnPcAgent\wallpaper.ignore"
        if (-not $ignoreWp -and $resp -and $resp["wallpaper"] -and $resp["wallpaper"]["enabled"]) {
            $wpUrl = [string]$resp["wallpaper"]["url"]
            $wpVer = [string]$resp["wallpaper"]["version"]
            $wpStyle = [string]$resp["wallpaper"]["style"]
            $verFile = "C:\OnPcAgent\wallpaper.ver"
            $curVer = ""
            if (Test-Path $verFile) { $curVer = (Get-Content -Path $verFile -Raw).Trim() }

            if ($curVer -ne $wpVer -and $wpUrl) {
                Write-Host "[$timeStr] Novo papel de parede (v$wpVer). Aplicando..." -ForegroundColor Magenta
                Set-DesktopWallpaperWin7 -imageUrl $wpUrl -style $wpStyle
                Set-Content -Path $verFile -Value $wpVer -Force
            }
        }

        # Comandos Remotos
        if ($resp -and $resp["command"]) {
            $cmd = [string]$resp["command"]
            if ($cmd -eq 'restart') {
                Write-Host "[$timeStr] COMANDO: Reiniciando Windows 7..." -ForegroundColor Red
                & "$env:SystemRoot\System32\shutdown.exe" /r /t 2 /f /c "Reinicio pelo painel On-PC" 2>&1 | Out-Null
            }
            elseif ($cmd -eq 'shutdown') {
                Write-Host "[$timeStr] COMANDO: Desligando Windows 7..." -ForegroundColor Red
                & "$env:SystemRoot\System32\shutdown.exe" /s /t 2 /f /c "Desligamento pelo painel On-PC" 2>&1 | Out-Null
            }
            elseif ($cmd -eq 'enable_wol') {
                Write-Host "[$timeStr] COMANDO: Reativando Wake-on-LAN..." -ForegroundColor Cyan
                Enable-WakeOnLanWin7
            }
            elseif ($cmd -eq 'update') {
                Write-Host "[$timeStr] COMANDO: Atualizando agent-win7.ps1..." -ForegroundColor Cyan
                $upUrl = "$serverBase/download/agent-win7.ps1"
                $selfFile = "C:\OnPcAgent\agent-win7.ps1"
                $wcUp = New-Object System.Net.WebClient
                $wcUp.Proxy = $null
                $newCode = $wcUp.DownloadString($upUrl)
                $wcUp.Dispose()
                if ($newCode -and $newCode.Length -gt 1000) {
                    Set-Content -Path $selfFile -Value $newCode -Encoding UTF8 -Force
                    try { Remove-Item -Path $ServerFile -Force -ErrorAction SilentlyContinue } catch {}
                    exit 0
                }
            }
        }

        # Fallback de migracao direta caso o servidor informe redirect_url
        if ($resp) {
            $redir = $null
            try { $redir = [string]$resp["redirect_url"] } catch {}
            if (-not $redir) { try { $redir = [string]$resp.redirect_url } catch {} }
            if ($redir -and $redir -match '^https?://\S+/api/heartbeat$' -and $redir -ne $script:ServerUrl) {
                Set-ActiveServer $redir "migracao do servidor"
            }
        }
    }
    catch {
        $timeStr = [DateTime]::Now.ToString('HH:mm:ss')
        Write-Warning "[$timeStr] Servidor inacessivel ($ServerUrl). Nova tentativa em ${IntervalSeconds}s..."
        Invoke-ServerDiscovery
    }

    # Auto-atualização periódica a cada ~8 minutos
    $loopCount++
    if ($loopCount -ge 32) {
        $loopCount = 0
        try {
            $upUrl = "$serverBase/download/agent-win7.ps1"
            $selfFile = "C:\OnPcAgent\agent-win7.ps1"
            if (Test-Path $selfFile) {
                $wcAuto = New-Object System.Net.WebClient
                $wcAuto.Proxy = $null
                $newCode = $wcAuto.DownloadString($upUrl)
                $wcAuto.Dispose()
                if ($newCode -and $newCode.Length -gt 1000 -and $newCode -ne (Get-Content -Path $selfFile -Raw)) {
                    Set-Content -Path $selfFile -Value $newCode -Encoding UTF8 -Force
                    exit 0
                }
            }
        } catch {}
    }

    Wait-Interval $IntervalSeconds
}

<#
.SYNOPSIS
    Agente de Monitoramento On-PC Universal para Windows (Windows 7, 8, 10, 11 e Server).
.DESCRIPTION
    Coleta informacoes do computador (Hostname, IP, MAC, Usuario Logado, CPU, RAM, Uptime, Espaco em Disco)
    e envia um Heartbeat periodico para o servidor On-PC.
    Compativel com PowerShell 2.0+ (Windows 7 SP1 nativo) e PowerShell 5.1/7.x (Windows 10/11).
    Gerencia Wake-on-LAN, autodescoberta UDP, migracao automatica e padronizacao de Papel de Parede
    Corporativo inclusive no Windows 11 (contornando isolamento da Session 0 e Windows Spotlight).
#>

[CmdletBinding()]
param (
    [string]$ServerUrl = "http://172.17.27.208:3000/api/heartbeat",
    [int]$IntervalSeconds = 15
)

$ErrorActionPreference = 'SilentlyContinue'

$InstallDir = "C:\OnPcAgent"
if (-not (Test-Path $InstallDir)) {
    try { New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null } catch {}
}

# ==============================================================
# 0. LOG LEVE E CONTROLE DE INSTANCIA UNICA (EVITA CORRUPCAO DE ARQUIVO)
# ==============================================================
$LogFile = Join-Path $InstallDir "agent.log"
function Write-AgentLog($msg) {
    try {
        if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 65536)) {
            [System.IO.File]::WriteAllText($LogFile, "")
        }
        $line = "[$([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))] $msg`r`n"
        [System.IO.File]::AppendAllText($LogFile, $line, (New-Object System.Text.UTF8Encoding $false))
    } catch {}
}

$script:IsSystem = $false
try {
    $curSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $script:IsSystem = ($curSid -eq "S-1-5-18")
} catch {}

$script:AgentMutex = $null
$createdNew = $false
try {
    $script:AgentMutex = New-Object System.Threading.Mutex($true, "Global\OnPcAgentMonitorMutex", [ref]$createdNew)
    if (-not $createdNew) {
        # Ja existe uma instancia ativa (ex: Servico SYSTEM rodando).
        # Se esta instancia veio do Startup do usuario logado, aproveita a sessao interativa
        # para garantir a aplicacao do papel de parede atual e encerra sem duplicar heartbeat!
        if (-not $script:IsSystem) {
            $helper = Join-Path $InstallDir "apply-wp.ps1"
            $wpImg  = Join-Path $InstallDir "wallpaper.jpg"
            $wpMeta = Join-Path $InstallDir "wallpaper.style"
            if ((Test-Path $helper) -and (Test-Path $wpImg)) {
                $st = "10"; $tl = "0"
                try {
                    if (Test-Path $wpMeta) {
                        $parts = ([System.IO.File]::ReadAllText($wpMeta)).Trim().Split('|')
                        if ($parts.Length -ge 2) { $st = $parts[0]; $tl = $parts[1] }
                    }
                } catch {}
                try { & $helper -Img $wpImg -Style $st -Tile $tl } catch {}
            }
        }
        try { $script:AgentMutex.Dispose() } catch {}
        exit 0
    }
} catch {}

function Release-AgentResources {
    try { if ($script:Listener) { $script:Listener.Close(); $script:Listener = $null } } catch {}
    try { if ($script:AgentMutex) { $script:AgentMutex.ReleaseMutex(); $script:AgentMutex.Dispose(); $script:AgentMutex = $null } } catch {}
}

# 1. Ignorar Proxy Corporativo para comunicacao local e ativar TLS 1.2 / TLS 1.0 (Windows 7)
try { [System.Net.WebRequest]::DefaultWebProxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy() } catch {}
try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]3072 -bor 768 -bor 192 -bor 48 } catch {}
$env:NO_PROXY = "*"

# 1.1 Configurar exclusao do Windows Defender e permissao de leitura para usuarios (Win 10/11)
try {
    if (Get-Command Add-MpPreference -ErrorAction SilentlyContinue) {
        Add-MpPreference -ExclusionPath $InstallDir -ErrorAction SilentlyContinue
        Add-MpPreference -ExclusionProcess "OnPcAgent.exe" -ErrorAction SilentlyContinue
    }
} catch {}
try {
    & icacls $InstallDir /grant "*S-1-5-32-545:(OI)(CI)R" /Q 2>&1 | Out-Null
} catch {}

# 2. Clientes HTTP nativos (.NET HttpWebRequest) com timeout curto (8s) e UTF-8 estrito
# (Nao usa Add-Type/csc.exe no startup -> zero falso-positivo no Defender/ASR do Windows 11)
function Invoke-HttpGet($url, [int]$timeoutMs = 8000) {
    $resp = $null
    $reader = $null
    try {
        $req = [System.Net.HttpWebRequest]::Create($url)
        $req.Method = "GET"
        $req.Proxy = $null
        $req.Timeout = $timeoutMs
        $req.ReadWriteTimeout = $timeoutMs
        $req.KeepAlive = $false
        $resp = $req.GetResponse()
        $stream = $resp.GetResponseStream()
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        return $reader.ReadToEnd()
    } finally {
        if ($reader) { try { $reader.Dispose() } catch {} }
        if ($resp) { try { $resp.Close() } catch {} }
    }
}

function Invoke-HttpPost($url, [string]$jsonBody, [int]$timeoutMs = 8000) {
    $resp = $null
    $reader = $null
    try {
        $req = [System.Net.HttpWebRequest]::Create($url)
        $req.Method = "POST"
        $req.ContentType = "application/json; charset=utf-8"
        $req.Proxy = $null
        $req.Timeout = $timeoutMs
        $req.ReadWriteTimeout = $timeoutMs
        $req.KeepAlive = $false
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)
        $req.ContentLength = $bytes.Length
        $reqStream = $req.GetRequestStream()
        $reqStream.Write($bytes, 0, $bytes.Length)
        $reqStream.Close()
        $resp = $req.GetResponse()
        $stream = $resp.GetResponseStream()
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        return $reader.ReadToEnd()
    } finally {
        if ($reader) { try { $reader.Dispose() } catch {} }
        if ($resp) { try { $resp.Close() } catch {} }
    }
}

function Invoke-HttpDownload($url, [string]$destFile, [int]$timeoutMs = 15000) {
    $resp = $null
    $fs = $null
    $tmpFile = "$destFile.tmp"
    try {
        $req = [System.Net.HttpWebRequest]::Create($url)
        $req.Method = "GET"
        $req.Proxy = $null
        $req.Timeout = $timeoutMs
        $req.ReadWriteTimeout = $timeoutMs
        $req.KeepAlive = $false
        $resp = $req.GetResponse()
        $stream = $resp.GetResponseStream()
        $fs = [System.IO.File]::Create($tmpFile)
        $buf = New-Object byte[] 16384
        while (($read = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
            $fs.Write($buf, 0, $read)
        }
        $fs.Close()
        $fs = $null
        if ((Test-Path $tmpFile) -and ((Get-Item $tmpFile).Length -gt 100)) {
            if (Test-Path $destFile) { Remove-Item -Path $destFile -Force -ErrorAction SilentlyContinue }
            Move-Item -Path $tmpFile -Destination $destFile -Force
            return $true
        }
    } finally {
        if ($fs) { try { $fs.Dispose() } catch {} }
        if ($resp) { try { $resp.Close() } catch {} }
        if (Test-Path $tmpFile) { try { Remove-Item -Path $tmpFile -Force -ErrorAction SilentlyContinue } catch {} }
    }
    return $false
}

# 3. Serializador / Desserializador JSON Universal (Compativel com PowerShell 2.0 do Win 7 e PS 5.1+)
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

# Helper seguro de consulta WMI/CIM (CIM no Win 10/11, WMI no Win 7)
$script:HasCim = [bool](Get-Command Get-CimInstance -ErrorAction SilentlyContinue)
function Query-WmiClass([string]$className, [string]$filter, [string]$namespace) {
    if ($script:HasCim) {
        try {
            $p = @{ ClassName = $className; ErrorAction = 'SilentlyContinue' }
            if ($filter) { $p.Filter = $filter }
            if ($namespace) { $p.Namespace = $namespace }
            return Get-CimInstance @p
        } catch {}
    }
    try {
        $p = @{ Class = $className; ErrorAction = 'SilentlyContinue' }
        if ($filter) { $p.Filter = $filter }
        if ($namespace) { $p.Namespace = $namespace }
        return Get-WmiObject @p
    } catch {}
    return $null
}

# 4. Coleta Universal de Metricas do Sistema (Win 7 ate Win 11 24H2)
function Get-SystemMetrics {
    $hostname = $env:COMPUTERNAME

    # 1. IP e MAC Address Universal
    $ip = '127.0.0.1'
    $mac = '00-00-00-00-00-00'
    try {
        $adapters = Query-WmiClass "Win32_NetworkAdapterConfiguration" "IPEnabled = True" $null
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

    # Fallback moderno se WMI nao trouxe IP valido (Windows 10/11)
    if ($ip -eq '127.0.0.1' -and (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue)) {
        try {
            $found = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                     Where-Object { $_.InterfaceAlias -notmatch 'Loopback|vEthernet|Virtual' -and $_.IPAddress -notmatch '^169\.254|^127\.' } |
                     Select-Object -First 1
            if ($found) { $ip = $found.IPAddress }
        } catch {}
    }

    # 2. Usuario Logado
    $user = $env:USERNAME
    try {
        $cs = Query-WmiClass "Win32_ComputerSystem" $null $null
        if ($cs -and $cs.UserName) {
            $u = [string]$cs.UserName
            if ($u -match '\\') { $u = $u.Split('\')[1] }
            if ($u) { $user = $u }
        }
    } catch {}

    # 3. Sistema Operacional
    $os = "Windows"
    $osObj = $null
    try {
        $osObj = Query-WmiClass "Win32_OperatingSystem" $null $null | Select-Object -First 1
        if ($osObj -and $osObj.Caption) { $os = [string]$osObj.Caption }
    } catch {}

    # 4. Uso de Processador (CPU %)
    $cpu = 0
    try {
        $proc = Query-WmiClass "Win32_Processor" $null $null | Measure-Object -Property LoadPercentage -Average
        if ($proc -and $proc.Average -ne $null) { $cpu = [math]::Round($proc.Average, 1) }
    } catch {}

    # 5. Uso de Memoria RAM %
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
        $disk = Query-WmiClass "Win32_LogicalDisk" "DeviceID='C:'" $null | Select-Object -First 1
        if ($disk -and $disk.Size -gt 0) {
            $diskUsage = [math]::Round((($disk.Size - $disk.FreeSpace) / $disk.Size) * 100, 1)
            $freeGb = [math]::Round($disk.FreeSpace / 1GB, 1)
            $totalGb = [math]::Round($disk.Size / 1GB, 1)
            $diskFree = "$freeGb GB livres de $totalGb GB"
        }
    } catch {}

    # 7. Temperatura ACPI (se sensor disponivel)
    $temp = $null
    try {
        $tz = Query-WmiClass "MSAcpi_ThermalZoneTemperature" $null "root/wmi" | Select-Object -First 1
        if ($tz -and $tz.CurrentTemperature -gt 2732) {
            $temp = [math]::Round(($tz.CurrentTemperature - 2732) / 10, 1)
        }
    } catch {}

    # 8. Uptime (Segundos de atividade)
    $uptime = 0
    try {
        if ($osObj -and $osObj.LastBootUpTime) {
            if ($osObj.LastBootUpTime -is [DateTime]) {
                $bootTime = $osObj.LastBootUpTime
            } else {
                $bootTime = $osObj.ConvertToDateTime($osObj.LastBootUpTime)
            }
            $uptime = [math]::Round(((Get-Date) - $bootTime).TotalSeconds)
        }
    } catch {}

    # 9. Versao do Papel de Parede Sincronizada Localmente
    $wpVer = 0
    try {
        $verPath = Join-Path $InstallDir "wallpaper.ver"
        if (Test-Path $verPath) {
            $val = ([System.IO.File]::ReadAllText($verPath)).Trim()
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

# 5. Habilitar Wake-on-LAN de forma compativel com Windows 7, 8, 10 e 11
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

    # Habilitar via Cmdlets Modernos se disponiveis (Windows 10/11)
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

# 6. Definir Papel de Parede Corporativo (Windows 7, 8, 10 e Windows 11 Home/Pro/Enterprise)
# Contorna isolamento da Session 0 executando SystemParametersInfo na sessao interativa do usuario!
$script:WpEngineVersion = "2"

function Invoke-UserSessionWallpaper {
    param(
        [string]$ImagePath,
        [string]$StyleVal,
        [string]$TileVal
    )

    $helperPath = Join-Path $InstallDir "apply-wp.ps1"
    $helperCode = @'
param([string]$Img, [string]$Style = "10", [string]$Tile = "0")
$ErrorActionPreference = 'SilentlyContinue'
try {
    # Remove politica antiga (Policies\System\Wallpaper, ex: c:\fundo.jpg) que bloqueia SystemParametersInfo!
    $polKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System"
    if (Test-Path $polKey) {
        Remove-ItemProperty -Path $polKey -Name "Wallpaper" -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $polKey -Name "WallpaperStyle" -ErrorAction SilentlyContinue
    }

    # Desativa Windows Spotlight e Cor Solida/Slideshow no Windows 11 (forca modo Imagem = 0)
    $spotKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings"
    if (Test-Path $spotKey) { Set-ItemProperty -Path $spotKey -Name "EnabledState" -Value 0 -Type DWord -Force }
    $wpExp = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers"
    if (Test-Path $wpExp) { Set-ItemProperty -Path $wpExp -Name "BackgroundType" -Value 0 -Type DWord -Force }

    # Limpa cache TranscodedWallpaper do Windows 10/11
    $themesDir = Join-Path $env:APPDATA "Microsoft\Windows\Themes"
    if (Test-Path (Join-Path $themesDir "TranscodedWallpaper")) {
        Remove-Item -Path (Join-Path $themesDir "TranscodedWallpaper") -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path (Join-Path $themesDir "CachedFiles")) {
        Remove-Item -Path (Join-Path $themesDir "CachedFiles\*") -Force -ErrorAction SilentlyContinue
    }

    # Atualiza chaves do usuario atual
    Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "Wallpaper" -Value $Img -Force
    Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "WallpaperStyle" -Value $Style -Force
    Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "TileWallpaper" -Value $Tile -Force

    # Aplica imediatamente na area de trabalho via Win32 API (na sessao real do usuario)
    $sig = '[DllImport("user32.dll", CharSet=CharSet.Auto, SetLastError=true)] public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);'
    $type = Add-Type -MemberDefinition $sig -Name "WinWpApi" -Namespace "OnPc" -PassThru -ErrorAction SilentlyContinue
    if ($type) {
        [void]$type::SystemParametersInfo(0x0014, 0, $Img, 0x01 -bor 0x02)
    }
    & rundll32.exe user32.dll,UpdatePerUserSystemParameters 1, True
} catch {}
'@
    [System.IO.File]::WriteAllText($helperPath, $helperCode, (New-Object System.Text.UTF8Encoding $false))
    [System.IO.File]::WriteAllText((Join-Path $InstallDir "wallpaper.style"), "$StyleVal|$TileVal", (New-Object System.Text.UTF8Encoding $false))

    # Se nao estamos rodando como SYSTEM, ja estamos na sessao interativa do usuario
    if (-not $script:IsSystem) {
        try { & $helperPath -Img $ImagePath -Style $StyleVal -Tile $TileVal } catch {}
        return
    }

    # Rodando como SYSTEM (Session 0): executa apply-wp.ps1 na sessao interativa (Session 1+)
    # de cada usuario logado via Agendador de Tarefas nativo do Windows (Schedule.Service COM)
    $users = @()
    try {
        $cs = Query-WmiClass "Win32_ComputerSystem" $null $null | Select-Object -First 1
        if ($cs -and $cs.UserName) { $users += [string]$cs.UserName }
    } catch {}
    try {
        Get-ChildItem -Path "Registry::HKEY_USERS" -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notmatch '_Classes$' } |
            ForEach-Object {
                try {
                    $sidObj = New-Object System.Security.Principal.SecurityIdentifier($_.PSChildName)
                    $acct = $sidObj.Translate([System.Security.Principal.NTAccount]).Value
                    if ($acct) { $users += $acct }
                } catch {}
            }
    } catch {}
    $users = @($users | Where-Object { $_ } | Select-Object -Unique)

    if ($users.Count -eq 0) { return }

    try {
        $svc = New-Object -ComObject "Schedule.Service"
        $svc.Connect()
        $root = $svc.GetFolder("\")
        $taskName = "OnPcApplyWallpaper"

        foreach ($u in $users) {
            try {
                try { $root.DeleteTask($taskName, 0) } catch {}
                $td = $svc.NewTask(0)
                $td.RegistrationInfo.Description = "Aplica papel de parede corporativo On-PC na sessao interativa"
                $td.Principal.UserId = $u
                $td.Principal.LogonType = 3  # TASK_LOGON_INTERACTIVE_TOKEN (Session 1+ do usuario)
                $td.Principal.RunLevel = 0   # Nivel padrao do usuario
                $td.Settings.Enabled = $true
                $td.Settings.Hidden = $true
                $td.Settings.DisallowStartIfOnBatteries = $false
                $td.Settings.StopIfGoingOnBatteries = $false
                $td.Settings.ExecutionTimeLimit = "PT1M"

                $action = $td.Actions.Create(0)
                $action.Path = "powershell.exe"
                $action.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$helperPath`" -Img `"$ImagePath`" -Style `"$StyleVal`" -Tile `"$TileVal`""

                $regTask = $root.RegisterTaskDefinition($taskName, $td, 6, $u, $null, 3)
                [void]$regTask.Run($null)
                Start-Sleep -Milliseconds 1800
                try { $root.DeleteTask($taskName, 0) } catch {}
                Write-AgentLog "Wallpaper aplicado na sessao interativa de $u"
            } catch {
                Write-AgentLog "Falha ao executar tarefa interativa de wallpaper para ${u}: $_"
            }
        }
    } catch {
        Write-AgentLog "Falha no Schedule.Service para wallpaper: $_"
    }
}

function Set-DesktopWallpaper {
    param(
        [string]$ImageUrl,
        [string]$Style = "Fill"
    )

    try {
        if (-not (Test-Path $InstallDir)) { New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null }
        $destFile = Join-Path $InstallDir "wallpaper.jpg"

        # Baixar imagem com timeout e troca atomica
        $ok = Invoke-HttpDownload -url $ImageUrl -destFile $destFile -timeoutMs 15000
        if (-not $ok -or -not (Test-Path $destFile)) {
            Write-AgentLog "Falha ao baixar wallpaper de $ImageUrl"
            return $false
        }

        # Garante leitura para todos os usuarios do Windows (necessario no Win 11)
        try { & icacls $destFile /grant "*S-1-5-32-545:R" /Q 2>&1 | Out-Null } catch {}

        $StyleVal = "10" # Fill
        $TileVal = "0"
        if ($Style -eq "Fit") { $StyleVal = "6" }
        elseif ($Style -eq "Stretch") { $StyleVal = "2" }
        elseif ($Style -eq "Center") { $StyleVal = "0" }
        elseif ($Style -eq "Tile") { $StyleVal = "0"; $TileVal = "1" }

        # 1. Registro de todos os perfis carregados (HKEY_USERS) + remover Policies\System antiga + desativar Spotlight Win 11
        try {
            Get-ChildItem -Path "Registry::HKEY_USERS" -ErrorAction SilentlyContinue |
                Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notmatch '_Classes$' } |
                ForEach-Object {
                    $sid = $_.PSChildName
                    $polKey = "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Policies\System"
                    if (Test-Path $polKey) {
                        # Se existir uma GPO antiga apontando para arquivo local (ex: c:\fundo.jpg),
                        # atualiza tambem o arquivo local e remove a trava para aplicacao imediata
                        try {
                            $oldPolImg = (Get-ItemProperty -Path $polKey -Name "Wallpaper" -ErrorAction SilentlyContinue).Wallpaper
                            if ($oldPolImg -and $oldPolImg -match '^[A-Za-z]:\\.+\.(jpg|jpeg|png|bmp)$' -and $oldPolImg -notmatch '^C:\\Windows\\' -and ($oldPolImg -ne $destFile)) {
                                Copy-Item -Path $destFile -Destination $oldPolImg -Force -ErrorAction SilentlyContinue
                            }
                        } catch {}
                        Remove-ItemProperty -Path $polKey -Name "Wallpaper" -ErrorAction SilentlyContinue
                        Remove-ItemProperty -Path $polKey -Name "WallpaperStyle" -ErrorAction SilentlyContinue
                    }
                    $userKey = "Registry::HKEY_USERS\$sid\Control Panel\Desktop"
                    if (Test-Path $userKey) {
                        Set-ItemProperty -Path $userKey -Name Wallpaper -Value $destFile -Force -ErrorAction SilentlyContinue
                        Set-ItemProperty -Path $userKey -Name WallpaperStyle -Value $StyleVal -Force -ErrorAction SilentlyContinue
                        Set-ItemProperty -Path $userKey -Name TileWallpaper -Value $TileVal -Force -ErrorAction SilentlyContinue
                    }
                    $spotKey = "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings"
                    if (Test-Path $spotKey) {
                        Set-ItemProperty -Path $spotKey -Name "EnabledState" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
                    }
                    $wpExp = "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers"
                    if (Test-Path $wpExp) {
                        Set-ItemProperty -Path $wpExp -Name "BackgroundType" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
                    }
                }
        } catch {}
        # Remove tambem eventual politica de maquina antiga em HKLM\...\Policies\System
        try {
            $lmPol = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"
            if (Test-Path $lmPol) {
                Remove-ItemProperty -Path $lmPol -Name "Wallpaper" -ErrorAction SilentlyContinue
                Remove-ItemProperty -Path $lmPol -Name "WallpaperStyle" -ErrorAction SilentlyContinue
            }
        } catch {}

        # 2. Limpar cache TranscodedWallpaper de todos os perfis em C:\Users (Windows 10/11)
        try {
            Get-ChildItem -Path "C:\Users" -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $tDir = Join-Path $_.FullName "AppData\Roaming\Microsoft\Windows\Themes"
                if (Test-Path (Join-Path $tDir "TranscodedWallpaper")) {
                    Remove-Item -Path (Join-Path $tDir "TranscodedWallpaper") -Force -ErrorAction SilentlyContinue
                }
                if (Test-Path (Join-Path $tDir "CachedFiles")) {
                    Remove-Item -Path (Join-Path $tDir "CachedFiles\*") -Force -ErrorAction SilentlyContinue
                }
            }
        } catch {}

        # 3. Politica global de maquina (PersonalizationCSP - Windows 10/11 Enterprise/Education)
        try {
            $cspKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP"
            if (-not (Test-Path $cspKey)) { New-Item -Path $cspKey -Force | Out-Null }
            Set-ItemProperty -Path $cspKey -Name "DesktopImageStatus" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $cspKey -Name "DesktopImagePath" -Value $destFile -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $cspKey -Name "DesktopImageUrl" -Value $destFile -Force -ErrorAction SilentlyContinue
        } catch {}

        # 4. Aplicar imediatamente na sessao interativa real do usuario (Session 1+ no Windows 10/11!)
        Invoke-UserSessionWallpaper -ImagePath $destFile -StyleVal $StyleVal -TileVal $TileVal

        Write-Host "[$([DateTime]::Now.ToString('HH:mm:ss'))] [OK] Papel de parede corporativo aplicado com sucesso!" -ForegroundColor Green
        return $true
    } catch {
        Write-Warning "Falha ao definir papel de parede: $_"
        Write-AgentLog "Erro em Set-DesktopWallpaper: $_"
        return $false
    }
}

# 7. Auto-atualizacao segura com UTF-8, validacao de sintaxe e substituicao atomica
function Update-SelfAgent([string]$sourceUrl, [bool]$forceWrite) {
    $selfFile = Join-Path $InstallDir "agent.ps1"
    if (-not (Test-Path $selfFile)) { return $false }
    try {
        $newCode = Invoke-HttpGet -url $sourceUrl -timeoutMs 12000
        if (-not $newCode -or $newCode.Length -lt 2000) { return $false }
        if ($newCode -notmatch 'Get-SystemMetrics' -or $newCode -notmatch 'api/heartbeat') { return $false }

        # Valida sintaxe PowerShell antes de gravar (impede que download corrompido quebre o agente)
        try {
            $parseErrors = $null
            $tokens = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput($newCode, [ref]$tokens, [ref]$parseErrors)
            if ($parseErrors -and $parseErrors.Count -gt 0) {
                Write-AgentLog "Atualizacao descartada: erro de sintaxe no script baixado ($($parseErrors.Count))"
                return $false
            }
        } catch {}

        $curCode = ""
        try { $curCode = [System.IO.File]::ReadAllText($selfFile, [System.Text.Encoding]::UTF8) } catch {}
        $normNew = $newCode.TrimStart([char]0xFEFF) -replace "`r`n", "`n"
        $normCur = $curCode.TrimStart([char]0xFEFF) -replace "`r`n", "`n"

        if ($forceWrite -or ($normNew -ne $normCur)) {
            $tmpFile = "$selfFile.tmp"
            [System.IO.File]::WriteAllText($tmpFile, $newCode.TrimStart([char]0xFEFF), (New-Object System.Text.UTF8Encoding $false))
            Move-Item -Path $tmpFile -Destination $selfFile -Force
            if ($forceWrite) {
                try { Remove-Item -Path $ServerFile -Force -ErrorAction SilentlyContinue } catch {}
            }
            Write-AgentLog "Agente atualizado com sucesso a partir de $sourceUrl. Reiniciando..."
            Release-AgentResources
            exit 0
        }
    } catch {
        Write-AgentLog "Falha ao atualizar agente de ${sourceUrl}: $_"
    }
    return $false
}

# ==============================================================
# DESCOBERTA AUTOMATICA DO SERVIDOR (troca de rede / IP / porta)
# Compativel com PowerShell 2.0 (Windows 7) ate PowerShell 7
# ==============================================================
$ServerId = "__ONPC_SERVER_ID__"
$DiscoveryPort = 41234
$AgentListenPort = 41235
$ServerFile = Join-Path $InstallDir "server.txt"
$BakedFile = Join-Path $InstallDir "baked.txt"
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
        if (-not (Test-Path $InstallDir)) { New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null }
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
        $txt = Invoke-HttpGet -url "$base/api/agent/hello" -timeoutMs 4000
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
        Write-AgentLog "Servidor On-PC alterado ($reason): $url"
        try { Write-Host "[$([DateTime]::Now.ToString('HH:mm:ss'))] Servidor On-PC encontrado ($reason): $url" -ForegroundColor Cyan } catch {}
    }
    Save-ServerUrl $url
}

function Get-BroadcastTargets {
    $list = @('255.255.255.255')
    try {
        $nics = Query-WmiClass "Win32_NetworkAdapterConfiguration" "IPEnabled = True" $null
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
        $script:Listener = $null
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
    try { [System.IO.File]::WriteAllText($BakedFile, $BakedServerUrl) } catch {}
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
Write-Host "Iniciando Agente de Monitoramento On-PC Universal" -ForegroundColor Green
Write-Host "Compatibilidade: Windows 7, Windows 8, Windows 10, Windows 11" -ForegroundColor Green
Write-Host "Servidor Alvo: $ServerUrl" -ForegroundColor Yellow
Write-Host "Intervalo: ${IntervalSeconds}s" -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Cyan
Write-AgentLog "Agente iniciado | Servidor: $ServerUrl | SYSTEM: $script:IsSystem"

# Ativar suporte a Wake-on-LAN na inicializacao
Enable-WakeOnLanFeatures

$serverBase = $ServerUrl -replace '/api/heartbeat/?$', ''
$loopCount = 0

while ($true) {
    try {
        $payload = Get-SystemMetrics
        $json = To-Json $payload

        $resStr = Invoke-HttpPost -url $ServerUrl -jsonBody $json -timeoutMs 8000
        $response = From-Json $resStr
        $script:FailCount = 0
        Save-ServerUrl $ServerUrl
        $timeStr = [DateTime]::Now.ToString('HH:mm:ss')
        try { Write-Host "[$timeStr] Heartbeat OK | Host: $($payload.hostname) | IP: $($payload.ip) | CPU: $($payload.cpu_usage)% | RAM: $($payload.memory_usage)%" -ForegroundColor Green } catch {}

        # Sincronizacao do Papel de Parede Corporativo (respeita excecao local C:\OnPcAgent\wallpaper.ignore)
        $ignoreWp = Test-Path (Join-Path $InstallDir "wallpaper.ignore")
        if (-not $ignoreWp -and $response -and $response.wallpaper -and $response.wallpaper.enabled) {
            $wpUrl = [string]$response.wallpaper.url
            $wpVer = [string]$response.wallpaper.version
            $wpStyle = [string]$response.wallpaper.style
            $verFile = Join-Path $InstallDir "wallpaper.ver"
            $engFile = Join-Path $InstallDir "wp_engine.ver"
            $curVer = ""
            $curEng = ""
            try { if (Test-Path $verFile) { $curVer = ([System.IO.File]::ReadAllText($verFile)).Trim() } } catch {}
            try { if (Test-Path $engFile) { $curEng = ([System.IO.File]::ReadAllText($engFile)).Trim() } } catch {}

            # Verifica se alguma politica antiga (ex: GPO com c:\fundo.jpg) voltou a travar o wallpaper
            $hasBlockingPolicy = $false
            try {
                Get-ChildItem -Path "Registry::HKEY_USERS" -ErrorAction SilentlyContinue |
                    Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notmatch '_Classes$' } |
                    ForEach-Object {
                        $pk = "Registry::HKEY_USERS\$($_.PSChildName)\Software\Microsoft\Windows\CurrentVersion\Policies\System"
                        if (Test-Path $pk) {
                            $pv = (Get-ItemProperty -Path $pk -Name "Wallpaper" -ErrorAction SilentlyContinue).Wallpaper
                            if ($pv) { $hasBlockingPolicy = $true }
                        }
                    }
            } catch {}

            # Reaplica tambem se o motor de wallpaper evoluiu ou se politica antiga voltou
            if (($curVer -ne $wpVer -or $curEng -ne $script:WpEngineVersion -or $hasBlockingPolicy) -and $wpUrl) {
                try {
                    Write-Host "[$timeStr] Novo papel de parede corporativo detectado (v$wpVer). Aplicando..." -ForegroundColor Magenta
                    $applied = Set-DesktopWallpaper -ImageUrl $wpUrl -Style $wpStyle
                    if ($applied) {
                        [System.IO.File]::WriteAllText($verFile, $wpVer)
                        [System.IO.File]::WriteAllText($engFile, $script:WpEngineVersion)
                    }
                } catch {
                    Write-Warning "Erro ao sincronizar papel de parede: $_"
                    Write-AgentLog "Erro ao sincronizar wallpaper: $_"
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
                try { Write-Host "[$timeStr] ORDEM RECEBIDA: Atualizando script do agente..." -ForegroundColor Cyan } catch {}
                [void](Update-SelfAgent "$serverBase/download/agent.ps1" $true)
            }
        }

        # Fallback de migracao direta caso o servidor informe redirect_url
        if ($response -and $response.redirect_url) {
            $redir = [string]$response.redirect_url
            if ($redir -match '^https?://\S+/api/heartbeat$' -and $redir -ne $script:ServerUrl) {
                Set-ActiveServer $redir "migracao do servidor"
            }
        }
    }
    catch {
        $timeStr = [DateTime]::Now.ToString('HH:mm:ss')
        try { Write-Warning "[$timeStr] Servidor inacessivel ($ServerUrl). Tentando novamente em ${IntervalSeconds}s..." } catch {}
        Invoke-ServerDiscovery
    }

    # Auto-atualizacao periodica do agente (a cada ~7 minutos)
    $loopCount++
    if ($loopCount -ge 28) {
        $loopCount = 0
        [void](Update-SelfAgent "$serverBase/download/agent.ps1" $false)
    }

    Wait-Interval $IntervalSeconds
}

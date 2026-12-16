@echo off
chcp 65001 >nul
title Meu Papel de Parede Local (Excecao On-PC)

:: Elevacao automatica para Administrador (necessario para remover trava de GPO Policies\System)
net session >nul 2>&1
if %errorLevel% neq 0 (
    if "%~1"=="" (
        powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    ) else (
        powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -ArgumentList '\"%~1\"' -Verb RunAs"
    )
    exit /b
)

set "IMG_ARG=%~1"
set "INSTALL_DIR=C:\OnPcAgent"
if not exist "%INSTALL_DIR%" mkdir "%INSTALL_DIR%" >nul 2>&1

if not "%IMG_ARG%"=="" goto :APLICAR_DIRETO

echo ==============================================================
echo        PAPEL DE PAREDE EXCLUSIVO PARA ESTA MAQUINA
echo ==============================================================
echo.
echo   [1] Escolher uma imagem do computador (mantem monitoramento,
echo       mas bloqueia o papel de parede corporativo nesta maquina)
echo   [2] Sem papel de parede (fundo cor solida limpa + bloqueia
echo       o papel de parede corporativo nesta maquina)
echo   [3] Voltar a receber o papel de parede corporativo do servidor
echo   [0] Sair
echo.
set /p OP="Escolha uma opcao (1, 2, 3 ou 0): "

if "%OP%"=="3" goto :RESTAURAR
if "%OP%"=="2" goto :SEM_PAPEL
if "%OP%"=="1" goto :ESCOLHER
exit /b 0

:ESCOLHER
for /f "usebackq delims=" %%F in (`powershell -NoProfile -ExecutionPolicy Bypass -STA -Command "Add-Type -AssemblyName System.Windows.Forms; $d = New-Object System.Windows.Forms.OpenFileDialog; $d.Title = 'Selecione o seu Papel de Parede'; $d.Filter = 'Imagens (*.jpg;*.jpeg;*.png;*.bmp)|*.jpg;*.jpeg;*.png;*.bmp'; if ($d.ShowDialog() -eq 'OK') { Write-Output $d.FileName }"`) do set "IMG_ARG=%%F"

if "%IMG_ARG%"=="" (
    echo Nenhuma imagem selecionada.
    pause
    exit /b 0
)

:APLICAR_DIRETO
echo.
echo [*] Aplicando imagem exclusiva: "%IMG_ARG%"
echo [*] Ativando excecao local (C:\OnPcAgent\wallpaper.ignore)...

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'SilentlyContinue';" ^
  "$src = $env:IMG_ARG;" ^
  "if (-not (Test-Path -LiteralPath $src)) { Write-Host '[ERRO] Arquivo nao encontrado!' -ForegroundColor Red; exit 1 };" ^
  "$dir = 'C:\OnPcAgent';" ^
  "if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null };" ^
  "$ext = [System.IO.Path]::GetExtension($src).ToLower();" ^
  "if (-not $ext) { $ext = '.jpg' };" ^
  "$dest = Join-Path $dir ('meu-wallpaper' + $ext);" ^
  "Copy-Item -LiteralPath $src -Destination $dest -Force;" ^
  "[System.IO.File]::WriteAllText((Join-Path $dir 'wallpaper.ignore'), 'local-custom-wallpaper');" ^
  "Get-ChildItem -Path 'Registry::HKEY_USERS' | Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notmatch '_Classes$' } | ForEach-Object {" ^
  "  $sid = $_.PSChildName;" ^
  "  $pk = \"Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Policies\System\";" ^
  "  if (Test-Path $pk) {" ^
  "    $old = (Get-ItemProperty -Path $pk -Name 'Wallpaper' -ErrorAction SilentlyContinue).Wallpaper;" ^
  "    if ($old -and $old -match '^[A-Za-z]:\\.+\.(jpg|jpeg|png|bmp)$' -and $old -notmatch '^C:\\Windows\\') { Copy-Item -LiteralPath $dest -Destination $old -Force };" ^
  "    Remove-ItemProperty -Path $pk -Name 'Wallpaper' -ErrorAction SilentlyContinue;" ^
  "    Remove-ItemProperty -Path $pk -Name 'WallpaperStyle' -ErrorAction SilentlyContinue;" ^
  "  };" ^
  "  $dk = \"Registry::HKEY_USERS\$sid\Control Panel\Desktop\";" ^
  "  if (Test-Path $dk) { Set-ItemProperty -Path $dk -Name 'Wallpaper' -Value $dest -Force; Set-ItemProperty -Path $dk -Name 'WallpaperStyle' -Value '10' -Force; Set-ItemProperty -Path $dk -Name 'TileWallpaper' -Value '0' -Force };" ^
  "  $sk = \"Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings\";" ^
  "  if (Test-Path $sk) { Set-ItemProperty -Path $sk -Name 'EnabledState' -Value 0 -Type DWord -Force };" ^
  "  $ek = \"Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers\";" ^
  "  if (Test-Path $ek) { Set-ItemProperty -Path $ek -Name 'BackgroundType' -Value 0 -Type DWord -Force };" ^
  "};" ^
  "$csp = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP';" ^
  "if (Test-Path $csp) { Remove-ItemProperty -Path $csp -Name 'DesktopImagePath','DesktopImageUrl','DesktopImageStatus' -ErrorAction SilentlyContinue };" ^
  "$td = Join-Path $env:APPDATA 'Microsoft\Windows\Themes';" ^
  "if (Test-Path (Join-Path $td 'TranscodedWallpaper')) { Remove-Item (Join-Path $td 'TranscodedWallpaper') -Force };" ^
  "if (Test-Path (Join-Path $td 'CachedFiles')) { Remove-Item (Join-Path $td 'CachedFiles\*') -Force };" ^
  "Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'Wallpaper' -Value $dest -Force;" ^
  "Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'WallpaperStyle' -Value '10' -Force;" ^
  "Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'TileWallpaper' -Value '0' -Force;" ^
  "$sig = '[DllImport(\"user32.dll\", CharSet=CharSet.Auto, SetLastError=true)] public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);';" ^
  "$t = Add-Type -MemberDefinition $sig -Name 'MyWpApi' -Namespace 'OnPcLocal' -PassThru;" ^
  "[void]$t::SystemParametersInfo(0x0014, 0, $dest, 3);" ^
  "& rundll32.exe user32.dll,UpdatePerUserSystemParameters 1, True;" ^
  "Write-Host '[OK] Papel de parede exclusivo aplicado! O On-PC continuara monitorando sem alterar seu fundo.' -ForegroundColor Green"

echo.
pause
exit /b 0

:SEM_PAPEL
echo.
echo [*] Removendo papel de parede (aplicando cor solida limpa)...
echo [*] Ativando excecao local (C:\OnPcAgent\wallpaper.ignore)...

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'SilentlyContinue';" ^
  "$dir = 'C:\OnPcAgent';" ^
  "if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null };" ^
  "[System.IO.File]::WriteAllText((Join-Path $dir 'wallpaper.ignore'), 'no-wallpaper');" ^
  "Get-ChildItem -Path 'Registry::HKEY_USERS' | Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notmatch '_Classes$' } | ForEach-Object {" ^
  "  $sid = $_.PSChildName;" ^
  "  $pk = \"Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Policies\System\";" ^
  "  if (Test-Path $pk) {" ^
  "    Remove-ItemProperty -Path $pk -Name 'Wallpaper' -ErrorAction SilentlyContinue;" ^
  "    Remove-ItemProperty -Path $pk -Name 'WallpaperStyle' -ErrorAction SilentlyContinue;" ^
  "  };" ^
  "  $dk = \"Registry::HKEY_USERS\$sid\Control Panel\Desktop\";" ^
  "  if (Test-Path $dk) { Set-ItemProperty -Path $dk -Name 'Wallpaper' -Value '' -Force };" ^
  "  $ck = \"Registry::HKEY_USERS\$sid\Control Panel\Colors\";" ^
  "  if (Test-Path $ck) { Set-ItemProperty -Path $ck -Name 'Background' -Value '0 0 0' -Force };" ^
  "  $sk = \"Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings\";" ^
  "  if (Test-Path $sk) { Set-ItemProperty -Path $sk -Name 'EnabledState' -Value 0 -Type DWord -Force };" ^
  "  $ek = \"Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers\";" ^
  "  if (Test-Path $ek) { Set-ItemProperty -Path $ek -Name 'BackgroundType' -Value 1 -Type DWord -Force };" ^
  "};" ^
  "$lmPol = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';" ^
  "if (Test-Path $lmPol) { Remove-ItemProperty -Path $lmPol -Name 'Wallpaper','WallpaperStyle' -ErrorAction SilentlyContinue };" ^
  "$csp = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP';" ^
  "if (Test-Path $csp) { Remove-ItemProperty -Path $csp -Name 'DesktopImagePath','DesktopImageUrl','DesktopImageStatus' -ErrorAction SilentlyContinue };" ^
  "$td = Join-Path $env:APPDATA 'Microsoft\Windows\Themes';" ^
  "if (Test-Path (Join-Path $td 'TranscodedWallpaper')) { Remove-Item (Join-Path $td 'TranscodedWallpaper') -Force };" ^
  "if (Test-Path (Join-Path $td 'CachedFiles')) { Remove-Item (Join-Path $td 'CachedFiles\*') -Force };" ^
  "Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'Wallpaper' -Value '' -Force;" ^
  "Set-ItemProperty -Path 'HKCU:\Control Panel\Colors' -Name 'Background' -Value '0 0 0' -Force;" ^
  "$sig = '[DllImport(\"user32.dll\", CharSet=CharSet.Auto, SetLastError=true)] public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni); [DllImport(\"user32.dll\")] public static extern bool SetSysColors(int cElements, int[] lpaElements, int[] lpaRgbValues);';" ^
  "$t = Add-Type -MemberDefinition $sig -Name 'MyNoWpApi' -Namespace 'OnPcLocal' -PassThru;" ^
  "[void]$t::SystemParametersInfo(0x0014, 0, '', 3);" ^
  "[void]$t::SetSysColors(1, [int[]]@(1), [int[]]@(0));" ^
  "& rundll32.exe user32.dll,UpdatePerUserSystemParameters 1, True;" ^
  "Write-Host '[OK] Papel de parede removido (fundo cor solida limpa)! O On-PC continuara monitorando normalmente.' -ForegroundColor Green"

echo.
pause
exit /b 0

:RESTAURAR
echo.
echo [*] Removendo excecao local (C:\OnPcAgent\wallpaper.ignore)...
if exist "%INSTALL_DIR%\wallpaper.ignore" del /f /q "%INSTALL_DIR%\wallpaper.ignore" >nul 2>&1
if exist "%INSTALL_DIR%\wp_engine.ver" del /f /q "%INSTALL_DIR%\wp_engine.ver" >nul 2>&1
if exist "%INSTALL_DIR%\wallpaper.ver" del /f /q "%INSTALL_DIR%\wallpaper.ver" >nul 2>&1
echo [OK] Excecao removida! Em ate 15 segundos esta maquina voltara a receber o papel de parede corporativo do servidor.
echo.
pause
exit /b 0

#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'

Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "  RootMote - Installation automatique Windows    " -ForegroundColor Cyan
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Open Windows Firewall ports (Wi-Fi TCP 9876, UDP 9877-9878)
Write-Host "[1/3] Configuration du pare-feu Windows..." -ForegroundColor Yellow
Remove-NetFirewallRule -DisplayName "RootMote" -ErrorAction SilentlyContinue
Remove-NetFirewallRule -DisplayName "RootMote UDP" -ErrorAction SilentlyContinue
New-NetFirewallRule -DisplayName "RootMote" -Direction Inbound -Protocol TCP -LocalPort 9876 -Action Allow | Out-Null
New-NetFirewallRule -DisplayName "RootMote UDP" -Direction Inbound -Protocol UDP -LocalPort 9877-9878 -Action Allow | Out-Null
Write-Host "      Pare-feu configure (TCP 9876 / UDP 9877-9878)." -ForegroundColor Green

# 2. Install ViGEmBus driver for native multi-player Xbox 360 gamepads (up to 4 players)
Write-Host "[2/3] Verification du pilote manette Xbox (ViGEmBus)..." -ForegroundColor Yellow
$vigem = Get-PnpDevice -FriendlyName "*ViGEm*" -ErrorAction SilentlyContinue
if ($vigem) {
    Write-Host "      ViGEmBus est deja installe !" -ForegroundColor Green
} else {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "      Installation silencieuse de ViGEmBus via winget..." -ForegroundColor Cyan
        winget install --id Nefarius.ViGEmBus --silent --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -eq 0) {
            Write-Host "      ViGEmBus installe avec succes !" -ForegroundColor Green
        } else {
            Write-Host "      [INFO] Installation auto ignoree. Le mode Manette Universelle reste actif." -ForegroundColor Yellow
            Write-Host "             Pour XInput 4 joueurs : https://github.com/nefarius/ViGEmBus/releases" -ForegroundColor Gray
        }
    } else {
        Write-Host "      [INFO] winget absent. Telechargez ViGEmBus si besoin : https://github.com/nefarius/ViGEmBus/releases" -ForegroundColor Yellow
    }
}

# 3. Create Desktop shortcut
Write-Host "[3/3] Creation du raccourci Bureau RootMote..." -ForegroundColor Yellow
$repoRoot = Split-Path -Parent $PSScriptRoot
$launcher = Join-Path $repoRoot "Lancer-RootMote.bat"
if (Test-Path $launcher) {
    $desktop = [Environment]::GetFolderPath("Desktop")
    $lnkPath = Join-Path $desktop "RootMote.lnk"
    $wsh = New-Object -ComObject WScript.Shell
    $sc = $wsh.CreateShortcut($lnkPath)
    $sc.TargetPath = $launcher
    $sc.WorkingDirectory = $repoRoot
    $sc.Description = "Demarrer RootMote Server"
    $sc.Save()
    Write-Host "      Raccourci cree sur le Bureau : $lnkPath" -ForegroundColor Green
}

Write-Host ""
Write-Host "Installation terminee ! Lancez RootMote depuis votre Bureau." -ForegroundColor Green

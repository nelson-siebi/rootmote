Write-Host "=== RootMote Setup Check for Windows ===" -ForegroundColor Cyan

# Check ADB
if (Get-Command adb -ErrorAction SilentlyContinue) {
    Write-Host "[OK] ADB detected: $((Get-Command adb).Source)" -ForegroundColor Green
} else {
    Write-Host "[WARN] ADB not in PATH. USB mode requires Android platform-tools (adb)." -ForegroundColor Yellow
}

# Check ViGEmBus driver
$vigem = Get-PnpDevice -FriendlyName "*ViGEm*" -ErrorAction SilentlyContinue
if ($vigem) {
    Write-Host "[OK] ViGEmBus driver detected (Virtual Xbox 360 gamepad ready)." -ForegroundColor Green
} else {
    Write-Host "[INFO] ViGEmBus driver not detected." -ForegroundColor Yellow
    Write-Host "       Mouse & Keyboard work without it." -ForegroundColor Gray
    Write-Host "       For Virtual Xbox 360 Gamepad support, install ViGEmBus:" -ForegroundColor Gray
    Write-Host "       winget install Nefarius.ViGEmBus" -ForegroundColor White
}

# Check Firewall hint
Write-Host ""
Write-Host "Ports used by RootMote on Wi-Fi LAN:" -ForegroundColor Cyan
Write-Host "  - TCP 9876 (Control, Pairing, USB ADB reverse)"
Write-Host "  - UDP 9877 (120-250Hz Mouse, Gamepad, Gyro)"
Write-Host "Run 'cargo run --release' inside server\ to start RootMote." -ForegroundColor Green

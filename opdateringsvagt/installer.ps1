# Installerer Opdateringsvagten på denne pc (kræver administrator).
# Mappen skal indeholde starter.ps1 og signering.cer ved siden af dette script.
#   .\installer.ps1               installer, spørger efter ntfy-token
#   .\installer.ps1 -Afinstaller  fjern den planlagte opgave
param([switch]$Afinstaller)

$Opgave = 'Opdateringsvagt'
$Mappe  = Join-Path $env:ProgramFiles $Opgave   # kun administratorer kan skrive her
$Ntfy   = 'https://ntfy.useful.dk/homelab-info'
$TokenFil = Join-Path $Mappe 'token.txt'

# WindowsBuiltInRole virker også på dansk Windows, hvor gruppen hedder Administratorer
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Write-Error 'Kør PowerShell som administrator.'; exit 1 }

if ($Afinstaller) {
    Unregister-ScheduledTask -TaskName $Opgave -Confirm:$false
    Write-Host "Opgaven er fjernet. Mappen $Mappe kan slettes."
    exit 0
}

foreach ($f in 'starter.ps1', 'signering.cer') {
    if (-not (Test-Path (Join-Path $PSScriptRoot $f))) { Write-Error "Mangler $f ved siden af installeren."; exit 1 }
}

New-Item -ItemType Directory -Force $Mappe | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'starter.ps1') $Mappe -Force
Copy-Item (Join-Path $PSScriptRoot 'signering.cer') $Mappe -Force
$cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2((Join-Path $Mappe 'signering.cer'))
Write-Host "Signeringscertifikat (tjek at det er dit): $($cert.Thumbprint)"

$hemmelig = Read-Host 'Indsæt ntfy-token til denne pc (tom, hvis ntfy er uden login)' -AsSecureString
$token = (New-Object Net.NetworkCredential('', $hemmelig)).Password.Trim()
if ($token) {
    Set-Content $TokenFil $token -Encoding ascii
    # SID'er: SYSTEM og Administratorer, uanset sprog
    icacls $TokenFil /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null
    if ($LASTEXITCODE -ne 0) { Remove-Item $TokenFil; Write-Error 'Kunne ikke beskytte token-filen.'; exit 1 }
}

$starter = Join-Path $Mappe 'starter.ps1'
$handling = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$starter`""
$dagligt = New-ScheduledTaskTrigger -Daily -At 17:00
$opstart = New-ScheduledTaskTrigger -AtStartup
$opstart.Delay = 'PT10M'
$indstil = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 15)
Register-ScheduledTask -TaskName $Opgave -Action $handling -Trigger $dagligt, $opstart `
    -Settings $indstil -User 'SYSTEM' -RunLevel Highest -Force -ErrorAction Stop | Out-Null

# Hent og kør første gang, så vi ser at hele kæden virker
Write-Host 'Henter og afprøver hovedscriptet ...'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $starter -Test
if (-not (Test-Path (Join-Path $Mappe 'hoved.ps1'))) {
    Write-Warning 'Hovedscriptet blev ikke hentet. Tjek internetforbindelsen og at filerne ligger på GitHub.'
    exit 1
}

$hoved = @{ Title = $env:COMPUTERNAME; Priority = 'default'; Tags = 'windows' }
if ($token) { $hoved.Authorization = "Bearer $token" }
Invoke-RestMethod -Uri $Ntfy -Method Post -TimeoutSec 20 -Headers $hoved -ContentType 'text/plain; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes('Opdateringsvagten er installeret og opdaterer sig selv.')) | Out-Null
Write-Host 'Installeret. Du skulle have fået en besked på ntfy.'

# versjon: 2
# Opdateringsvagt (hovedscript): sender en besked til ntfy, når Windows er bagud.
# Signeret og hentet automatisk af starter.ps1. Ret her, kør signer.ps1, læg filerne på GitHub.
#   -Test   vis kun resultatet, send ingenting
param([switch]$Test)

$Ntfy     = 'https://ntfy.useful.dk/homelab-info'   # virker også uden for huset
$NtfyStatus = 'https://ntfy.useful.dk/homelab-pc'   # daglig status til portalen (ingen besked på telefonen)
$MaxDage  = 40          # Windows udgiver rettelser en gang om måneden
$MinGB    = 15
$Mappe    = Join-Path $env:ProgramFiles 'Opdateringsvagt'   # kun administratorer kan skrive her
$Stempel  = Join-Path $Mappe 'sidst-sendt.txt'
$TokenFil = Join-Path $Mappe 'token.txt'          # kun SYSTEM og administratorer kan læse
$StatusStempel = Join-Path $Mappe 'status-sendt.txt'
$Versjon = [int]([regex]::Match((Get-Content $PSCommandPath -TotalCount 3 -Encoding UTF8 | Out-String), '(?m)^# versjon:\s*(\d+)').Groups[1].Value)

function Send-Besked([string]$Titel, [string]$Tekst) {
    $hoved = @{ Title = $Titel; Priority = 'default'; Tags = 'windows' }
    if (Test-Path $TokenFil) {
        $hoved.Authorization = 'Bearer ' + (Get-Content $TokenFil -TotalCount 1).Trim()
    }
    Invoke-RestMethod -Uri $Ntfy -Method Post -TimeoutSec 20 -ErrorAction Stop `
        -Headers $hoved -ContentType 'text/plain; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes($Tekst)) | Out-Null
}

$problemer = @()

$sidste = Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn | Select-Object -Last 1
if (-not $sidste) {
    $problemer += 'Kan ikke se, hvornår der sidst er opdateret.'
} else {
    $dage = [int]((Get-Date) - $sidste.InstalledOn).TotalDays
    if ($dage -gt $MaxDage) { $problemer += "Ingen Windows-opdatering i $dage dage." }
}

$pause = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction SilentlyContinue).PauseUpdatesExpiryTime
if ($pause -and ([datetime]$pause) -gt (Get-Date)) {
    $problemer += "Opdateringer er sat på pause til $(([datetime]$pause).ToString('d/M'))."
}

$os = Get-CimInstance Win32_OperatingSystem
$oppe = [int]((Get-Date) - $os.LastBootUpTime).TotalDays
$genstart = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
if ($genstart -and $oppe -ge 3) {
    $problemer += "Venter på genstart, og pc'en har kørt i $oppe dage. Vælg Genstart, ikke Luk computeren."
}

$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
$ledig = [math]::Round($disk.FreeSpace / 1GB)
if ($ledig -lt $MinGB) { $problemer += "Kun $ledig GB ledig plads på $env:SystemDrive." }

# Ventende opdateringer (uden de daglige virusdefinitioner). Kun til oplysning.
$venter = $null
try {
    $soeger = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $venter = @($soeger.Search("IsInstalled=0 and IsHidden=0 and Type='Software'").Updates |
        Where-Object { $_.Title -notmatch 'KB2267602' } | ForEach-Object Title)
} catch {
    $venter = $null
}

$oplysning = "Windows build $($os.BuildNumber). Sidste opdatering: " +
    $(if ($sidste) { $sidste.InstalledOn.ToString('d/M yyyy') } else { 'ukendt' }) + "."
if ($null -eq $venter) { $oplysning += ' Kunne ikke søge efter ventende opdateringer.' }
else { $oplysning += " Ventende: $($venter.Count)." }

$tekst = (@($problemer) + $oplysning + @($venter | Select-Object -First 5 | ForEach-Object { "- $_" })) -join "`n"


# Status til portalen: ét kort JSON-objekt, sendes højst hver 6. time, også når alt er i orden.
# Portalen regner selv ud, om en pc er "ikke set". Fejl her må ikke stoppe resten.
$status = [ordered]@{
    v = 1
    navn = $env:COMPUTERNAME
    version = $Versjon
    build = [int]$os.BuildNumber
    sidstOpdateret = $(if ($sidste) { $sidste.InstalledOn.ToString('yyyy-MM-dd') } else { $null })
    ventende = $(if ($null -eq $venter) { $null } else { $venter.Count })
    ledigGB = $ledig
    genstartPaakraevet = [bool]$genstart
    oppetidDage = $oppe
    problemer = @($problemer)
}
$statusJson = $status | ConvertTo-Json -Compress

if ($Test) {
    Write-Host 'STATUS TIL PORTALEN:'
    Write-Host $statusJson
}
elseif (-not ((Test-Path $StatusStempel) -and ((Get-Date) - (Get-Item $StatusStempel).LastWriteTime).TotalHours -lt 6)) {
    try {
        $hoved = @{ Title = 'pc-status'; Priority = 'min'; Tags = 'pcstatus' }
        if (Test-Path $TokenFil) { $hoved.Authorization = 'Bearer ' + (Get-Content $TokenFil -TotalCount 1).Trim() }
        Invoke-RestMethod -Uri $NtfyStatus -Method Post -TimeoutSec 20 -ErrorAction Stop `
            -Headers $hoved -ContentType 'text/plain; charset=utf-8' `
            -Body ([Text.Encoding]::UTF8.GetBytes($statusJson)) | Out-Null
        Set-Content $StatusStempel (Get-Date -Format o)
    } catch { }
}
if ($Test) {
    Write-Host $(if ($problemer) { 'VILLE SENDE:' } else { 'Alt i orden, ville ikke sende:' })
    Write-Host $tekst
    exit 0
}

if (-not $problemer) { exit 0 }

# Højst en besked i døgnet. Kan der ikke sendes (pc'en er ude), prøves igen næste gang.
if ((Test-Path $Stempel) -and ((Get-Date) - (Get-Item $Stempel).LastWriteTime).TotalHours -lt 20) { exit 0 }
Send-Besked "$env:COMPUTERNAME mangler opdatering" $tekst
Set-Content $Stempel (Get-Date -Format o)

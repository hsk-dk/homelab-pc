# Opdateringsvagt, starter: henter hovedscriptet fra GitHub, tjekker signaturen og kører det.
# Installeres én gang. Hovedscriptet opdateres derefter af sig selv.
#   - Kun et script, der er signeret med signering.cer, bliver kørt (ellers ignoreres det).
#   - Er der ingen forbindelse, bruges den sidst hentede gode version.
#   - Ældre version end den installerede afvises (ingen nedgradering).
param([switch]$Test)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Kilde    = 'https://raw.githubusercontent.com/hsk-dk/homelab-pc/main/opdateringsvagt'
$Ntfy     = 'https://ntfy.useful.dk/homelab-info'
$Mappe    = Join-Path $env:ProgramFiles 'Opdateringsvagt'
$Hoved    = Join-Path $Mappe 'hoved.ps1'
$HovedSig = Join-Path $Mappe 'hoved.sig'
$Cert     = Join-Path $Mappe 'signering.cer'
$TokenFil = Join-Path $Mappe 'token.txt'
$FejlStemp = Join-Path $Mappe 'fejl-sendt.txt'

function Send-Fejl([string]$Tekst) {
    # Højst en fejlbesked i døgnet
    if ((Test-Path $FejlStemp) -and ((Get-Date) - (Get-Item $FejlStemp).LastWriteTime).TotalHours -lt 20) { return }
    try {
        $hoved = @{ Title = "$env:COMPUTERNAME: opdateringsvagten har et problem"; Priority = 'default'; Tags = 'warning' }
        if (Test-Path $TokenFil) { $hoved.Authorization = 'Bearer ' + (Get-Content $TokenFil -TotalCount 1).Trim() }
        Invoke-RestMethod -Uri $Ntfy -Method Post -TimeoutSec 20 -Headers $hoved `
            -ContentType 'text/plain; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($Tekst)) | Out-Null
        Set-Content $FejlStemp (Get-Date -Format o)
    } catch { }
}

# Samme tekst uanset linjeskift og BOM, så signaturen passer overalt
function Normaliser([byte[]]$Bytes) {
    $t = (New-Object Text.UTF8Encoding($false)).GetString($Bytes).TrimStart([char]0xFEFF).Replace("`r`n", "`n")
    return ,(New-Object Text.UTF8Encoding($false)).GetBytes($t)
}

function Er-Signeret([string]$ScriptFil, [string]$SigFil) {
    try {
        $bytes = Normaliser ([IO.File]::ReadAllBytes($ScriptFil))
        $sig   = [Convert]::FromBase64String(((Get-Content $SigFil -Raw) -replace '\s', ''))
        $c     = New-Object Security.Cryptography.X509Certificates.X509Certificate2($Cert)
        $rsa   = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($c)
        return $rsa.VerifyData($bytes, $sig, [Security.Cryptography.HashAlgorithmName]::SHA256,
                               [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    } catch { return $false }
}

function Versjon([string]$Fil) {
    if (-not (Test-Path $Fil)) { return 0 }
    $m = [regex]::Match((Get-Content $Fil -TotalCount 3 -Encoding UTF8 | Out-String), '(?m)^# versjon:\s*(\d+)')
    if ($m.Success) { return [int]$m.Groups[1].Value } else { return 0 }
}

# 1) Hent nyeste version. Mislykkes det (pc'en er ude af huset), bruges den gemte.
$nyFil = Join-Path $Mappe 'ny.ps1'
$nySig = Join-Path $Mappe 'ny.sig'
$hentet = $false
try {
    Invoke-WebRequest "$Kilde/opdateringsvagt.ps1" -OutFile $nyFil -UseBasicParsing -TimeoutSec 30
    Invoke-WebRequest "$Kilde/opdateringsvagt.sig" -OutFile $nySig -UseBasicParsing -TimeoutSec 30
    $hentet = $true
} catch { }

if ($hentet) {
    if (-not (Er-Signeret $nyFil $nySig)) {
        Send-Fejl 'Den hentede opdatering har ugyldig signatur og blev ikke brugt. Tjek GitHub-filerne og signer igen.'
    } elseif ((Versjon $nyFil) -lt (Versjon $Hoved)) {
        Send-Fejl 'Den hentede opdatering er ældre end den installerede og blev ikke brugt.'
    } else {
        # Gem med BOM, så Windows PowerShell 5.1 læser æ, ø og å rigtigt
        $tekst = (New-Object Text.UTF8Encoding($false)).GetString((Normaliser ([IO.File]::ReadAllBytes($nyFil))))
        [IO.File]::WriteAllText($Hoved, $tekst, (New-Object Text.UTF8Encoding($true)))
        Copy-Item $nySig $HovedSig -Force
    }
}
Remove-Item $nyFil, $nySig -ErrorAction SilentlyContinue

# 2) Kør kun en signeret version
if (-not (Test-Path $Hoved)) { exit 0 }
if (-not (Er-Signeret $Hoved $HovedSig)) {
    Send-Fejl 'Det gemte hovedscript har ugyldig signatur og blev ikke kørt.'
    exit 1
}
$arg = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $Hoved)
if ($Test) { $arg += '-Test' }
& powershell.exe @arg
exit $LASTEXITCODE

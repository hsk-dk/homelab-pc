# Kører på Henriks egen pc. Signerer opdateringsvagten, så pc'erne vil stole på den.
#   .\signer.ps1 -Opret   én gang: laver nøgle og signering.cer (den offentlige del)
#   .\signer.ps1          hver gang opdateringsvagt.ps1 er rettet: lav opdateringsvagt.sig
# Den private nøgle bliver i din Windows-brugerprofil og forlader aldrig pc'en.
param([switch]$Opret)
$ErrorActionPreference = 'Stop'
$Navn = 'CN=Opdateringsvagt signering'
$Fil  = Join-Path $PSScriptRoot 'opdateringsvagt.ps1'
$SigFil = Join-Path $PSScriptRoot 'opdateringsvagt.sig'

if ($Opret) {
    if (Get-ChildItem Cert:\CurrentUser\My | Where-Object Subject -eq $Navn) {
        Write-Error 'Der findes allerede en nøgle. Slet den først, hvis den skal erstattes (alle pc''er skal så geninstalleres).'
    }
    $c = New-SelfSignedCertificate -Subject $Navn -KeyAlgorithm RSA -KeyLength 3072 -KeyExportPolicy NonExportable `
        -KeyUsage DigitalSignature -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(20)
    Export-Certificate -Cert $c -FilePath (Join-Path $PSScriptRoot 'signering.cer') | Out-Null
    Write-Host "Nøgle oprettet. Fingeraftryk: $($c.Thumbprint)"
    Write-Host 'signering.cer er den offentlige del og må gerne ligge på GitHub og følge med installeren.'
    exit 0
}

$cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object Subject -eq $Navn | Select-Object -First 1
if (-not $cert) { Write-Error 'Ingen nøgle. Kør først: .\signer.ps1 -Opret'; exit 1 }

# Samme normalisering som starteren: UTF-8 uden BOM, kun LF som linjeskift
$t = [IO.File]::ReadAllText($Fil, (New-Object Text.UTF8Encoding($false))).TrimStart([char]0xFEFF).Replace("`r`n", "`n")
$bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($t)
$rsa = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
$sig = $rsa.SignData($bytes, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
[IO.File]::WriteAllText($SigFil, [Convert]::ToBase64String($sig))

$v = [regex]::Match($t, '(?m)^# versjon:\s*(\d+)').Groups[1].Value
Write-Host "Signeret version $v. Læg opdateringsvagt.ps1 og opdateringsvagt.sig på GitHub (hæv versjonsnummeret først, hvis du har rettet noget)."

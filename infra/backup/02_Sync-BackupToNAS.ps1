<#
    Copia los respaldos al servidor fisico de respaldo (segunda copia, medio distinto).
    Programar cada hora.
#>
[CmdletBinding()]
param(
    [string]$Source     = 'D:\Backups\gerocargo',
    [string]$NasPath    = '\\NAS-GEROCARGO\backups\sql',
    [string]$CredentialName = 'nas-gerocargo'
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\99_Common.ps1"

$credential = Get-StoredCredential -Name $CredentialName
if (-not (Test-Path $NasPath)) {
    New-PSDrive -Name BKP -PSProvider FileSystem -Root $NasPath -Credential $credential -ErrorAction Stop | Out-Null
}

$result = robocopy $Source $NasPath /MIR /Z /R:3 /W:10 /MT:8 /NFL /NDL /NP /LOG+:"$Source\robocopy.log"
$code = $LASTEXITCODE

if ($code -ge 8) {
    Write-BackupLog -Level 'ERROR' -Message "Robocopy fallo con codigo $code"
    Send-BackupAlert -Subject 'Sincronizacion a NAS FALLIDA' -Body "Codigo robocopy: $code" -Critical
    exit 1
}

$verified = 0
$failed   = @()

Get-ChildItem $Source -Recurse -File -Filter '*.sha256' | ForEach-Object {
    $target = Join-Path $NasPath ($_.FullName.Substring($Source.Length + 1) -replace '\.sha256$', '')
    if (Test-Path $target) {
        $expected = (Get-Content $_.FullName -Raw).Split(' ')[0].Trim()
        $actual   = (Get-FileHash -Path $target -Algorithm SHA256).Hash
        if ($expected -eq $actual) { $verified++ } else { $failed += $target }
    }
}

if ($failed.Count -gt 0) {
    Send-BackupAlert -Subject 'Integridad comprometida en NAS' -Body ($failed -join "`n") -Critical
    exit 1
}

Write-BackupLog -Level 'INFO' -Message "NAS sincronizado, $verified archivos verificados"

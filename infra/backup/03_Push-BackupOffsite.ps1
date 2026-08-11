<#
    Tercera copia cifrada fuera de sitio con restic.
    El repositorio remoto se configura con retencion inmutable en el proveedor.
    Programar diario 03:30.
#>
[CmdletBinding()]
param(
    [string]$Source       = 'D:\Backups\gerocargo',
    [string]$ResticRepo   = 's3:https://<accountid>.r2.cloudflarestorage.com/gerocargo-backups',
    [string]$PasswordFile = 'C:\ProgramData\gerocargo\restic.pass'
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\99_Common.ps1"

$env:RESTIC_REPOSITORY      = $ResticRepo
$env:RESTIC_PASSWORD_FILE   = $PasswordFile
$env:AWS_ACCESS_KEY_ID      = (Get-StoredSecret -Name 'r2-access-key')
$env:AWS_SECRET_ACCESS_KEY  = (Get-StoredSecret -Name 'r2-secret-key')

try {
    restic snapshots --quiet 2>$null
    if ($LASTEXITCODE -ne 0) { restic init }

    restic backup $Source --tag sql --tag gerocargo --exclude '*.log' --quiet
    if ($LASTEXITCODE -ne 0) { throw "restic backup devolvio $LASTEXITCODE" }

    restic forget --tag sql --keep-daily 14 --keep-weekly 8 --keep-monthly 12 --keep-yearly 3 --prune --quiet
    restic check --read-data-subset=5% --quiet
    if ($LASTEXITCODE -ne 0) { throw 'restic check detecto inconsistencias' }

    Write-BackupLog -Level 'INFO' -Message 'Copia fuera de sitio completada y verificada'
}
catch {
    Write-BackupLog -Level 'ERROR' -Message "Offsite fallo: $($_.Exception.Message)"
    Send-BackupAlert -Subject 'Respaldo fuera de sitio FALLIDO' -Body $_.Exception.Message -Critical
    throw
}
finally {
    Remove-Item Env:AWS_ACCESS_KEY_ID, Env:AWS_SECRET_ACCESS_KEY -ErrorAction SilentlyContinue
}

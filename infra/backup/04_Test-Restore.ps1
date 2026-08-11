<#
    Restauracion automatica de prueba en el servidor de respaldo.
    Un respaldo que no se restaura no es un respaldo.
    Programar domingo 05:00.
#>
[CmdletBinding()]
param(
    [string]$SqlInstance  = 'BACKUP-SRV\SQLBACKUP',
    [string]$SourceDb     = 'gerocargo',
    [string]$RestoreDb    = 'gerocargo_restore_test',
    [string]$BackupRoot   = '\\NAS-GEROCARGO\backups\sql',
    [string]$DataPath     = 'E:\SQLRestore'
)

$ErrorActionPreference = 'Stop'
Import-Module SqlServer -ErrorAction Stop
. "$PSScriptRoot\99_Common.ps1"

$full = Get-ChildItem "$BackupRoot\FULL" -Filter '*.bak' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$diff = Get-ChildItem "$BackupRoot\DIFF" -Filter '*.dif' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt $full.LastWriteTime } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1

if (-not $full) { throw 'No hay respaldo completo disponible' }

$started = Get-Date
New-Item -ItemType Directory -Path $DataPath -Force | Out-Null

Invoke-Sqlcmd -ServerInstance $SqlInstance -TrustServerCertificate -QueryTimeout 7200 -Query @"
IF DB_ID('$RestoreDb') IS NOT NULL
BEGIN
    ALTER DATABASE [$RestoreDb] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE [$RestoreDb];
END
RESTORE DATABASE [$RestoreDb] FROM DISK = N'$($full.FullName)'
WITH MOVE '$SourceDb' TO N'$DataPath\$RestoreDb.mdf',
     MOVE '${SourceDb}_log' TO N'$DataPath\$RestoreDb.ldf',
     NORECOVERY, REPLACE, STATS = 10;
"@

if ($diff) {
    Invoke-Sqlcmd -ServerInstance $SqlInstance -TrustServerCertificate -QueryTimeout 7200 -Query @"
RESTORE DATABASE [$RestoreDb] FROM DISK = N'$($diff.FullName)' WITH NORECOVERY, STATS = 10;
"@
}

Invoke-Sqlcmd -ServerInstance $SqlInstance -TrustServerCertificate -Query "RESTORE DATABASE [$RestoreDb] WITH RECOVERY;"
Invoke-Sqlcmd -ServerInstance $SqlInstance -TrustServerCertificate -QueryTimeout 7200 `
    -Query "DBCC CHECKDB([$RestoreDb]) WITH NO_INFOMSGS, ALL_ERRORMSGS;"

$checks = Invoke-Sqlcmd -ServerInstance $SqlInstance -TrustServerCertificate -Query @"
SELECT
    (SELECT COUNT(*) FROM [$RestoreDb].dbo.tenants)   AS tenants,
    (SELECT COUNT(*) FROM [$RestoreDb].dbo.customers) AS customers,
    (SELECT COUNT(*) FROM [$RestoreDb].dbo.packages)  AS packages,
    (SELECT COUNT(*) FROM [$RestoreDb].dbo.invoices)  AS invoices,
    (SELECT MAX(received_at) FROM [$RestoreDb].dbo.packages) AS last_package;
"@

$minutes = [math]::Round(((Get-Date) - $started).TotalMinutes, 1)
$lag     = if ($checks.last_package) { [math]::Round(((Get-Date) - $checks.last_package).TotalHours, 1) } else { 999 }

$summary = "RTO real: $minutes min | Desfase de datos: $lag h | Agencias: $($checks.tenants) | Clientes: $($checks.customers) | Paquetes: $($checks.packages)"

if ($checks.tenants -lt 1 -or $checks.packages -lt 1 -or $lag -gt 26) {
    Send-BackupAlert -Subject 'Prueba de restauracion CON HALLAZGOS' -Body $summary -Critical
} else {
    Send-BackupAlert -Subject 'Prueba de restauracion correcta' -Body $summary
}

Write-BackupLog -Level 'INFO' -Message $summary
Invoke-Sqlcmd -ServerInstance $SqlInstance -TrustServerCertificate -Query "DROP DATABASE [$RestoreDb];"

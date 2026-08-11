<#
    Respaldo local de SQL Server con verificacion y suma de control.
    Programar: FULL 01:00 domingo, DIFF 01:00 lunes a sabado, LOG cada 15 minutos.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('FULL','DIFF','LOG')][string]$BackupType,
    [string]$SqlInstance = 'localhost',
    [string]$Database    = 'gerocargo',
    [string]$BackupRoot  = 'D:\Backups\gerocargo',
    [int]$RetentionDaysFull = 35,
    [int]$RetentionDaysDiff = 10,
    [int]$RetentionHoursLog = 72
)

$ErrorActionPreference = 'Stop'
Import-Module SqlServer -ErrorAction Stop
. "$PSScriptRoot\99_Common.ps1"

$stamp     = Get-Date -Format 'yyyyMMdd_HHmmss'
$folder    = Join-Path $BackupRoot $BackupType
$extension = @{ FULL = 'bak'; DIFF = 'dif'; LOG = 'trn' }[$BackupType]
$file      = Join-Path $folder "$Database`_$BackupType`_$stamp.$extension"

New-Item -ItemType Directory -Path $folder -Force | Out-Null

$options = switch ($BackupType) {
    'FULL' { "WITH COMPRESSION, CHECKSUM, INIT, STATS = 10" }
    'DIFF' { "WITH DIFFERENTIAL, COMPRESSION, CHECKSUM, INIT, STATS = 10" }
    'LOG'  { "WITH COMPRESSION, CHECKSUM, INIT" }
}

$verb = if ($BackupType -eq 'LOG') { 'BACKUP LOG' } else { 'BACKUP DATABASE' }
$query = "$verb [$Database] TO DISK = N'$file' $options;"

$started = Get-Date
try {
    Invoke-Sqlcmd -ServerInstance $SqlInstance -Query $query -QueryTimeout 7200 -TrustServerCertificate
    Invoke-Sqlcmd -ServerInstance $SqlInstance -QueryTimeout 3600 -TrustServerCertificate `
        -Query "RESTORE VERIFYONLY FROM DISK = N'$file' WITH CHECKSUM;"

    $hash = (Get-FileHash -Path $file -Algorithm SHA256).Hash
    "$hash  $(Split-Path $file -Leaf)" | Out-File "$file.sha256" -Encoding ascii

    $sizeMb   = [math]::Round((Get-Item $file).Length / 1MB, 1)
    $duration = [math]::Round(((Get-Date) - $started).TotalSeconds, 0)

    Write-BackupLog -Level 'INFO' -Message "$BackupType ok: $sizeMb MB en ${duration}s"
    Write-BackupState -Type $BackupType -Status 'ok' -File $file -SizeMb $sizeMb -Hash $hash
}
catch {
    Write-BackupLog -Level 'ERROR' -Message "$BackupType fallo: $($_.Exception.Message)"
    Send-BackupAlert -Subject "Respaldo $BackupType FALLIDO" -Body $_.Exception.Message -Critical
    throw
}

$cutoff = switch ($BackupType) {
    'FULL' { (Get-Date).AddDays(-$RetentionDaysFull) }
    'DIFF' { (Get-Date).AddDays(-$RetentionDaysDiff) }
    'LOG'  { (Get-Date).AddHours(-$RetentionHoursLog) }
}

Get-ChildItem $folder -File | Where-Object { $_.LastWriteTime -lt $cutoff } | Remove-Item -Force

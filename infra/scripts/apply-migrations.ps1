<#
    Equivalente en PowerShell para Windows con SQL Server local.
    Uso: .\apply-migrations.ps1 -SqlServer "localhost" -Database "gerocargo"
#>
[CmdletBinding()]
param(
    [string]$SqlServer = 'localhost',
    [string]$Database  = 'gerocargo',
    [string]$DbDir     = (Join-Path $PSScriptRoot '..\..\db'),
    [switch]$UseSqlAuth,
    [string]$SqlUser,
    [securestring]$SqlPassword
)

$ErrorActionPreference = 'Stop'
Import-Module SqlServer -ErrorAction Stop

$auth = @{ ServerInstance = $SqlServer; TrustServerCertificate = $true; QueryTimeout = 600 }
if ($UseSqlAuth) {
    $auth.Username = $SqlUser
    $auth.Password = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SqlPassword))
}

Write-Host "==> Conectando a $SqlServer" -ForegroundColor Cyan
(Invoke-Sqlcmd @auth -Query "SELECT @@VERSION AS v" -Database master).v.Split("`n")[0]

$fts = (Invoke-Sqlcmd @auth -Database master -Query "SELECT CAST(SERVERPROPERTY('IsFullTextInstalled') AS INT) AS f").f
if ($fts -ne 1) {
    Write-Warning "Busqueda de texto completo no instalada: los indices de texto se omiten."
}

$applied = 0; $skipped = 0

Get-ChildItem $DbDir -Filter '*.sql' | Sort-Object Name | ForEach-Object {
    $version = $_.Name.Split('_')[0]

    $exists = 0
    try {
        $exists = (Invoke-Sqlcmd @auth -Database $Database -Query @"
IF OBJECT_ID('dbo.schema_migrations') IS NULL SELECT 0 AS c
ELSE SELECT COUNT(*) AS c FROM dbo.schema_migrations WHERE version='$version'
"@).c
    } catch { $exists = 0 }

    if ($exists -eq 1) {
        Write-Host "    [ya aplicado] $($_.Name)" -ForegroundColor DarkGray
        $script:skipped++
        return
    }

    Write-Host "    [aplicando]   $($_.Name)" -ForegroundColor Yellow
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $target = if ($version -eq '01') { 'master' } else { $Database }

    Invoke-Sqlcmd @auth -Database $target -InputFile $_.FullName
    $sw.Stop()

    try {
        Invoke-Sqlcmd @auth -Database $Database -Query @"
IF OBJECT_ID('dbo.schema_migrations') IS NOT NULL
AND NOT EXISTS (SELECT 1 FROM dbo.schema_migrations WHERE version='$version')
    INSERT INTO dbo.schema_migrations (version, name, duration_ms)
    VALUES ('$version', N'$($_.Name)', $([int]$sw.ElapsedMilliseconds));
"@
    } catch { }

    $script:applied++
}

Write-Host "==> $applied aplicados, $skipped omitidos" -ForegroundColor Green
Write-Host "==> Verificacion de aislamiento" -ForegroundColor Cyan
Invoke-Sqlcmd @auth -Database $Database -Query "EXEC sec.sp_test_isolation" -Verbose
Write-Host "==> Validacion de integridad" -ForegroundColor Cyan
Invoke-Sqlcmd @auth -Database $Database -Query "EXEC dbo.sp_validate_database @fail_on_error = 0" | Format-Table -AutoSize

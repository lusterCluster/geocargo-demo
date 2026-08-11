<#
    Registra las tareas programadas del sistema de respaldo.
    Ejecutar una vez como administrador.
#>
[CmdletBinding()]
param([string]$ScriptRoot = 'C:\gerocargo\backup')

$ErrorActionPreference = 'Stop'
$account = 'NT AUTHORITY\SYSTEM'

function Register-BackupTask {
    param([string]$Name, [string]$Script, [string]$Arguments, $Trigger)
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptRoot\$Script`" $Arguments"
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit (New-TimeSpan -Hours 4) -RestartCount 2 -RestartInterval (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName $Name -Action $action -Trigger $Trigger -Settings $settings `
        -User $account -RunLevel Highest -Force | Out-Null
    Write-Host "Tarea registrada: $Name"
}

Register-BackupTask -Name 'Gerocargo-Backup-FULL' -Script '01_Backup-Gerocargo.ps1' -Arguments '-BackupType FULL' `
    -Trigger (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 1:00AM)

Register-BackupTask -Name 'Gerocargo-Backup-DIFF' -Script '01_Backup-Gerocargo.ps1' -Arguments '-BackupType DIFF' `
    -Trigger (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday,Tuesday,Wednesday,Thursday,Friday,Saturday -At 1:00AM)

Register-BackupTask -Name 'Gerocargo-Backup-LOG' -Script '01_Backup-Gerocargo.ps1' -Arguments '-BackupType LOG' `
    -Trigger (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 15))

Register-BackupTask -Name 'Gerocargo-Sync-NAS' -Script '02_Sync-BackupToNAS.ps1' -Arguments '' `
    -Trigger (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Hours 1))

Register-BackupTask -Name 'Gerocargo-Offsite' -Script '03_Push-BackupOffsite.ps1' -Arguments '' `
    -Trigger (New-ScheduledTaskTrigger -Daily -At 3:30AM)

Register-BackupTask -Name 'Gerocargo-Test-Restore' -Script '04_Test-Restore.ps1' -Arguments '' `
    -Trigger (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 5:00AM)

Write-Host "`nPendiente: cargar secretos con Set-StoredSecret (telegram-token, telegram-chat, r2-access-key, r2-secret-key)."

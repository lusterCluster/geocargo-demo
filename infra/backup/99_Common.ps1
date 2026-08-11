$script:LogPath   = 'C:\ProgramData\gerocargo\backup.log'
$script:StatePath = 'C:\ProgramData\gerocargo\backup-state.json'
$script:SecretDir = 'C:\ProgramData\gerocargo\secrets'

function Write-BackupLog {
    param([ValidateSet('INFO','WARN','ERROR')][string]$Level, [string]$Message)
    New-Item -ItemType Directory -Path (Split-Path $script:LogPath) -Force | Out-Null
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [$Level] $Message" | Out-File $script:LogPath -Append -Encoding utf8
}

function Write-BackupState {
    param([string]$Type, [string]$Status, [string]$File, [double]$SizeMb, [string]$Hash)
    $state = if (Test-Path $script:StatePath) { Get-Content $script:StatePath -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
    $state | Add-Member -NotePropertyName $Type -NotePropertyValue ([pscustomobject]@{
        status = $Status; file = $File; sizeMb = $SizeMb; sha256 = $Hash; at = (Get-Date).ToString('o')
    }) -Force
    $state | ConvertTo-Json -Depth 5 | Out-File $script:StatePath -Encoding utf8
}

function Get-StoredSecret {
    param([Parameter(Mandatory)][string]$Name)
    $path = Join-Path $script:SecretDir "$Name.xml"
    if (-not (Test-Path $path)) { throw "Secreto '$Name' no encontrado. Genere con Set-StoredSecret." }
    $secure = Import-Clixml $path
    [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
}

function Set-StoredSecret {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][securestring]$Value)
    New-Item -ItemType Directory -Path $script:SecretDir -Force | Out-Null
    $Value | Export-Clixml (Join-Path $script:SecretDir "$Name.xml")
    icacls (Join-Path $script:SecretDir "$Name.xml") /inheritance:r /grant:r "SYSTEM:(R)" "Administrators:(R)" | Out-Null
}

function Get-StoredCredential {
    param([Parameter(Mandatory)][string]$Name)
    Import-Clixml (Join-Path $script:SecretDir "$Name.cred.xml")
}

function Send-BackupAlert {
    param([string]$Subject, [string]$Body, [switch]$Critical)
    $icon  = if ($Critical) { '[CRITICO]' } else { '[OK]' }
    $text  = "$icon $Subject`n`n$Body`n`nServidor: $env:COMPUTERNAME`nHora: $(Get-Date -Format 'yyyy-MM-dd HH:mm')"

    try {
        $token  = Get-StoredSecret -Name 'telegram-token'
        $chatId = Get-StoredSecret -Name 'telegram-chat'
        Invoke-RestMethod -Method Post -Uri "https://api.telegram.org/bot$token/sendMessage" `
            -Body @{ chat_id = $chatId; text = $text } -TimeoutSec 20 | Out-Null
    }
    catch {
        Write-BackupLog -Level 'WARN' -Message "No se pudo enviar la alerta: $($_.Exception.Message)"
    }
}

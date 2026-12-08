<#
.SYNOPSIS
    Удаляет зарегистрированную задачу-напоминание.
#>
[CmdletBinding()]
param(
    [string]$Name = 'Reminder'
)

$ErrorActionPreference = 'Stop'

$out = & schtasks.exe /Delete /TN $Name /F 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Warning ("Не удалось удалить задачу '{0}': {1}" -f $Name, ($out -join ' '))
    exit 1
}

Write-Host "Задача '$Name' удалена."

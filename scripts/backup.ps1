<#
.SYNOPSIS
  Back up and restore the TaskFlow database of one environment.
.EXAMPLE
  .\scripts\backup.ps1 list                       Copies of dev, newest first
  .\scripts\backup.ps1 run -Environment prod      Make a copy now
  .\scripts\backup.ps1 restore -File latest       Put the newest copy back
.NOTES
  A restore replaces every task. It first makes a copy of the current ones, so
  the restore itself can be undone.
#>
param(
    [ValidateSet('list', 'run', 'restore')][string]$Action = 'list',
    [ValidateSet('dev', 'qa', 'staging', 'prod')][string]$Environment = 'dev',
    [ValidatePattern('^(latest|taskflow-\d{8}-\d{6}\.dump)$')][string]$File,
    [string]$Context,
    [switch]$Yes # do not ask before a restore
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$namespace = $Environment -eq 'qa' ? 'taskflow-qa' : 'taskflow'
if (-not $Context) {
    $Context = @{ dev = 'docker-desktop'; qa = 'docker-desktop'; staging = 'aws-staging'; prod = 'azure-prod' }[$Environment]
}

# Quote '--' in calls to this function, or PowerShell removes it
function Invoke-Kubectl {
    kubectl --context $Context -n $namespace @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}

function Get-Backups { # newest first
    @(Invoke-Kubectl exec postgres-0 '--' ls -1r /backups | Where-Object { $_ -match '^taskflow-[\d-]+\.dump$' })
}

function New-Backup {
    $job = "postgres-backup-manual-$(Get-Date -Format 'yyyyMMddHHmmss')"
    Invoke-Kubectl create job $job --from=cronjob/postgres-backup | Out-Null
    $deadline = (Get-Date).AddMinutes(5)
    do {
        Start-Sleep 2
        $status = (Invoke-Kubectl get job $job -o json | ConvertFrom-Json).status
        $failed = $status.conditions | Where-Object { $_.type -eq 'Failed' -and $_.status -eq 'True' }
        if ($failed -or (Get-Date) -gt $deadline) {
            kubectl --context $Context -n $namespace logs "job/$job" | Out-Host
            throw "The backup did not finish. See: kubectl --context $Context -n $namespace describe job $job"
        }
    } until ($status.succeeded)
    Invoke-Kubectl logs "job/$job"
}

switch ($Action) {
    'list' {
        $backups = Get-Backups
        if ($backups) { $backups } else { "No copies in $Environment yet. Make one with: .\scripts\backup.ps1 run -Environment $Environment" }
    }
    'run' { New-Backup }
    'restore' {
        $backups = Get-Backups
        if (-not $File) { throw 'Choose a copy with -File, or use -File latest. See: .\scripts\backup.ps1 list' }
        if ($File -eq 'latest') { $File = $backups | Select-Object -First 1 }
        if (-not $File -or $File -notin $backups) { throw "That copy is not in $Environment." }
        if (-not $Yes -and (Read-Host "This replaces every task in $Environment with $File. Type `"yes`" to continue") -ne 'yes') {
            'Nothing was changed.'; exit 1
        }
        # Set the chosen copy aside first: the new one may push it out of the newest 7
        Invoke-Kubectl exec postgres-0 '--' cp "/backups/$File" /tmp/restore.dump
        'Saving the current tasks first'
        New-Backup
        # One transaction: either everything is restored or nothing changes
        try {
            Invoke-Kubectl exec postgres-0 '--' pg_restore -U taskflow -d taskflow --clean --if-exists --single-transaction --exit-on-error /tmp/restore.dump
        } catch { throw "$File could not be restored. The tasks were not changed." }
        Invoke-Kubectl exec postgres-0 '--' rm /tmp/restore.dump
        "Restored $File in $Environment"
    }
}

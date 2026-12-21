<#
.SYNOPSIS
  Send steady traffic to TaskFlow so the autoscaler adds pods.
.EXAMPLE
  .\scripts\load-test.ps1 -Seconds 120
#>
param([int]$Seconds = 120, [int]$Workers = 8, [string]$Context = 'docker-desktop')
$ErrorActionPreference = 'Stop'
$url = 'http://taskflow-service.taskflow/tasks'
$loop = "for i in `$(seq $Workers); do (end=`$((`$(date +%s) + $Seconds)); " +
    "while [ `$(date +%s) -lt `$end ]; do wget -q -O /dev/null $url; done) & done; wait"

kubectl --context $Context -n default delete pod taskflow-load --ignore-not-found
kubectl --context $Context -n default run taskflow-load --image=busybox:1.37 --restart=Never -- sh -c $loop
if ($LASTEXITCODE -ne 0) { throw 'Could not start the load generator.' }

$end = (Get-Date).AddSeconds($Seconds)
while ((Get-Date) -lt $end) {
    Start-Sleep -Seconds 15
    kubectl --context $Context -n taskflow get hpa taskflow --no-headers
}
kubectl --context $Context -n default delete pod taskflow-load --wait=false
'Load finished. The extra pods go away after about a minute of quiet.'

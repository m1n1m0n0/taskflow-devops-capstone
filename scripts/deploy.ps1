<#
.SYNOPSIS
  Deploy a released TaskFlow version to the local Kubernetes cluster.
.EXAMPLE
  .\scripts\deploy.ps1 -Version v1.0.0
.NOTES
  If the new version does not become ready, the previous one is restored.
#>
param(
    [Parameter(Mandatory)][ValidatePattern('^v\d+\.\d+\.\d+$')][string]$Version,
    [string]$Context = 'docker-desktop',
    [int]$TimeoutSeconds = 120
)
$ErrorActionPreference = 'Stop'
$k8s = Join-Path $PSScriptRoot '..\k8s'
$image = "ghcr.io/m1n1m0n0/taskflow:$Version"

function Invoke-Kubectl {
    kubectl --context $Context @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $args failed" }
}

Invoke-Kubectl apply -f "$k8s\namespace.yaml"
kubectl --context $Context -n taskflow get deployment taskflow --ignore-not-found -o name | Set-Variable existing

$manifest = (Get-Content "$k8s\deployment.yaml" -Raw) -replace 'image: ghcr\.io/\S+/taskflow:\S+', "image: $image"
$manifest | kubectl --context $Context apply -f -
if ($LASTEXITCODE -ne 0) { throw 'The Deployment was rejected; nothing was changed.' }
Invoke-Kubectl apply -f "$k8s\service.yaml" -f "$k8s\networkpolicy.yaml"

kubectl --context $Context -n taskflow rollout status deployment/taskflow --timeout="${TimeoutSeconds}s"
if ($LASTEXITCODE -ne 0) {
    kubectl --context $Context -n taskflow get pods
    kubectl --context $Context -n taskflow get events --sort-by=.metadata.creationTimestamp | Select-Object -Last 8
    if ($existing) {
        Write-Warning "$Version did not become ready. Rolling back."
        Invoke-Kubectl -n taskflow rollout undo deployment/taskflow
        Invoke-Kubectl -n taskflow rollout status deployment/taskflow --timeout=120s
    }
    throw "Deployment of $Version failed."
}

Invoke-Kubectl -n taskflow get pods
$health = Invoke-RestMethod http://localhost:30080/health -TimeoutSec 10
"TaskFlow $Version is $($health.status) at http://localhost:30080"

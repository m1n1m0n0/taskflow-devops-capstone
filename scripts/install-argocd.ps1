<#
.SYNOPSIS
  Install Argo CD and let it deploy TaskFlow from the "deploy" branch.
.NOTES
  Safe to run again. Needs Helm, and at least one release made after the
  "deploy" branch was introduced (v1.2.0 or later).
#>
param([string]$Context = 'docker-desktop', [string]$ChartVersion = '10.20.12')
$ErrorActionPreference = 'Stop'
$dir = Join-Path $PSScriptRoot '..\argocd'

& (Join-Path $PSScriptRoot 'new-db-password.ps1') -Context $Context

helm upgrade --install argocd argo-cd `
    --repo https://argoproj.github.io/argo-helm --version $ChartVersion `
    --kube-context $Context --namespace argocd --create-namespace `
    --values "$dir\values.yaml" --wait --timeout 6m | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'The Helm installation failed.' }

kubectl --context $Context apply -f "$dir\taskflow.yaml"
if ($LASTEXITCODE -ne 0) { throw 'Could not create the TaskFlow application.' }

'Argo CD: http://localhost:30880  (user: admin)'
'Copy the password to the clipboard with:'
"  [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}'))) | Set-Clipboard"

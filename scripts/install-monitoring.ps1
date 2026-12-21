<#
.SYNOPSIS
  Install metrics-server, Prometheus, Grafana and the TaskFlow dashboard.
.NOTES
  Safe to run again. Needs Helm: winget install --id Helm.Helm --exact
#>
param([string]$Context = 'docker-desktop', [string]$ChartVersion = '96.9.1')
$ErrorActionPreference = 'Stop'
$dir = Join-Path $PSScriptRoot '..\monitoring'

function Invoke-Kubectl {
    kubectl --context $Context @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $args failed" }
}

Invoke-Kubectl apply -k "$dir\metrics-server"
kubectl --context $Context create namespace monitoring --dry-run=client -o yaml | kubectl --context $Context apply -f -

if (-not (kubectl --context $Context -n monitoring get secret grafana-admin --ignore-not-found -o name)) {
    $bytes = [byte[]]::new(16)
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    @{
        apiVersion = 'v1'; kind = 'Secret'; type = 'Opaque'
        metadata   = @{ name = 'grafana-admin'; namespace = 'monitoring' }
        stringData = @{
            'admin-user'     = 'admin'
            'admin-password' = ([BitConverter]::ToString($bytes) -replace '-').ToLower()
        }
    } | ConvertTo-Json | kubectl --context $Context create -f -
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the Grafana password.' }
}

helm upgrade --install monitoring kube-prometheus-stack `
    --repo https://prometheus-community.github.io/helm-charts --version $ChartVersion `
    --kube-context $Context --namespace monitoring --values "$dir\values.yaml" --wait --timeout 8m
if ($LASTEXITCODE -ne 0) { throw 'The Helm installation failed.' }

Invoke-Kubectl apply -f "$dir\taskflow-monitor.yaml"
kubectl --context $Context -n monitoring create configmap taskflow-dashboard `
    --from-file=taskflow.json="$dir\grafana-dashboard.json" --dry-run=client -o yaml |
    kubectl --context $Context apply -f -
Invoke-Kubectl -n monitoring label configmap taskflow-dashboard grafana_dashboard=1 --overwrite

'Grafana: http://localhost:30300/d/taskflow  (user: admin)'
'Copy the password to the clipboard with:'
"  [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}'))) | Set-Clipboard"

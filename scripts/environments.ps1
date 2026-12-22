<#
.SYNOPSIS
  The four TaskFlow environments: dev and QA on Docker Desktop, staging on a
  simulated AWS cluster and production on a simulated Azure cluster.
.EXAMPLE
  .\scripts\environments.ps1 up       Create the clusters and connect Argo CD
  .\scripts\environments.ps1 status   Version and health of every environment
  .\scripts\environments.ps1 down     Remove QA and both clusters, with their data
.NOTES
  "up" is safe to run again. Needs Terraform, and Argo CD from install-argocd.ps1.
  Dev is never changed by this script.
#>
param([ValidateSet('up', 'status', 'down')][string]$Action = 'status', [string]$Hub = 'docker-desktop')
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$clouds = @{ 'aws-staging' = 6551; 'azure-prod' = 6552 }

function Assert-Success([string]$Message) { if ($LASTEXITCODE -ne 0) { throw $Message } }

function Connect-Cloud([string]$Name, [int]$Port) {
    $container = "taskflow-$Name"
    $deadline = (Get-Date).AddMinutes(3)
    do {
        # Ready when k3s has created the account that Argo CD uses
        $token = docker exec $container kubectl -n kube-system get secret argocd-deployer -o 'jsonpath={.data.token}' 2>$null
        if (-not $token) {
            if ((Get-Date) -gt $deadline) { throw "$Name did not start. See: docker logs $container" }
            Start-Sleep 3
        }
    } until ($token)

    # Add a kubectl context, without changing the current one
    $config = docker exec $container kubectl config view --raw -o json | ConvertFrom-Json
    $ca = $config.clusters[0].cluster.'certificate-authority-data'
    $user = $config.users[0].user
    kubectl config set-cluster $Name --server "https://127.0.0.1:$Port" | Out-Null
    kubectl config set "clusters.$Name.certificate-authority-data" $ca | Out-Null
    kubectl config set "users.$Name.client-certificate-data" $user.'client-certificate-data' | Out-Null
    kubectl config set "users.$Name.client-key-data" $user.'client-key-data' | Out-Null
    kubectl config set-context $Name --cluster $Name --user $Name --namespace taskflow | Out-Null
    Assert-Success "Could not add the kubectl context $Name."

    & "$PSScriptRoot\new-db-password.ps1" -Context $Name | Out-Null

    # Register the cluster in Argo CD, limited to the taskflow namespace
    $login = @{
        bearerToken     = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($token))
        tlsClientConfig = @{ caData = $ca }
    } | ConvertTo-Json -Compress
    @{
        apiVersion = 'v1'; kind = 'Secret'; type = 'Opaque'
        metadata   = @{
            name = "cluster-$Name"; namespace = 'argocd'
            labels = @{ 'argocd.argoproj.io/secret-type' = 'cluster' }
        }
        stringData = @{
            name = $Name; server = "https://host.docker.internal:$Port"
            namespaces = 'taskflow'; config = $login
        }
    } | ConvertTo-Json -Depth 5 | kubectl --context $Hub apply --server-side --force-conflicts -f - | Out-Null
    Assert-Success "Could not register $Name in Argo CD."
    "$Name is ready"
}

function Show-Status {
    $apps = [ordered]@{
        dev = @('taskflow', $Hub, 'taskflow', 30080); qa = @('taskflow-qa', $Hub, 'taskflow-qa', 30081)
        staging = @('taskflow-staging', 'aws-staging', 'taskflow', 30082)
        prod = @('taskflow-prod', 'azure-prod', 'taskflow', 30083)
    }
    foreach ($name in $apps.Keys) {
        $app, $context, $namespace, $port = $apps[$name]
        $state = kubectl --context $Hub -n argocd get application $app --ignore-not-found -o json | ConvertFrom-Json
        $deployment = kubectl --context $context -n $namespace get deployment taskflow --ignore-not-found -o json 2>$null | ConvertFrom-Json
        try { $answer = (Invoke-RestMethod "http://localhost:$port/health/db" -TimeoutSec 5).status } catch { $answer = 'no answer' }
        [pscustomobject]@{
            Environment = $name
            Cluster     = $context
            Version     = if ($deployment) { ($deployment.spec.template.spec.containers[0].image -split '[:@]')[1] } else { '-' }
            Pods        = if ($deployment) { "$([int]$deployment.status.readyReplicas)/$($deployment.status.replicas)" } else { '-' }
            ArgoCD      = if ($state) { "$($state.status.sync.status) $($state.status.health.status)" } else { 'not installed' }
            App         = $answer
            Url         = "http://localhost:$port"
        }
    }
}

switch ($Action) {
    'up' {
        terraform "-chdir=$repo\clouds" init -input=false | Out-Null
        Assert-Success 'terraform init failed.'
        terraform "-chdir=$repo\clouds" apply -auto-approve -input=false
        Assert-Success 'terraform apply failed.'
        foreach ($name in $clouds.Keys | Sort-Object) { Connect-Cloud $name $clouds[$name] }
        & "$PSScriptRoot\new-db-password.ps1" -Context $Hub -Namespace taskflow-qa | Out-Null
        kubectl --context $Hub apply -f "$repo\argocd\environments.yaml"
        Assert-Success 'Could not create the Argo CD applications.'
    }
    'status' { Show-Status | Format-Table -AutoSize }
    'down' {
        'This deletes the QA, staging and production databases. Dev is kept.'
        if ((Read-Host 'Type "yes" to continue') -ne 'yes') { return }
        kubectl --context $Hub delete -f "$repo\argocd\environments.yaml" --ignore-not-found
        kubectl --context $Hub delete namespace taskflow-qa --ignore-not-found
        foreach ($name in $clouds.Keys) {
            kubectl --context $Hub -n argocd delete secret "cluster-$name" --ignore-not-found
            foreach ($kind in 'context', 'cluster', 'user') { kubectl config "delete-$kind" $name 2>$null | Out-Null }
        }
        terraform "-chdir=$repo\clouds" destroy -auto-approve -input=false
        Assert-Success 'terraform destroy failed.'
    }
}

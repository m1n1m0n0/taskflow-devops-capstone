<#
.SYNOPSIS
  A real AWS environment for a short demo, deployed by the same Argo CD.
.EXAMPLE
  .\scripts\aws-environment.ps1 up       Create it (about 15 minutes) and deploy
  .\scripts\aws-environment.ps1 status   Version, health and address
  .\scripts\aws-environment.ps1 down     Delete everything, then check that nothing is left
  .\scripts\aws-environment.ps1 check    List anything of TaskFlow that still exists in AWS
.NOTES
  AWS bills for every hour it exists, about 0.20 USD. Always finish with "down".
  Sign in first: aws login --region us-east-2 --profile taskflow
#>
param([ValidateSet('up', 'status', 'down', 'check')][string]$Action = 'status', [string]$Hub = 'docker-desktop')
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$name = 'taskflow-live'; $context = 'aws-live'; $region = 'us-east-2'; $awsProfile = 'taskflow'

function Assert-Success([string]$Message) { if ($LASTEXITCODE -ne 0) { throw $Message } }
function Invoke-Aws { aws @args --profile $awsProfile --region $region --no-cli-pager; Assert-Success "aws $($args[0..1]) failed." }
function Confirm-Step([string]$Question) {
    if ((Read-Host "$Question Type `"yes`" to continue") -ne 'yes') { 'Nothing was changed.'; exit 1 }
}

# Load balancers and disks are created by Kubernetes, so Terraform does not know them
function Get-LoadBalancers {
    $names = @(Invoke-Aws elb describe-load-balancers --query 'LoadBalancerDescriptions[].LoadBalancerName' --output json | ConvertFrom-Json)
    foreach ($lb in $names) {
        $tags = Invoke-Aws elb describe-tags --load-balancer-names $lb --query 'TagDescriptions[0].Tags[].Key' --output json | ConvertFrom-Json
        if ($tags -contains "kubernetes.io/cluster/$name") { $lb }
    }
}
function Get-Disks {
    Invoke-Aws ec2 describe-volumes --filters "Name=tag:kubernetes.io/created-for/pvc/namespace,Values=taskflow" --query 'Volumes[].VolumeId' --output json | ConvertFrom-Json
}

function Get-Leftovers {
    Get-LoadBalancers | ForEach-Object { "load balancer $_" }
    Get-Disks | ForEach-Object { "disk $_" }
    Invoke-Aws eks list-clusters --query 'clusters' --output json | ConvertFrom-Json | Where-Object { $_ -eq $name } | ForEach-Object { "cluster $_" }
    $queries = @{
        machine = @('describe-instances', 'Name=instance-state-name,Values=pending,running,stopping,stopped', 'Reservations[].Instances[].InstanceId', "Name=tag:eks:cluster-name,Values=$name")
        network = @('describe-vpcs', "Name=tag:Name,Values=$name", 'Vpcs[].VpcId')
    }
    foreach ($kind in $queries.Keys) {
        $call, $filter, $query, $extra = $queries[$kind]
        $filters = @($filter, $extra | Where-Object { $_ })
        Invoke-Aws ec2 $call --filters @filters --query $query --output json | ConvertFrom-Json | ForEach-Object { "$kind $_" }
    }
    Invoke-Aws iam list-roles --query "Roles[?starts_with(RoleName, '$name-')].RoleName" --output json | ConvertFrom-Json | ForEach-Object { "role $_ (free)" }
}

function Show-Leftovers {
    $left = @(Get-Leftovers)
    if ($left) { 'STILL IN AWS:'; $left | ForEach-Object { "  $_" } } else { 'Nothing of TaskFlow is left in AWS.' }
}

function Set-MyAddress { $env:TF_VAR_my_ip = "$((Invoke-RestMethod https://checkip.amazonaws.com).Trim())/32" }

function Connect-Cluster {
    $endpoint = terraform "-chdir=$repo\aws" output -raw endpoint
    $ca = terraform "-chdir=$repo\aws" output -raw certificate
    kubectl config set-cluster $context --server $endpoint | Out-Null
    kubectl config set "clusters.$context.certificate-authority-data" $ca | Out-Null
    kubectl config set-credentials $context --exec-api-version client.authentication.k8s.io/v1beta1 --exec-command aws `
        --exec-arg "eks,get-token,--cluster-name,$name,--region,$region,--profile,$awsProfile" | Out-Null
    kubectl config set-context $context --cluster $context --user $context --namespace taskflow | Out-Null
    Assert-Success "Could not add the kubectl context $context."

    # The same namespace and Argo CD account as on the simulated clusters, with a real disk type
    (Get-Content "$repo\clouds\cluster.yaml.tftpl" -Raw) -replace '\$\{storage_class\}', 'gp3' `
        -replace 'provisioner: .*', "provisioner: ebs.csi.aws.com`nparameters: { type: gp3, encrypted: `"true`" }" |
        kubectl --context $context apply -f -
    Assert-Success 'Could not prepare the cluster.'
    & "$PSScriptRoot\new-db-password.ps1" -Context $context | Out-Null

    foreach ($try in 1..20) {
        $token = kubectl --context $context -n kube-system get secret argocd-deployer -o 'jsonpath={.data.token}'
        if ($token) { break }
        Start-Sleep 2
    }
    if (-not $token) { throw 'The Argo CD account has no token.' }
    @{
        apiVersion = 'v1'; kind = 'Secret'; type = 'Opaque'
        metadata   = @{
            name = "cluster-$context"; namespace = 'argocd'
            labels = @{ 'argocd.argoproj.io/secret-type' = 'cluster' }
        }
        stringData = @{
            name = $context; server = $endpoint; namespaces = 'taskflow'
            config = @{
                bearerToken     = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($token))
                tlsClientConfig = @{ caData = $ca }
            } | ConvertTo-Json -Compress
        }
    } | ConvertTo-Json -Depth 5 | kubectl --context $Hub apply --server-side --force-conflicts -f - | Out-Null
    Assert-Success 'Could not register the cluster in Argo CD.'
}

switch ($Action) {
    'up' {
        Invoke-Aws sts get-caller-identity --query Arn --output text | Out-Null
        Confirm-Step 'This creates a real AWS cluster that costs about 0.20 USD per hour until you run "down".'
        Set-MyAddress
        terraform "-chdir=$repo\aws" init -input=false | Out-Null
        Assert-Success 'terraform init failed.'
        terraform "-chdir=$repo\aws" apply -auto-approve -input=false
        Assert-Success 'terraform apply failed. Run "down" to remove what was created.'
        Connect-Cluster
        kubectl --context $Hub apply -f "$repo\argocd\aws.yaml"
        Assert-Success 'Could not create the Argo CD application.'
        'Argo CD is deploying. Run "status" in about three minutes.'
    }
    'status' {
        kubectl --context $Hub -n argocd get application taskflow-aws
        kubectl --context $context get nodes, pods, pvc, hpa
        $address = kubectl --context $context get service taskflow-service -o 'jsonpath={.status.loadBalancer.ingress[0].hostname}'
        if ($address) {
            "Address: http://$address"
            try { "App: $((Invoke-RestMethod "http://$address/health/db" -TimeoutSec 10).status)" } catch { 'App: no answer yet (a new address needs a few minutes)' }
        }
    }
    'down' {
        Confirm-Step 'This deletes the AWS environment and its database.'
        # Argo CD first, or it would create everything again
        kubectl --context $Hub delete -f "$repo\argocd\aws.yaml" --ignore-not-found
        kubectl --context $Hub -n argocd delete secret "cluster-$context" --ignore-not-found
        # Then what Kubernetes created: the load balancer and the disk
        if ((kubectl config get-contexts -o name) -contains $context) {
            kubectl --context $context delete namespace taskflow --ignore-not-found --timeout=5m
            if ($LASTEXITCODE -ne 0) { Write-Warning 'Could not delete the namespace. Checking AWS directly.' }
        }
        $deadline = (Get-Date).AddMinutes(5)
        while ((@(Get-LoadBalancers) + @(Get-Disks)) -and (Get-Date) -lt $deadline) { 'Waiting for the load balancer and disk...'; Start-Sleep 10 }
        Set-MyAddress
        terraform "-chdir=$repo\aws" destroy -auto-approve -input=false
        $failed = $LASTEXITCODE -ne 0
        if (-not $failed) { foreach ($kind in 'context', 'cluster', 'user') { kubectl config "delete-$kind" $context 2>$null | Out-Null } }
        Show-Leftovers
        if ($failed) { throw 'terraform destroy failed. Run "down" again.' }
    }
    'check' { Show-Leftovers }
}

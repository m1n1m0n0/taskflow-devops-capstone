<#
.SYNOPSIS
  Break something on purpose, show how it is detected, then fix it.
.DESCRIPTION
  unit-test, secret, dependency, image,
  policy                                  Run the CI tool on a broken copy, then on
                                          the real project. Needs Docker.
  invalid-yaml, crash, wrong-tag, health  Break a copy of TaskFlow in the namespace
                                          taskflow-demo. The real app is not touched.
.EXAMPLE
  .\scripts\failure-demo.ps1 wrong-tag         # break it and look at the evidence
  .\scripts\failure-demo.ps1 wrong-tag -Fix    # repair it
  .\scripts\failure-demo.ps1 -Cleanup          # remove the demo namespace
#>
param(
    [Parameter(Position = 0)]
    [ValidateSet('unit-test', 'secret', 'dependency', 'image', 'policy', 'invalid-yaml', 'crash', 'wrong-tag', 'health')]
    [string]$Scenario,
    [switch]$Fix,
    [switch]$Cleanup,
    [string]$Context = 'docker-desktop'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false # tools are meant to fail here
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$python = 'python:3.11-slim'
$ns = 'taskflow-demo'

function Write-Step($Text) { Write-Host "`n== $Text" -ForegroundColor Cyan }
function Show-Result([int]$Code, [string]$What) {
    if ($Code -eq 0) { Write-Host "PASS: $What" -ForegroundColor Green }
    else { Write-Host "BLOCKED (exit code $Code): $What" -ForegroundColor Red }
}
function Invoke-Demo {
    if ($MyInvocation.ExpectingInput) { $input | kubectl --context $Context -n $ns @args }
    else { kubectl --context $Context -n $ns @args }
}
function Wait-ForPod([string]$Pattern) {
    foreach ($i in 1..30) {
        if ((Invoke-Demo get pods --no-headers 2>$null) -match $Pattern) { return }
        Start-Sleep -Seconds 2
    }
    Write-Warning "No pod reached '$Pattern' within a minute."
}
function Initialize-Demo {
    # The real manifest in another namespace. Without PGHOST the app keeps its
    # tasks in memory, so the demo needs no database.
    kubectl --context $Context create namespace $ns --dry-run=client -o yaml | kubectl --context $Context apply -f - | Out-Null
    Invoke-Demo create configmap taskflow-db --dry-run=client -o yaml | Invoke-Demo apply -f - | Out-Null
    Invoke-Demo create secret generic taskflow-db --from-literal=password=unused --dry-run=client -o yaml | Invoke-Demo apply -f - | Out-Null
    (Get-Content "$repo\k8s\deployment.yaml" -Raw) -replace 'namespace: taskflow\b', "namespace: $ns" | Invoke-Demo apply -f - | Out-Null
    Invoke-Demo rollout status deployment/taskflow --timeout=90s
    if ($LASTEXITCODE -ne 0) { throw 'The healthy demo app did not start.' }
}

if ($Cleanup) { kubectl --context $Context delete namespace $ns --ignore-not-found; return }
if (-not $Scenario) { Get-Help $PSCommandPath; return }

if ($Scenario -in 'crash', 'wrong-tag', 'health') {
    if ($Fix) {
        Write-Step 'Fix: go back to the last working version'
        Invoke-Demo rollout undo deployment/taskflow 2>$null
        Invoke-Demo rollout status deployment/taskflow --timeout=90s
        Invoke-Demo get pods
        return
    }
    Write-Step 'Start: a healthy copy of TaskFlow'
    Initialize-Demo
    Invoke-Demo get pods

    switch ($Scenario) {
        'crash' {
            Write-Step 'Break: start gunicorn with an app name that does not exist'
            '[{"op":"add","path":"/spec/template/spec/containers/0/command","value":["gunicorn","--no-control-socket","--worker-tmp-dir","/dev/shm","app.main:wrong"]}]' | Set-Variable patch
            $pattern = 'CrashLoopBackOff'
        }
        'wrong-tag' {
            Write-Step 'Break: ask for an image tag that was never published'
            '[{"op":"replace","path":"/spec/template/spec/containers/0/image","value":"ghcr.io/m1n1m0n0/taskflow:v9.9.9"}]' | Set-Variable patch
            $pattern = 'ImagePullBackOff'
        }
        'health' {
            Write-Step 'Break: point the readiness probe at a page that does not exist'
            '[{"op":"replace","path":"/spec/template/spec/containers/0/readinessProbe/httpGet/path","value":"/wrong"}]' | Set-Variable patch
            $pattern = '0/1\s+Running'
        }
    }
    $file = New-TemporaryFile
    Set-Content $file $patch
    Invoke-Demo patch deployment taskflow --type=json --patch-file $file
    Remove-Item $file
    Wait-ForPod $pattern
    if ($Scenario -eq 'health') { Start-Sleep -Seconds 10 } # let the probe fail once

    Write-Step '1. Pod status: the old pod still serves, the new one is not ready'
    Invoke-Demo get pods
    $bad = Invoke-Demo get pods --sort-by=.metadata.creationTimestamp -o name | Select-Object -Last 1
    Write-Step "2. Events of the new pod: kubectl describe $bad -n $ns"
    Invoke-Demo get events --field-selector "involvedObject.name=$($bad -replace '^pod/')" --sort-by=.lastTimestamp -o custom-columns='REASON:.reason,MESSAGE:.message' |
        Select-Object -Last 5
    if ($Scenario -eq 'crash') {
        Write-Step "3. Why it stopped: kubectl logs $bad -n $ns --previous"
        Invoke-Demo logs $bad --previous --tail=7
    }
    Write-Step "To repair it: .\scripts\failure-demo.ps1 $Scenario -Fix"
    return
}

if ($Scenario -eq 'invalid-yaml') {
    # A dry run: the cluster checks the file but creates nothing
    $good = (Get-Content "$repo\k8s\deployment.yaml" -Raw) -replace 'namespace: taskflow\b', 'namespace: default'
    Write-Step 'Break: a port number written as text'
    $good -replace 'containerPort: 5000', 'containerPort: five-thousand' | kubectl --context $Context apply --dry-run=server -f -
    Show-Result $LASTEXITCODE 'broken deployment.yaml'
    Write-Step 'Fix: the real file'
    $good | kubectl --context $Context apply --dry-run=server -f -
    Show-Result $LASTEXITCODE 'deployment.yaml'
    return
}

$work = Join-Path ([IO.Path]::GetTempPath()) "taskflow-demo-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory $work | Out-Null
try {
    switch ($Scenario) {
        'unit-test' {
            Copy-Item "$repo\app", "$repo\tests", "$repo\templates", "$repo\requirements*.txt" $work -Recurse
            $main = "$work\app\main.py"
            $test = 'pip install -q --root-user-action=ignore --disable-pip-version-check -r requirements-dev.txt && python -m pytest -q -p no:cacheprovider --tb=line'
            Write-Step 'Break: /health answers "broken" instead of "healthy"'
            $source = Get-Content $main -Raw
            $broken = $source -replace '"healthy"', '"broken"'
            if ($broken -eq $source) { throw 'Nothing to break in app/main.py.' }
            Set-Content $main $broken -NoNewline
            docker run --rm -v "${work}:/src" -w /src $python sh -c $test
            Show-Result $LASTEXITCODE 'unit tests with the bug'
            Write-Step 'Fix: undo the change'
            Set-Content $main $source -NoNewline
            docker run --rm -v "${work}:/src" -w /src $python sh -c $test
            Show-Result $LASTEXITCODE 'unit tests'
        }
        'secret' {
            $scan = 'ghcr.io/gitleaks/gitleaks:v8.30.1'
            Write-Step 'Break: commit a key (random, made up now) and delete it in the next commit'
            $fake = 'ghp_' + -join (1..36 | ForEach-Object { [char[]]'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789' | Get-Random })
            git -C $work init -q
            Set-Content "$work\config.py" "GITHUB_TOKEN = `"$fake`""
            git -C $work add .
            git -C $work -c user.name=demo -c user.email=demo@example.invalid commit -q -m 'Add config'
            git -C $work rm -q config.py
            git -C $work -c user.name=demo -c user.email=demo@example.invalid commit -q -m 'Remove key'
            docker run --rm -v "${work}:/src" $scan git /src --redact --verbose --no-banner
            Show-Result $LASTEXITCODE 'the key is still in the history, so it must be revoked'
            Write-Step 'The real repository, whole history'
            docker run --rm -v "${repo}:/src:ro" $scan git /src --redact --no-banner
            Show-Result $LASTEXITCODE 'no secrets'
        }
        'dependency' {
            $audit = 'pip install -q --root-user-action=ignore --disable-pip-version-check pip-audit==2.10.1 && pip-audit -r'
            Write-Step 'Break: the Flask version from the handout'
            Set-Content "$work\old.txt" 'Flask==3.1.0'
            docker run --rm -v "${work}:/src:ro" $python sh -c "$audit /src/old.txt"
            Show-Result $LASTEXITCODE 'Flask 3.1.0'
            Write-Step 'Fix: the versions this project uses'
            docker run --rm -v "${repo}:/src:ro" $python sh -c "$audit /src/requirements-dev.txt"
            Show-Result $LASTEXITCODE 'requirements-dev.txt'
        }
        'policy' {
            $conftest = 'openpolicyagent/conftest:v0.71.1'
            New-Item -ItemType Directory "$work\k8s" | Out-Null
            Copy-Item "$repo\policy" $work -Recurse
            Write-Step 'Break: allow root and set a fixed number of pods'
            $source = Get-Content "$repo\k8s\deployment.yaml" -Raw
            $source -replace 'runAsNonRoot: true', 'runAsNonRoot: false' -replace '(?m)^spec:', "spec:`n  replicas: 2" |
                Set-Content "$work\k8s\deployment.yaml"
            docker run --rm -v "${work}:/project:ro" $conftest test k8s --policy policy
            Show-Result $LASTEXITCODE 'deployment.yaml against the project rules'
            Write-Step 'Fix: the real files'
            docker run --rm -v "${repo}:/project:ro" $conftest test k8s --policy policy
            Show-Result $LASTEXITCODE 'k8s/'
        }
        'image' {
            $base = (Select-String -Path "$repo\Dockerfile" -Pattern '^FROM (python:\S+)').Matches[0].Groups[1].Value
            $trivy = 'image', '--quiet', '--scanners', 'vuln', '--severity', 'HIGH,CRITICAL', '--ignore-unfixed', '--exit-code', '1', '--table-mode', 'detailed'
            Write-Step 'Break: scan the base image, which still contains pip and its tools'
            docker run --rm -v trivy-demo-cache:/root/.cache ghcr.io/aquasecurity/trivy:0.77.0 @trivy $base
            Show-Result $LASTEXITCODE 'base image'
            Write-Step 'Fix: the TaskFlow image, where the Dockerfile removes them'
            $image = (Select-String -Path "$repo\k8s\deployment.yaml" -Pattern 'image: (\S+)').Matches[0].Groups[1].Value
            docker run --rm -v trivy-demo-cache:/root/.cache ghcr.io/aquasecurity/trivy:0.77.0 @trivy $image
            Show-Result $LASTEXITCODE $image
        }
    }
}
finally { Remove-Item $work -Recurse -Force }

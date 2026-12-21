<#
.SYNOPSIS
  Create the database password as a Secret, once, with a random value.
.NOTES
  Uses "create", not "apply", because apply would also store a copy of the
  password in an annotation. An existing password is never changed.
#>
param([string]$Context = 'docker-desktop')
$ErrorActionPreference = 'Stop'

kubectl --context $Context apply -f (Join-Path $PSScriptRoot '..\k8s\namespace.yaml')
if ($LASTEXITCODE -ne 0) { throw 'Could not create the taskflow namespace.' }
$secret = kubectl --context $Context -n taskflow get secret taskflow-db --ignore-not-found -o name
if ($LASTEXITCODE -ne 0) { throw 'Could not read the taskflow namespace.' }
if ($secret) { return }

$bytes = [byte[]]::new(24)
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
@{
    apiVersion = 'v1'; kind = 'Secret'; type = 'Opaque'
    metadata   = @{ name = 'taskflow-db'; namespace = 'taskflow' }
    stringData = @{ password = ([BitConverter]::ToString($bytes) -replace '-').ToLower() }
} | ConvertTo-Json | kubectl --context $Context create -f -
if ($LASTEXITCODE -ne 0) { throw 'Could not create the database password.' }

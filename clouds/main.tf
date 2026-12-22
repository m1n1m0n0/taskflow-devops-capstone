# Simulated clouds: one small Kubernetes cluster (k3s) per cloud, each in its
# own Docker container. Nothing here contacts AWS or Azure, and nothing is billed.
terraform {
  required_version = ">= 1.5"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 4.7"
    }
  }
}

provider "docker" {}

locals {
  clouds = {
    aws-staging = {
      region        = "us-east-1"
      storage_class = "gp3" # the usual name on EKS
      api_port      = 6551
      app_port      = 30082
    }
    azure-prod = {
      region        = "eastus"
      storage_class = "managed-csi" # the usual name on AKS
      api_port      = 6552
      app_port      = 30083
    }
  }
}

resource "docker_image" "k3s" {
  name         = "rancher/k3s:v1.36.8-k3s1@sha256:be6b5f16c4979560eb7a6450470bff646e84e7c1f00d6cfc473c6c0894b2a834"
  keep_locally = true
}

resource "docker_volume" "data" {
  for_each = local.clouds
  name     = "taskflow-${each.key}"
}

resource "docker_container" "cluster" {
  # checkov:skip=CKV2_TASKFLOW_1:A Kubernetes node has to write to its own filesystem
  # checkov:skip=CKV2_TASKFLOW_2:A Kubernetes node in Docker needs privileged mode. TaskFlow itself never does
  for_each = local.clouds

  name       = "taskflow-${each.key}"
  hostname   = each.key
  image      = docker_image.k3s.image_id
  privileged = true
  restart    = "unless-stopped"
  memory     = 3072

  command = [
    "server",
    "--disable=traefik",
    "--tls-san=host.docker.internal", # the name Argo CD uses to reach it
    "--node-name=${each.key}",
    "--node-label=topology.kubernetes.io/region=${each.value.region}",
  ]

  tmpfs = {
    "/run"     = ""
    "/var/run" = ""
  }

  volumes {
    volume_name    = docker_volume.data[each.key].name
    container_path = "/var/lib/rancher/k3s"
  }

  # k3s applies every file in this folder when it starts
  upload {
    file    = "/var/lib/rancher/k3s/server/manifests/taskflow-cloud.yaml"
    content = templatefile("${path.module}/cluster.yaml.tftpl", each.value)
  }

  ports {
    internal = 6443
    external = each.value.api_port
    ip       = "127.0.0.1"
  }

  ports {
    internal = 80
    external = each.value.app_port
    ip       = "127.0.0.1"
  }
}

output "app_urls" {
  description = "Where each simulated cloud serves TaskFlow"
  value       = { for name, cloud in local.clouds : name => "http://localhost:${cloud.app_port}" }
}

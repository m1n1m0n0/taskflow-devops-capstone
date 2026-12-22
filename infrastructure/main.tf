terraform {
  required_version = ">= 1.5"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 4.7"
    }
  }
}

# Connects to the local Docker daemon. No cloud account is involved.
provider "docker" {}

resource "docker_image" "taskflow" {
  name = var.image_name

  build {
    context = ".."
    tag     = [var.image_name]
  }

  # Rebuild when anything that ends up in the image changes
  triggers = {
    source = sha1(join("", [
      for f in sort(concat(
        ["Dockerfile", "requirements.txt"],
        tolist(fileset("${path.module}/..", "app/*.py")),
        tolist(fileset("${path.module}/..", "templates/*.html")),
      )) : filesha1("${path.module}/../${f}")
    ]))
  }
}

resource "docker_container" "taskflow" {
  name  = "taskflow-terraform"
  image = docker_image.taskflow.image_id

  # Same restrictions as the Kubernetes pods
  read_only     = true
  security_opts = ["no-new-privileges:true"]
  memory        = 256
  memory_swap   = 256 # same as memory: no swap
  capabilities {
    drop = ["ALL"]
  }

  # Wait for the image's health check, so apply fails if the app does not answer
  wait         = true
  wait_timeout = 60

  ports {
    internal = 5000
    external = var.host_port
    ip       = "127.0.0.1"
  }
}

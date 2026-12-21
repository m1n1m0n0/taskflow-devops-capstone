output "url" {
  description = "Where the application answers"
  value       = "http://localhost:${var.host_port}"
}

output "container_name" {
  description = "Name of the running container"
  value       = docker_container.taskflow.name
}

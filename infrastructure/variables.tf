variable "image_name" {
  description = "Name and tag for the image Terraform builds"
  type        = string
  default     = "taskflow:terraform"
}

variable "host_port" {
  description = "Port on this computer that forwards to the container"
  type        = number
  default     = 5001

  validation {
    condition     = var.host_port >= 1024 && var.host_port <= 65535
    error_message = "Use a port from 1024 to 65535."
  }
}

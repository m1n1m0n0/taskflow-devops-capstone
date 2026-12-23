variable "name" {
  description = "Name of the cluster and everything around it"
  type        = string
  default     = "taskflow-live"
}

variable "region" {
  description = "AWS Region"
  type        = string
  default     = "us-east-2"
}

variable "profile" {
  description = "AWS CLI profile to sign in with (aws login --profile taskflow)"
  type        = string
  default     = "taskflow"
}

variable "my_ip" {
  description = "The only public address that may reach the cluster and the app, as a.b.c.d/32"
  type        = string

  validation {
    condition     = can(cidrhost(var.my_ip, 0)) && endswith(var.my_ip, "/32")
    error_message = "Use one address, for example 203.0.113.7/32."
  }
}

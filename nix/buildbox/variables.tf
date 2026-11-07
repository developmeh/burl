variable "budget_email" {
  description = "Where the budget's 50, 80 and 100% alerts go. Set in terraform.tfvars, which is gitignored."
  type        = string
}

variable "ssh_cidr" {
  description = "The one address allowed to SSH in, as a /32. box.sh passes this machine's current public address."
  type        = string

  validation {
    condition     = can(cidrhost(var.ssh_cidr, 0)) && var.ssh_cidr != "0.0.0.0/0"
    error_message = "ssh_cidr must be a CIDR block, and not 0.0.0.0/0."
  }
}

variable "running" {
  description = "true starts the builder, false stops it and keeps its disk."
  type        = bool
  default     = true
}

# A NixOS release as its image names it. Changing it moves the box to a
# new channel on its next boot. A new image needs `tofu apply -replace`
# as well, because main.tf ignores AMI changes on an existing box.
variable "nixos_release" {
  type    = string
  default = "26.05.13297.fa1373130d5a"
}

variable "instance_type" {
  description = "Set from the first measured check (plan 281)."
  type        = string
  default     = "c6a.4xlarge"
}

variable "availability_zone" {
  type    = string
  default = "us-east-2a"
}

variable "root_volume_gb" {
  type    = number
  default = 200
}

# nix collects garbage while a build runs once free space falls under
# min_free, and stops when it reaches max_free.
variable "min_free_gb" {
  type    = number
  default = 30
}

variable "max_free_gb" {
  type    = number
  default = 60
}

variable "ssh_public_key_path" {
  type    = string
  default = "~/.ssh/buildbox_ed25519.pub"
}

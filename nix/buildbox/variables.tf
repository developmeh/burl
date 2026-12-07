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
  description = "true creates the builder, false destroys it and its disk."
  type        = bool
  default     = true
}

# A NixOS release as its image names it. It sets both the image and the
# channel the box rebuilds from, and the next `box up` uses it.
variable "nixos_release" {
  type    = string
  default = "26.05.13297.fa1373130d5a"
}

# The types the fleet may launch, tried in this order, each in every
# zone. All must have the same vCPU count (main.tf checks it), and the
# 8-vCPU on-demand quota (L-1216C47A, read 2026-11-07) allows one 8-vCPU
# box. The order is cheapest first: on-demand us-east-2 Linux $0.4536,
# $0.5040, $0.5292 and $0.6086 an hour (AWS's public price map, published
# 2026-11-07). The default is 64 GiB r types only: the box's memory peak
# under a full check has not been measured, and the m types' 32 GiB would
# be licensed only by a full-check peak under about 24 GiB
# (burl-coordinator, 2026-11-07).
#
# Paul ruled on 2026-11-22 (REVIEW 1659): r7a.2xlarge first, r6i.2xlarge as
# the fallback, so the order is no longer cheapest first. Only these two
# are listed exact renderers in ui/spec/render/golden.renderer (the EPYC
# 9R14 and the Xeon 8375C); r6a and r7i were never measured, so they no
# longer launch. r7a costs $0.1046 an hour more than r6i when it has
# capacity.
variable "instance_types" {
  type    = list(string)
  default = ["r7a.2xlarge", "r6i.2xlarge"]

  validation {
    condition     = length(var.instance_types) > 0
    error_message = "instance_types needs at least one type."
  }
}

# The account's on-demand vCPU quota for standard instances (L-1216C47A),
# read by Paul on 2026-11-07: 8. His request for 32 (e713f9f2…) was then
# pending. The box's IAM user may not read quotas
# (servicequotas:GetServiceQuota is denied), so the value is set here, or
# in terraform.tfvars once the request lands. A box above it fails at
# plan time, with this quota named, rather than as a fleet error.
variable "vcpu_quota" {
  type    = number
  default = 8
}

# 200 for the store, plus 32 for the swapfile at half of the default
# types' 64 GiB (buildbox-swap in configuration.nix.tftpl, BOXSWAP). A
# larger type takes its swap from the store's share, down to nix's
# max-free; the unit says when it caps.
variable "root_volume_gb" {
  type    = number
  default = 232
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

# Minutes with no build and no SSH session before the box stops itself
# (idle.sh). Paul approved an idle auto-down on 2026-11-07, at about 30.
variable "idle_minutes" {
  type    = number
  default = 30

  validation {
    condition     = var.idle_minutes >= 5
    error_message = "idle_minutes under 5 would stop a box between the steps of one check."
  }
}

variable "ssh_public_key_path" {
  type    = string
  default = "~/.ssh/buildbox_ed25519.pub"
}

# The port the box's kwike daemon serves mTLS on (plan 1272). The
# security group opens it to ssh_cidr only, and the laptop reaches it as
# buildbox:<port> with the box's address substituted.
variable "kwike_port" {
  type    = number
  default = 18472
}

# The laptop's kwike client certificate: the only client the box's kwike
# daemon accepts. Its certificate, never its key (main.tf refuses a file
# holding a private key). box.sh makes the laptop's identity with
# `kwike cert init` before any plan or apply, if there is none.
variable "kwike_client_cert_path" {
  type    = string
  default = "~/.kwike/tls/cert.pem"
}

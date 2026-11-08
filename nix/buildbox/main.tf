# One NixOS on-demand instance in us-east-2, used as a remote nix builder for
# this machine (plan 281, BUILDBOX), launched by an instant EC2 fleet that
# may pick any of several instance types in any of the region's zones.
# `just box up` creates it and
# `just box down` destroys it, disk included, so it costs nothing while
# down. The key pair, security group and budget stay; they cost nothing.
# Drive it through ./box.sh rather than tofu directly.
#
# The state and terraform.tfvars live in ~/.local/state/burl-buildbox/,
# outside every checkout, so any worktree drives the same box and
# removing one cannot lose the record of what exists. box.sh passes the
# path to `tofu init` as backend config; the lock sits beside the state,
# so two checkouts cannot apply at once.

terraform {
  backend "local" {}
  required_version = ">= 1.8"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

# The burl-buildbox IAM user may act in us-east-2 only. The `default`
# profile on this machine is a root login and is never used here.
provider "aws" {
  region  = "us-east-2"
  profile = "burl-buildbox"
}

# The NixOS project's image for var.nixos_release. The same release pins
# the channel the box rebuilds from, so the box moves to a new release
# only when the variable changes.
data "aws_ami" "nixos" {
  owners      = ["427812963091"]
  most_recent = true

  filter {
    name   = "name"
    values = ["nixos/${var.nixos_release}-x86_64-linux"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

data "aws_vpc" "default" {
  default = true
}

# One default subnet per zone. Each gives an instance a public address
# at launch (MapPublicIpOnLaunch, measured 2026-11-07), which box.sh reads.
data "aws_subnets" "builder" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

data "aws_ec2_instance_type" "candidate" {
  for_each      = toset(var.instance_types)
  instance_type = each.value
}

locals {
  # nix sends the box as many jobs as Paul's buildMachines entry says,
  # whatever type the fleet picked, so every candidate must have the same
  # vCPU count. The fleet's precondition holds them to it.
  vcpus = distinct([for t in data.aws_ec2_instance_type.candidate : t.default_vcpus])

  # The idle auto-down's script, put into the box's NixOS configuration.
  idle_script = file("${path.module}/idle.sh")
}

resource "aws_key_pair" "builder" {
  key_name   = "burl-buildbox"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "aws_security_group" "builder" {
  name        = "burl-buildbox"
  description = "SSH to the burl remote builder from one address"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "SSH from the machine that sends builds"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.ssh_cidr]
  }

  # Builds fetch from cache.nixos.org, cachix and arbitrary source URLs.
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "burl-buildbox" }
}

# Everything about the box except its type and zone, which the fleet
# picks per launch.
resource "aws_launch_template" "builder" {
  name                   = "burl-buildbox"
  image_id               = data.aws_ami.nixos.id
  key_name               = aws_key_pair.builder.key_name
  vpc_security_group_ids = [aws_security_group.builder.id]

  block_device_mappings {
    device_name = data.aws_ami.nixos.root_device_name
    ebs {
      volume_type           = "gp3"
      volume_size           = var.root_volume_gb
      delete_on_termination = true
    }
  }

  # A shutdown from inside the box stops it, keeping its disk: the idle
  # auto-down (idle.sh) depends on it. This is EC2's default, stated so it
  # cannot drift.
  instance_initiated_shutdown_behavior = "stop"

  # The NixOS image's amazon-init service reads user data that is not a
  # script as /etc/nixos/configuration.nix and runs `nixos-rebuild switch`
  # at boot.
  user_data = base64encode(templatefile("${path.module}/configuration.nix.tftpl", {
    channel            = "https://releases.nixos.org/nixos/${split(".", var.nixos_release)[0]}.${split(".", var.nixos_release)[1]}/nixos-${var.nixos_release}"
    state_version      = "${split(".", var.nixos_release)[0]}.${split(".", var.nixos_release)[1]}"
    builder_public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
    min_free_bytes     = var.min_free_gb * 1024 * 1024 * 1024
    max_free_bytes     = var.max_free_gb * 1024 * 1024 * 1024
    idle_minutes       = var.idle_minutes
    idle_script        = local.idle_script
  }))

  lifecycle {
    # idle.sh reaches the box inside a Nix '' string, which reads a
    # dollar-brace as its own interpolation and two single quotes as its
    # end (templatefile does not read a value it inserts). idle-spec.sh
    # checks the same.
    precondition {
      condition     = !strcontains(local.idle_script, "$${") && !strcontains(local.idle_script, "''")
      error_message = "nix/buildbox/idle.sh must hold no dollar-brace and no two single quotes in a row: it is embedded in a Nix '' string."
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "burl-buildbox" }
  }

  tags = { Name = "burl-buildbox" }
}

# One on-demand box: the first type in instance_types that has capacity
# in any zone. On-demand is never reclaimed. Spot was, twice in 38
# minutes, mid-check, and Paul chose on-demand (REVIEW 1221,
# 2026-11-07). On-demand capacity can still be short in a zone, so the
# fleet keeps every type and zone to choose from.
#
# An instant fleet launches once and then only records what it launched;
# destroying it terminates the instance.
resource "aws_ec2_fleet" "builder" {
  count = var.running ? 1 : 0

  type                = "instant"
  terminate_instances = true

  launch_template_config {
    launch_template_specification {
      launch_template_id = aws_launch_template.builder.id
      version            = aws_launch_template.builder.latest_version
    }
    dynamic "override" {
      for_each = setproduct(var.instance_types, data.aws_subnets.builder.ids)
      content {
        instance_type = override.value[0]
        subnet_id     = override.value[1]
        # Lower is tried first: the order of instance_types.
        priority = index(var.instance_types, override.value[0])
      }
    }
  }

  target_capacity_specification {
    default_target_capacity_type = "on-demand"
    total_target_capacity        = 1
  }

  # Provider 6.72.0 sends MinTargetCapacity for an on_demand_options
  # block, 0 when unset, as it does for spot (no zero guard in either
  # expand function). CreateFleet takes a minimum only on a single-type or
  # single-AZ fleet, and only 1 or more (both refused live for spot,
  # 2026-11-07). For a one-instance fleet neither setting removes a
  # choice, and a minimum of 1 is the target.
  on_demand_options {
    allocation_strategy  = "prioritized"
    single_instance_type = true
    min_target_capacity  = 1
  }

  lifecycle {
    precondition {
      condition     = length(local.vcpus) == 1
      error_message = "Every instance type must have the same vCPU count, because nix sends the box a fixed number of jobs."
    }
    precondition {
      condition     = alltrue([for v in local.vcpus : v <= var.vcpu_quota])
      error_message = "These instance types have ${join(", ", [for v in local.vcpus : tostring(v)])} vCPUs, above the account's on-demand vCPU quota of ${var.vcpu_quota} (L-1216C47A, var.vcpu_quota). Ask AWS to raise the quota, then set vcpu_quota in terraform.tfvars."
    }
  }

  tags = { Name = "burl-buildbox" }
}

# Alerts only: a budget does not stop anything. Credits are excluded, or
# spend paid from the $500 credit would count as zero and no alert would
# fire until the credit ran out.
resource "aws_budgets_budget" "credit" {
  name              = "burl-buildbox-credit"
  budget_type       = "COST"
  limit_amount      = "500"
  limit_unit        = "USD"
  time_unit         = "ANNUALLY"
  time_period_start = "2026-11-01_00:00"

  cost_types {
    include_credit = false
    include_refund = false
  }

  dynamic "notification" {
    for_each = [50, 80, 100]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [var.budget_email]
    }
  }
}

# One NixOS spot instance in us-east-2, used as a remote nix builder for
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

  # The NixOS image's amazon-init service reads user data that is not a
  # script as /etc/nixos/configuration.nix and runs `nixos-rebuild switch`
  # at boot.
  user_data = base64encode(templatefile("${path.module}/configuration.nix.tftpl", {
    channel            = "https://releases.nixos.org/nixos/${split(".", var.nixos_release)[0]}.${split(".", var.nixos_release)[1]}/nixos-${var.nixos_release}"
    state_version      = "${split(".", var.nixos_release)[0]}.${split(".", var.nixos_release)[1]}"
    builder_public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
    min_free_bytes     = var.min_free_gb * 1024 * 1024 * 1024
    max_free_bytes     = var.max_free_gb * 1024 * 1024 * 1024
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "burl-buildbox" }
  }

  tags = { Name = "burl-buildbox" }
}

# One spot box from whichever (type, zone) pool AWS judges least likely
# to be reclaimed and cheap. A single r6a.2xlarge pool in us-east-2c ran
# out of capacity and reclaimed the box mid-check (2026-11-07); with
# several pools a launch goes to one that has capacity. A box can still
# be reclaimed: a check that then shows "Nix daemon disconnected" is
# unverified and reruns (burl-coordinator's ruling).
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
      }
    }
  }

  target_capacity_specification {
    default_target_capacity_type = "spot"
    total_target_capacity        = 1
  }

  # Provider 6.72.0 sends MinTargetCapacity for any spot_options block, 0
  # when unset (expandSpotOptionsRequest has no zero guard). CreateFleet
  # takes a minimum only on a single-type or single-AZ fleet, and only 1
  # or more (both refused live, 2026-11-07). For a one-instance fleet
  # neither setting removes a choice: the fleet still picks the type and
  # zone across every pool, and a minimum of 1 is the target.
  spot_options {
    allocation_strategy  = "price-capacity-optimized"
    single_instance_type = true
    min_target_capacity  = 1
  }

  lifecycle {
    precondition {
      condition     = length(local.vcpus) == 1
      error_message = "Every instance type must have the same vCPU count, because nix sends the box a fixed number of jobs."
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

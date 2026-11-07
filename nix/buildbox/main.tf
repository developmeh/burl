# One NixOS spot instance in us-east-2, used as a remote nix builder for
# this machine (plan 281, BUILDBOX). `just box up` and `just box down`
# drive it through ./box.sh; run tofu here directly only to read a plan.
#
# The state file is local, in this directory, and gitignored. It is the
# only record of what was created, so apply from the main checkout
# (~/repos/burl), never from a lane worktree that is removed at merge.
# box.sh refuses to apply anywhere else.

terraform {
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

# The root volume is created in this zone and pins the instance to it for
# good. us-east-2a had the lowest c6a.4xlarge spot price on 2026-11-07
# ($0.1944/h against $0.1965 in 2c and $0.2144 in 2b).
data "aws_subnet" "builder" {
  vpc_id            = data.aws_vpc.default.id
  availability_zone = var.availability_zone
  default_for_az    = true
}

data "aws_ec2_instance_type" "builder" {
  instance_type = var.instance_type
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

resource "aws_instance" "builder" {
  ami                    = data.aws_ami.nixos.id
  instance_type          = var.instance_type
  subnet_id              = data.aws_subnet.builder.id
  key_name               = aws_key_pair.builder.key_name
  vpc_security_group_ids = [aws_security_group.builder.id]

  # The address changes at every start. box.sh reads it after `up` and
  # writes it into the `buildbox` SSH alias.
  associate_public_ip_address = true

  # A persistent spot request that stops on interruption is the only spot
  # kind that can also be stopped by hand. The root volume then survives
  # every `box down`, so the store and its cached paths carry over.
  instance_market_options {
    market_type = "spot"
    spot_options {
      spot_instance_type             = "persistent"
      instance_interruption_behavior = "stop"
    }
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_gb
    delete_on_termination = true
  }

  # The NixOS image's amazon-init service reads user data that is not a
  # script as /etc/nixos/configuration.nix and runs `nixos-rebuild switch`
  # on every boot.
  user_data = templatefile("${path.module}/configuration.nix.tftpl", {
    channel            = "https://releases.nixos.org/nixos/${split(".", var.nixos_release)[0]}.${split(".", var.nixos_release)[1]}/nixos-${var.nixos_release}"
    state_version      = "${split(".", var.nixos_release)[0]}.${split(".", var.nixos_release)[1]}"
    builder_public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
    min_free_bytes     = var.min_free_gb * 1024 * 1024 * 1024
    max_free_bytes     = var.max_free_gb * 1024 * 1024 * 1024
  })

  # A newer image must not replace a builder that already holds a warm
  # store. Move to a new image with `tofu apply -replace`.
  #
  # associate_public_ip_address reads back false while the instance is
  # stopped, and a change to it forces replacement. Without this, the
  # first `box up` after a `box down` would destroy the box and its disk
  # (a plan against the stopped box, 2026-11-07).
  lifecycle {
    ignore_changes = [ami, associate_public_ip_address]
  }

  tags = { Name = "burl-buildbox" }
}

resource "aws_ec2_instance_state" "builder" {
  instance_id = aws_instance.builder.id
  state       = var.running ? "running" : "stopped"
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

# The build box's user data: its NixOS configuration, rendered from
# ../configuration.nix.tftpl, and gzipped. A module of its own, with no
# provider, so that ../main.tf and the flake check
# (checks.burl-buildbox-userdata, ../userdata-spec.sh) render it with the
# same code: the check cannot drift from what the launch template sends.
#
# Why gzip (plan 1272): EC2 refuses user data over 16,384 bytes. With
# kwike, the configuration renders to about 25 KB, and the first merge of
# it failed `just box down` partway, at CreateLaunchTemplateVersion
# ("InvalidUserData.Malformed: User data is limited to 16384 bytes").
# A plan does not ask EC2, so nothing caught it. Gzip is undone on the
# box before anything reads it: the NixOS image's ec2-metadata-fetcher.sh
# fetches the user data and runs try_decompress on it (gzip, xz, zstd and
# others, by `file`), and amazon-init reads it after that. The check runs
# that same try_decompress, taken from the pinned nixpkgs at build time.
#
# Whether EC2 counts the bytes before or after base64 is not known, so
# the limit is on what is sent, base64 of the gzip, with 2 KB to spare
# under 16,384 (burl-coordinator).

terraform {
  required_version = ">= 1.8"
}

variable "nixos_release" {
  type = string
}
variable "builder_public_key" {
  type = string
}
# The laptop's kwike client certificate, as text. Its certificate alone:
# the user data is readable by anyone who can describe the instance.
variable "client_cert" {
  type = string
}
variable "min_free_gb" {
  type = number
}
variable "max_free_gb" {
  type = number
}
variable "idle_minutes" {
  type = number
}
variable "kwike_port" {
  type = number
}
# Bytes the rendered configuration may not pass once gzipped and base64'd.
variable "max_bytes" {
  type    = number
  default = 14336
}
# Text appended to the configuration as a Nix comment. Only the flake
# check sets it, to push the user data past max_bytes with bytes that do
# not compress and show the limit refuses it; ../main.tf never does.
variable "padding" {
  type    = string
  default = ""
}

locals {
  release = split(".", var.nixos_release)

  idle_script  = file("${path.module}/../idle.sh")
  kwike_nix    = file("${path.module}/../kwike.nix")
  # burl-boxd, which posts the box's buildbox.stat and runs its idle
  # auto-down (plan 1352, S4c), named by its store path: the box fetches
  # it from the binary cache rather than carrying it here. `just
  # boxd-path` writes the file, and checks.burl-buildbox-boxd-path holds
  # it to the flake's burl-route.
  boxd_path = trimspace(file("${path.module}/../boxd-path"))
  kwike_config = file("${path.module}/../kwike.yaml")
  kwike_cert   = trimspace(var.client_cert)
  # Whether the certificate is one, alone. The precondition below reads
  # this, never the text: tofu prints the values a failed condition
  # names, and the text named there was the private key it found.
  cert_alone = startswith(local.kwike_cert, "-----BEGIN CERTIFICATE-----") && !strcontains(local.kwike_cert, "PRIVATE KEY")
  embedded   = { "idle.sh" = local.idle_script, "kwike.yaml" = local.kwike_config, "kwike.nix" = local.kwike_nix }

  # kwike on the box: the revision burl's flake.lock pins, so the box runs
  # the kwike the flake was checked with. The box does not evaluate burl's
  # flake (amazon-init rebuilds a plain configuration.nix), so the pin is
  # read here and written into the configuration.
  kwike_lock = jsondecode(file("${path.module}/../../../flake.lock")).nodes["kwik-e-mart"].locked

  rendered = join("", [
    templatefile("${path.module}/../configuration.nix.tftpl", {
      channel            = "https://releases.nixos.org/nixos/${local.release[0]}.${local.release[1]}/nixos-${var.nixos_release}"
      state_version      = "${local.release[0]}.${local.release[1]}"
      builder_public_key = trimspace(var.builder_public_key)
      min_free_bytes     = var.min_free_gb * 1024 * 1024 * 1024
      max_free_bytes     = var.max_free_gb * 1024 * 1024 * 1024
      idle_minutes       = var.idle_minutes
      idle_script        = local.idle_script
      kwike_nix          = local.kwike_nix
      kwike_url          = local.kwike_lock.url
      kwike_rev          = local.kwike_lock.rev
      kwike_port         = var.kwike_port
      client_cert        = local.kwike_cert
      boxd_path          = local.boxd_path
      kwike_config       = local.kwike_config
    }),
    var.padding == "" ? "" : "\n# ${var.padding}\n",
  ])
  user_data = base64gzip(local.rendered)
}

# The configuration as rendered, before gzip: the flake check compares the
# box's decompressed copy with it. Sensitive, so tofu does not print it:
# a certificate file holding a key would otherwise show the key in the
# plan, before the precondition below refuses it.
output "rendered" {
  value     = local.rendered
  sensitive = true
}

# What the launch template sends.
output "user_data" {
  value = local.user_data

  # idle.sh, kwike.yaml and kwike.nix all reach the box inside a Nix ''
  # string, which reads a dollar-brace as its own interpolation and two
  # single quotes as its end (templatefile does not read a value it
  # inserts). idle-spec.sh checks the same. stat.sh no longer goes to the
  # box: burl-boxd stat posts its object (S4c).
  precondition {
    condition     = alltrue([for s in values(local.embedded) : !strcontains(s, "$${") && !strcontains(s, "''")])
    error_message = "nix/buildbox/idle.sh, kwike.yaml and kwike.nix must hold no dollar-brace and no two single quotes in a row: each is embedded in a Nix '' string."
  }
  # A key in the user data would let anyone who can describe the instance
  # be the laptop.
  precondition {
    condition     = local.cert_alone
    error_message = "The kwike client certificate must be the laptop's certificate alone, with no private key in it."
  }
  precondition {
    condition     = local.kwike_lock.type == "git" && can(regex("^[0-9a-f]{40}$", local.kwike_lock.rev))
    error_message = "flake.lock's kwik-e-mart input must be a git input locked to a revision."
  }
  precondition {
    condition     = length(local.user_data) <= var.max_bytes
    error_message = "The box's user data is ${length(local.user_data)} bytes gzipped and base64'd (${length(local.rendered)} rendered), over the ${var.max_bytes} allowed: EC2 refuses user data over 16384 bytes, and the rest is margin. Move something out of configuration.nix.tftpl, or out of the files it embeds."
  }
}

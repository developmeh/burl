# A root for checks.burl-buildbox-userdata (../../userdata-spec.sh): the
# same ../ module ../../main.tf calls, with fixture values in place of the
# live box's, and no provider, so it renders offline in a nix build.

variable "client_cert_file" {
  type = string
}
variable "padding" {
  type    = string
  default = ""
}

module "userdata" {
  source             = "../"
  nixos_release      = "26.05.13297.fa1373130d5a"
  builder_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFixtureFixtureFixtureFixtureFixtureFixtureFi burl-buildbox-check"
  client_cert        = file(var.client_cert_file)
  min_free_gb        = 30
  max_free_gb        = 60
  idle_minutes       = 30
  kwike_port         = 18472
  padding            = var.padding
}

output "rendered" {
  value     = module.userdata.rendered
  sensitive = true
}
output "user_data" {
  value = module.userdata.user_data
}

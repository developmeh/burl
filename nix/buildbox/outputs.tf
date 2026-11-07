# null while the box is down, and when a fleet launched nothing.
output "instance_id" {
  value = one(flatten([for f in aws_ec2_fleet.builder : f.fleet_instance_set[*].instance_ids]))
}

output "instance_type" {
  value = one(flatten([for f in aws_ec2_fleet.builder : f.fleet_instance_set[*].instance_type]))
}

output "ami" {
  value = "${data.aws_ami.nixos.name} (${data.aws_ami.nixos.id})"
}

output "vcpus" {
  value = one(local.vcpus)
}

output "fleet_id" {
  value = one(aws_ec2_fleet.builder[*].id)
}

# null while the box is down.
output "instance_id" {
  value = one(aws_instance.builder[*].id)
}

output "ami" {
  value = "${data.aws_ami.nixos.name} (${data.aws_ami.nixos.id})"
}

output "vcpus" {
  value = data.aws_ec2_instance_type.builder.default_vcpus
}

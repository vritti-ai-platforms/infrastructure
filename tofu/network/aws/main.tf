# AWS network layer: default VPC/subnet, Elastic IPs per hosted VM, and the security groups (security.tf).

# The default VPC + its default subnet in one AZ — mirrors Excloud's single "DEFAULT" subnet. Public
# subnet: instances reach the internet through the VPC's internet gateway once their EIP is attached.
data "aws_vpc" "default" {
  default = true
}

data "aws_subnet" "default" {
  vpc_id            = data.aws_vpc.default.id
  availability_zone = var.availability_zone
  default_for_az    = true
}

# No EC2 key pair: VMs launch with no SSH key. Every admin device's key comes from Infisical
# TF_VAR_ADMIN_SSH_KEYS, written to authorized_keys by the SSM push in modules/aws-vm.

# Elastic IPs — one per VM this provider hosts (var.vms). The VM roots (cloud/aws, apw1/aws, dev1/aws, …)
# only READ their allocation id via remote state, so destroying a VM never releases its IP. Adding a VM =
# add its name to var.vms; removing one (after its DNS moved) RELEASES the IP. No prevent_destroy: a release
# shows as an explicit destroy in the plan.
resource "aws_eip" "vm" {
  for_each = toset(var.vms)

  domain = "vpc"
  tags   = { Name = "vritti-${each.key}" }
}

# Pre-for_each addresses → keyed instances (no new IPs).
moved {
  from = aws_eip.cloud
  to   = aws_eip.vm["cloud"]
}
moved {
  from = aws_eip.apw1
  to   = aws_eip.vm["apw1"]
}


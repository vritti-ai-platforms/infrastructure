# Consumed via terraform_remote_state by the AWS VM roots (eip_allocation_ids, SG ids, subnet) and by
# network/cloudflare (ips). Keyed by VM name — same shape as network/excloud, so DNS can pick either provider.

output "ips" {
  description = "VM name => Elastic IP address"
  value       = { for name, eip in aws_eip.vm : name => eip.public_ip }
}

output "eip_allocation_ids" {
  description = "VM name => Elastic IP allocation id"
  value       = { for name, eip in aws_eip.vm : name => eip.allocation_id }
}

output "cloud_sg_id" {
  description = "Security group id for the cloud VM (Cloudflare-locked 80/443)"
  value       = aws_security_group.cloud.id
}

output "core_sg_id" {
  description = "Shared security group id for all agent-hosted core VMs (apw1, apw2, …)"
  value       = aws_security_group.core.id
}

output "subnet_id" {
  description = "Default subnet the VMs launch in"
  value       = data.aws_subnet.default.id
}

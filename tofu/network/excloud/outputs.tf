# Consumed via terraform_remote_state by the Excloud VM roots (ip_ids, core_sg_id) and by network/cloudflare
# (ips). Keyed by VM name — same shape as network/aws, so DNS can pick either provider per VM.

output "ips" {
  description = "VM name => reserved public IPv4 address"
  value       = { for name, ip in excloud_public_ipv4.vm : name => ip.ip }
}

output "ip_ids" {
  description = "VM name => reserved IP reservation id (for excloud_compute_instance.public_ipv4_reservation_id)"
  value       = { for name, ip in excloud_public_ipv4.vm : name => tonumber(ip.id) }
}

output "core_sg_id" {
  description = "Shared security group id for all agent-hosted core VMs (apw1, dev1, …)"
  value       = tonumber(excloud_security_group.core.id)
}

# Tunnel + Access tokens. The VM IP outputs moved to network/excloud with the IPs themselves.
# (apw1_tunnel_token is declared next to its tunnel in zerotrust-apw1.tf.)

# Tunnels from zerotrust.tf: vm1 (cloud VM: admin, clouddb — plus dblab, git.dev until dev1 exists) and dev1.
# apw1's tunnel lives in zerotrust-apw1.tf.
output "vm1_tunnel_token" {
  description = "Token cloudflared uses to run the VM1 tunnel (Ansible injects this on the VM)"
  value       = cloudflare_zero_trust_tunnel_cloudflared.vm["vm1"].tunnel_token
  sensitive   = true
}

# Only once dev1 is in local.vm_provider (null before). Read by `just ansi-core-apw1-tunnel start dev1`.
output "dev1_tunnel_token" {
  description = "Token cloudflared uses to run the dev1 tunnel (dblab., git.dev)"
  value       = try(cloudflare_zero_trust_tunnel_cloudflared.vm["dev1"].tunnel_token, null)
  sensitive   = true
}

# Access service token for headless clients hitting admin.vrittiai.com (scripts, Postman, CI).
# Fetch after apply:  tofu output -raw admin_service_token_client_id / _secret
output "admin_service_token_client_id" {
  description = "CF-Access-Client-Id header value for admin. programmatic access"
  value       = cloudflare_zero_trust_access_service_token.admin.client_id
  sensitive   = true
}

output "admin_service_token_client_secret" {
  description = "CF-Access-Client-Secret header value (only retrievable at/near creation)"
  value       = cloudflare_zero_trust_access_service_token.admin.client_secret
  sensitive   = true
}

# ── Active provider per role — THE record of where each VM is live (one provider at a time). ─────────────
# Written by every apply from local.vm_provider (dns.tf). The justfile's Ansible recipes read these to target
# a role's ACTIVE VM with no provider argument; `just move <role> <provider>` is the only thing that flips them.
output "vm_provider" {
  description = "role => provider it is ACTIVE on (DNS points there)"
  value       = local.vm_provider
}

output "vm_ip" {
  description = "role => public IP of its ACTIVE VM"
  value       = local.vm_ip
}

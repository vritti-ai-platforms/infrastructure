output "cloud_public_ipv4" {
  description = "cloud VM public IP (the Elastic IP from network/aws) — Ansible reads it from network/aws via `just ansi-cloud aws <action>`"
  value       = data.terraform_remote_state.network.outputs.ips["cloud"]
}

output "cloud_instance_id" {
  value = module.vm.instance_id
}

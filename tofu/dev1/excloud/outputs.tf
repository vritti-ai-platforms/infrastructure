output "dev1_public_ipv4" {
  description = "dev1 public IP"
  value       = data.terraform_remote_state.network.outputs.ips["dev1"]
}

output "dev1_instance_id" {
  value = module.vm.instance_id
}

output "apw1_public_ipv4" {
  description = "apw1 VM public IP (the Elastic IP from network/aws) — the apw1 env's TARGET_IP at cutover"
  value       = data.terraform_remote_state.network.outputs.ips["apw1"]
}

output "apw1_instance_id" {
  value = module.vm.instance_id
}

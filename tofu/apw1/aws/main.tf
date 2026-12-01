# apw1 — the prod agent-managed core VM on AWS. The agent materializes the whole core stack (postgres,
# redis, nats, core-server, microservices, nginx, acme-dns, gitea) from cloud's signed desired-state.
# Thin root — instance logic lives in ../../modules/aws-vm. Adding apw2 = copy this folder, rename.
module "vm" {
  source            = "../../modules/aws-vm"
  name              = "apw1"
  instance_type     = "t3a.medium" # 2 vCPU / 4 GB, AMD x86 (images are amd64-only)
  root_gib          = 40
  subnet_id         = data.terraform_remote_state.network.outputs.subnet_id
  sg_ids            = [data.terraform_remote_state.network.outputs.core_sg_id]
  admin_ssh_keys    = var.ADMIN_SSH_KEYS
  eip_allocation_id = data.terraform_remote_state.network.outputs.eip_allocation_ids["apw1"]

  # Guards against a console/API "Terminate" click only — tofu itself switches it off before destroying, so
  # it does NOT stop a `tofu destroy`/replace (for that, a prevent_destroy lifecycle once apw1 holds prod data).
  termination_protection = true
}

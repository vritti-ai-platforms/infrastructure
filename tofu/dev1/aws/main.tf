# dev1 — the DEV agent-managed core VM on AWS: the dev vritti-core deployment (the agent materializes its
# stack from cloud's signed desired-state, like apw1) + DbLab thin clones of prod's DB (Ansible: core play
# with ENABLE_DBLAB). NOT applied yet — add "dev1" to network/aws var.vms first (its Elastic IP), then apply.
# Thin root — instance logic lives in ../../modules/aws-vm.
module "vm" {
  source            = "../../modules/aws-vm"
  name              = "dev1"
  instance_type     = "t3a.small" # 2 vCPU / 2 GB, AMD x86 — dev core + DbLab; bump to t3a.medium (4 GB) if clones need it
  root_gib          = 25          # stack + Docker images + DbLab's ZFS pool file (8 GB cap, core.yml); grows in place, never shrinks
  subnet_id         = data.terraform_remote_state.network.outputs.subnet_id
  sg_ids            = [data.terraform_remote_state.network.outputs.core_sg_id]
  admin_ssh_keys    = var.ADMIN_SSH_KEYS
  eip_allocation_id = data.terraform_remote_state.network.outputs.eip_allocation_ids["dev1"]

  # Dev: no termination protection (rebuild freely).
}

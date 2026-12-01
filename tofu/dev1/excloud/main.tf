# dev1 — the DEV agent-managed core VM on Excloud (dev core + DbLab). NOT applied — dev1 runs on AWS;
# this root exists so it can move here: add "dev1" to network/excloud var.vms, apply this, flip DNS.
# An agent-managed core deployment VM. Thin root: all instance/SG logic lives in the shared
# ../../modules/excloud-core-vm module; this root only owns dev1's Excloud state (key dev1/excloud/) and wires its
# reserved IP. 
module "vm" {
  source            = "../../modules/excloud-core-vm"
  name              = "dev1"
  ip_reservation_id = data.terraform_remote_state.network.outputs.ip_ids["dev1"]
  sg_id             = data.terraform_remote_state.network.outputs.core_sg_id
  ssh_pubkey        = var.SSH_PUBLIC_KEY
  root_gib          = 60 # stack + DbLab ZFS pool file
}

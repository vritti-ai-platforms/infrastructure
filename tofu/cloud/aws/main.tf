# cloud — the control-plane VM on AWS (nginx + cloud-web SPA + cloud-server + postgres/redis/nats +
# cloudflared). Cloud stack ONLY: the dev core and DbLab move to their own dev VM later, which is why a
# 2 GB t3a.small is enough. Thin root — instance logic lives in ../../modules/aws-vm.
module "vm" {
  source            = "../../modules/aws-vm"
  name              = "cloud"
  instance_type     = "t3a.small" # 2 vCPU / 2 GB, AMD x86 (images are amd64-only)
  root_gib          = 30
  subnet_id         = data.terraform_remote_state.network.outputs.subnet_id
  sg_ids            = [data.terraform_remote_state.network.outputs.cloud_sg_id]
  admin_ssh_keys    = var.ADMIN_SSH_KEYS
  eip_allocation_id = data.terraform_remote_state.network.outputs.eip_allocation_ids["cloud"]
}

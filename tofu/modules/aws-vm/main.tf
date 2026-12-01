# Latest Canonical Ubuntu 24.04 (noble) amd64 AMI, looked up by name (ids change as images are rebuilt).
# 099720109477 is Canonical's official AWS account.
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_instance" "this" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_id
  vpc_security_group_ids = var.sg_ids
  key_name               = var.key_name

  # No auto-assigned public IP: the Elastic IP below is the VM's only public address (an auto IP would
  # be a second billed IPv4 until the EIP replaced it).
  associate_public_ip_address = false

  disable_api_termination = var.termination_protection


  credit_specification {
    cpu_credits = var.cpu_credits
  }

  # IMDSv2 only, hop limit 1 — containers on the docker bridge can't reach instance metadata. The host's
  # SSM agent uses IMDSv2 to register via DHMC (no IAM role on the instance).
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_gib
    encrypted             = true
    delete_on_termination = true
    tags                  = { Name = "vritti-${var.name}-root" }
  }

  tags = { Name = "vritti-${var.name}" }

  lifecycle {
    # Never let these force a VM rebuild — the VM is replaced only deliberately:
    #   ami                          a newer Ubuntu image appears
    #   associate_public_ip_address  launch-time only: false at launch, but AWS reads it back as true once the
    #                                Elastic IP is attached — without this every plan would replace the VM
    ignore_changes = [ami, associate_public_ip_address]
  }
}

resource "aws_eip_association" "this" {
  instance_id   = aws_instance.this.id
  allocation_id = var.eip_allocation_id
}

# Admin SSH keys: Infisical TF_VAR_ADMIN_SSH_KEYS (`<device-name> <public-key>` per line) is parsed into a
# name => key map and written through SSM Run Command as the WHOLE ~ubuntu/.ssh/authorized_keys — no SSH
# needed. Exact set: adding a line grants that device, deleting it revokes it. Each key's comment is replaced
# by its device name, so `ssh-keygen -lf authorized_keys` on the VM shows who is who. The file travels
# base64-encoded (nothing in it can be read as shell) and is swapped in atomically.
#
# Re-runs whenever the list changes. REQUIRES Systems Manager "Default Host Management Configuration" (DHMC)
# in the region (one-time, console): the SSM agent registers over IMDSv2 with NO instance profile, so tofu
# needs no IAM permissions. If an instance isn't registered yet, State Manager applies this once it is.
locals {
  admin_ssh_lines = [
    for l in split("\n", var.admin_ssh_keys) : split(" ", replace(trimspace(l), "/\\s+/", " "))
    if trimspace(l) != "" && !startswith(trimspace(l), "#")
  ]
  # device-name => "type base64 device-name" (duplicate names fail the plan — intended).
  admin_ssh_keys = { for p in local.admin_ssh_lines : p[0] => "${p[1]} ${p[2]} ${p[0]}" }
}

resource "aws_ssm_association" "admin_ssh_keys" {
  count = length(local.admin_ssh_keys) == 0 ? 0 : 1

  name             = "AWS-RunShellScript"
  association_name = "vritti-${var.name}-admin-ssh-keys"

  targets {
    key    = "InstanceIds"
    values = [aws_instance.this.id]
  }

  parameters = {
    commands = <<-EOT
      set -eu
      dir=/home/ubuntu/.ssh
      install -d -m 700 -o ubuntu -g ubuntu "$dir"
      tmp="$(mktemp "$dir/.authorized_keys.XXXXXX")"
      echo '${base64encode(join("\n", [for name in sort(keys(local.admin_ssh_keys)) : local.admin_ssh_keys[name]]))}' | base64 -d > "$tmp"
      printf '\n' >> "$tmp"
      chown ubuntu:ubuntu "$tmp"
      chmod 600 "$tmp"
      mv -f "$tmp" "$dir/authorized_keys"
      echo "authorized_keys = ${join(", ", sort(keys(local.admin_ssh_keys)))}"
    EOT
  }
}

# Security groups — the only inbound the AWS VMs accept. Same rules as the Excloud SGs:
#
#   vritti-cloud — the cloud control-plane VM. cloud./api. are Cloudflare-proxied, so 80/443 accept ONLY
#                  Cloudflare's edge ranges (direct-to-origin is dropped). Zero-Trust surfaces (admin/
#                  dblab/clouddb) need no inbound: cloudflared dials out. SSH from the admin IP.
#   vritti-core  — every agent-hosted core VM (apw1, apw2, …). Direct-served (agent nginx + Let's
#                  Encrypt): 80/443 + git-SSH 2222 + acme-dns 53 open to the world. SSH from the admin IP.
#
# Unlike Excloud, an aws_security_group created by tofu has NO egress rule by default — each SG gets an
# explicit allow-all egress (apt, docker pulls from GHCR, R2, Infisical, cloud API, Let's Encrypt).

# ---------------------------------------------------------------- vritti-cloud
resource "aws_security_group" "cloud" {
  name        = "vritti-cloud"
  description = "cloud VM: SSH from admin IP; HTTP/HTTPS from Cloudflare only"
  vpc_id      = data.aws_vpc.default.id
  tags        = { Name = "vritti-cloud" }
}

resource "aws_vpc_security_group_ingress_rule" "cloud_ssh" {
  security_group_id = aws_security_group.cloud.id
  description       = "SSH from admin IP"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.ssh_allowed_cidr
}

resource "aws_vpc_security_group_ingress_rule" "cloud_http_cf" {
  for_each          = toset(var.cloudflare_ipv4_cidrs)
  security_group_id = aws_security_group.cloud.id
  description       = "HTTP from Cloudflare"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_ingress_rule" "cloud_https_cf" {
  for_each          = toset(var.cloudflare_ipv4_cidrs)
  security_group_id = aws_security_group.cloud.id
  description       = "HTTPS from Cloudflare"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_egress_rule" "cloud_all" {
  security_group_id = aws_security_group.cloud.id
  description       = "All outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ----------------------------------------------------------------- vritti-core
resource "aws_security_group" "core" {
  name        = "vritti-core"
  description = "core VMs: SSH from admin IP; HTTP/HTTPS + git-SSH + acme-dns open to the world"
  vpc_id      = data.aws_vpc.default.id
  tags        = { Name = "vritti-core" }
}

resource "aws_vpc_security_group_ingress_rule" "core_ssh" {
  security_group_id = aws_security_group.core.id
  description       = "SSH from admin IP"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.ssh_allowed_cidr
}

# label -> { protocol, port, description } for the world-open core ports. AWS rule descriptions allow ONLY
# a-zA-Z0-9. _-:/()#,@[]+=&;{}!$* (no apostrophes, >, em dashes or ellipses).
locals {
  core_public_ports = {
    http    = { protocol = "tcp", port = 80, description = "HTTP public (Lets Encrypt HTTP-01 + http to https redirect)" }
    https   = { protocol = "tcp", port = 443, description = "HTTPS public (core + per-tenant subdomains)" }
    git_ssh = { protocol = "tcp", port = 2222, description = "Git SSH (Gitea add-on) - clones over ssh://git@host:2222" }
    dns_udp = { protocol = "udp", port = 53, description = "acme-dns DNS-01 (UDP) - Lets Encrypt resolves the wildcard challenge here" }
    dns_tcp = { protocol = "tcp", port = 53, description = "acme-dns DNS-01 (TCP fallback)" }
  }
}

resource "aws_vpc_security_group_ingress_rule" "core_public" {
  for_each          = local.core_public_ports
  security_group_id = aws_security_group.core.id
  description       = each.value.description
  ip_protocol       = each.value.protocol
  from_port         = each.value.port
  to_port           = each.value.port
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "core_all" {
  security_group_id = aws_security_group.core.id
  description       = "All outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# Reserved public IPs — one per VM this provider hosts (var.vms). The VM roots (cloud/excloud, apw1/excloud,
# dev1/excloud, …) only READ their reservation id via remote state, so destroying a VM never releases its IP;
# network/cloudflare reads the addresses to point DNS at whichever provider each VM runs on.
#
# Adding a VM here = add its name to var.vms. Moving a VM off Excloud = remove it from var.vms AFTER DNS has
# moved — that RELEASES its IP (a later move back just gets a new IP + a DNS change). No prevent_destroy: a
# release shows as an explicit destroy in the plan, which is the review point.
resource "excloud_public_ipv4" "vm" {
  for_each = toset(var.vms)

  zone_id = var.zone_id
  name    = "vritti-${each.key}"
}

# Pre-for_each addresses → keyed instances (no recreate of the live IPs).
moved {
  from = excloud_public_ipv4.cloud
  to   = excloud_public_ipv4.vm["cloud"]
}
moved {
  from = excloud_public_ipv4.apw1
  to   = excloud_public_ipv4.vm["apw1"]
}

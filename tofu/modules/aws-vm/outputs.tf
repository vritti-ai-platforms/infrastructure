output "instance_id" {
  description = "EC2 instance id"
  value       = aws_instance.this.id
}

output "admin_ssh_key_names" {
  description = "Devices whose keys are pushed to this VM (empty = no push)"
  value       = sort(keys(local.admin_ssh_keys))
}

output "ami_id" {
  description = "AMI the instance was launched from"
  value       = aws_instance.this.ami
}

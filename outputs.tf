output "vm_name" {
  description = "Name of the deployed VM"
  value       = proxmox_virtual_environment_vm.ubuntu.name
}

output "vm_id" {
  description = "ID of the deployed VM"
  value       = proxmox_virtual_environment_vm.ubuntu.vm_id
}

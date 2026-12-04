output "vm_summary" {
  description = "Deployed VMs and their addresses (via QEMU guest agent)"
  value = {
    for name, vm in proxmox_virtual_environment_vm.fleet :
    name => {
      vm_id          = vm.vm_id
      ipv4_addresses = vm.ipv4_addresses
      mac_address    = try(vm.mac_addresses[0], "n/a")
    }
  }
}

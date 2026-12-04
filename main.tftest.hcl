variables {
  proxmox_endpoint = "https://172.16.41.132:8006/"
  proxmox_node     = "pve"
  template_id      = 9000
}

run "validate_dev_configuration" {
  command = plan

  variables {
    vm_id   = 101
    vm_name = "ubuntu-dev"
  }

  assert {
    condition     = var.vm_id == 101
    error_message = "Development VM ID must be 101."
  }

  assert {
    condition     = var.vm_name == "ubuntu-dev"
    error_message = "Development VM name is incorrect."
  }

  assert {
    condition     = proxmox_virtual_environment_vm.ubuntu.memory[0].dedicated >= 1024
    error_message = "VM memory must be at least 1024 MiB."
  }

  assert {
    condition     = proxmox_virtual_environment_vm.ubuntu.agent[0].enabled == true
    error_message = "QEMU Guest Agent must be enabled."
  }
}

run "validate_staging_configuration" {
  command = plan

  variables {
    vm_id   = 102
    vm_name = "ubuntu-staging"
  }

  assert {
    condition     = var.vm_id == 102
    error_message = "Staging VM ID must be 102."
  }

  assert {
    condition     = var.vm_name == "ubuntu-staging"
    error_message = "Staging VM name must be ubuntu-staging."
  }
}

terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.122"
    }
  }
}

provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = true # lab self-signed cert; remove in production
}

resource "proxmox_virtual_environment_vm" "fleet" {
  for_each = var.vms

  name        = each.key
  description = "Managed by OpenTofu - role: ${each.value.role}"
  node_name   = var.proxmox_node
  vm_id       = each.value.vm_id
  tags        = concat(each.value.tags, [terraform.workspace])

  clone {
    vm_id = var.template_id
    full  = true
  }

  agent {
    enabled = true
  }

  cpu {
    cores = each.value.cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
  }

  network_device {
    bridge  = each.value.bridge
    model   = "virtio"
    vlan_id = each.value.vlan_id
  }

  initialization {
    ip_config {
      ipv4 {
        address = each.value.ip
        gateway = each.value.ip == "dhcp" ? null : each.value.gateway
      }
    }

    dns {
      servers = ["8.8.8.8", "1.1.1.1"]
    }

    user_account {
      username = var.vm_username
      keys     = [trimspace(file(pathexpand(var.ssh_public_key_path)))]
      password = var.vm_password
    }
  }

  started = true
}

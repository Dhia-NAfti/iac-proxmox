variable "proxmox_endpoint" {
  type        = string
  description = "The Proxmox VE API endpoint URL"
}

variable "proxmox_node" {
  type        = string
  description = "The Proxmox node name where the VMs will be created"
}

variable "template_id" {
  type        = number
  default     = 9000
  description = "The ID of the template to clone"
}

variable "vm_username" {
  type        = string
  default     = "ubuntu"
  description = "Default user created by cloud-init"
}

variable "ssh_public_key_path" {
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
  description = "Path to the SSH public key injected via cloud-init"
}

variable "vm_password" {
  type        = string
  sensitive   = true
  default     = null
  description = "Optional console password. Never commit it; use TF_VAR_vm_password"
}

variable "vms" {
  description = "Map of VMs to deploy (key = VM name)"
  type = map(object({
    vm_id   = number
    cores   = number
    memory  = number # MiB
    bridge  = string # vmbr0 = external, vmbr1 = internal NAT
    ip      = string # "dhcp" or "10.10.10.11/24"
    gateway = optional(string, "10.10.10.1")
    vlan_id = optional(number)
    tags    = list(string)
    role    = string
  }))
}

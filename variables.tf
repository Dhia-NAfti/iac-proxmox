variable "proxmox_endpoint" {
  type        = string
  description = "The Proxmox VE API endpoint URL"
}

variable "proxmox_node" {
  type        = string
  description = "The Proxmox node name where the VM will be created"
}

variable "template_id" {
  type        = number
  default     = 9000
  description = "The ID of the template to clone"
}

variable "vm_id" {
  type        = number
  description = "The ID of the target VM to create"
}

variable "vm_name" {
  type        = string
  description = "The name of the target VM"
}

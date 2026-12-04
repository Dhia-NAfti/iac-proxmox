# Automated Proxmox VE Infrastructure with OpenTofu (IaC Lab)

A beginner-friendly Infrastructure as Code (IaC) lab for provisioning,
updating, testing, and managing Ubuntu virtual machines on **Proxmox
VE**. In this setup, Proxmox VE runs as a nested virtual machine inside
**VMware Workstation Pro 17**, while **OpenTofu** manages guest VMs
through the Proxmox API.

> **Lab scope:** This README documents the environment and commands
> described in this project. Replace example addresses, interface names,
> UUIDs, VM IDs, and secrets with values from your own installation. The
> examples are intended for a lab, not a hardened production deployment.

## Table of contents

-   [Architecture overview](#architecture-overview)
-   [Project structure](#project-structure)
-   [Prerequisites](#prerequisites)
-   [Phase 1: Prepare the Ubuntu host and Proxmox
    networking](#phase-1-prepare-the-ubuntu-host-and-proxmox-networking)
-   [Phase 2: Create the Ubuntu Cloud-Init
    template](#phase-2-create-the-ubuntu-cloud-init-template)
-   [Phase 3: Install OpenTofu and configure Proxmox API
    access](#phase-3-install-opentofu-and-configure-proxmox-api-access)
-   [Phase 4: Configure and deploy the development
    VM](#phase-4-configure-and-deploy-the-development-vm)
-   [Phase 5: Manage environments with
    workspaces](#phase-5-manage-environments-with-workspaces)
-   [Phase 6: Test the infrastructure
    configuration](#phase-6-test-the-infrastructure-configuration)
-   [Phase 7: Run an AWS CDK synthesis lab
    locally](#phase-7-run-an-aws-cdk-synthesis-lab-locally)
-   [Troubleshooting and
    verification](#troubleshooting-and-verification)
-   [Security practices](#security-practices)
-   [Final verification and Git
    commit](#final-verification-and-git-commit)

## Architecture overview

``` text
[ Ubuntu Linux Workstation ]
  ├── OpenTofu CLI (infrastructure management and testing)
  ├── Git (version control)
  ├── Node.js and AWS CDK (local synthesis exercise)
  └── VMware Workstation Pro 17
        └── Proxmox VE Server (172.16.41.132:8006)
              ├── vmbr0: external bridge (172.16.41.132/24)
              ├── vmbr1: internal NAT bridge (10.10.10.1/24)
              ├── VM 9000: ubuntu-2004-template (Cloud-Init + QEMU Guest Agent)
              ├── VM 101: ubuntu-dev (default workspace)
              └── VM 102: ubuntu-staging (staging workspace)
```

The IP addresses and VM IDs above are examples from this lab. Confirm
the actual values in your Proxmox environment before running commands.

## Project structure

``` text
iac-proxmox/
├── main.tf                         # Multi-VM OpenTofu resource using for_each
├── variables.tf                    # Input variables and VM fleet definition
├── outputs.tf                      # VM IDs, IP addresses, and MAC addresses
├── main.tftest.hcl                 # OpenTofu plan-based tests
├── .gitignore                      # Excludes secrets and local state files
├── dev/
│   └── terraform.tfvars.example    # Safe example variables for development
├── staging/
│   └── terraform.tfvars.example    # Safe example variables for staging
└── README.md                       # Project documentation
```

The real `terraform.tfvars` files should be created locally from the
examples and should not be committed if they contain
environment-specific or sensitive values.

## Prerequisites

-   Ubuntu Linux workstation with `sudo` access.
-   VMware Workstation Pro 17.
-   Proxmox VE installed as a VMware virtual machine with nested
    virtualization enabled where required.
-   Ubuntu Server ISO for the template VM.
-   Network access from the workstation to the Proxmox management
    endpoint.
-   Git and OpenTofu installed on the workstation.
-   A Proxmox account/API token with permissions sufficient for the
    resources managed by this configuration.

## Phase 1: Prepare the Ubuntu host and Proxmox networking

### 1.1 Automatically mount secondary storage on the Ubuntu host

If VMware virtual machines are stored on a secondary NTFS partition,
create a mount point:

``` bash
sudo mkdir -p /mnt/vmware-disk
```

Find the partition UUID and filesystem type:

``` bash
lsblk -f
sudo blkid
```

Add an entry to `/etc/fstab`, replacing `<YOUR_PARTITION_UUID>` with the
actual UUID:

``` fstab
UUID=<YOUR_PARTITION_UUID> /mnt/vmware-disk ntfs-3g defaults,uid=1000,gid=1000,nofail 0 0
```

Test the entry:

``` bash
sudo mount -a
findmnt /mnt/vmware-disk
```

**Important:** Confirm the correct filesystem driver and mount options
for your distribution. Do not copy the example UUID. Back up
`/etc/fstab` before editing it.

### 1.2 Configure Proxmox bridges and nested NAT

In this lab, `vmbr0` connects Proxmox to the VMware network. `vmbr1` is
an internal bridge for guest VMs. The internal bridge uses NAT through
`vmbr0` so guests can reach external networks when the upstream VMware
NAT does not handle nested guest MAC addresses as expected.

Example `/etc/network/interfaces` configuration on the Proxmox server:

``` text
auto lo
iface lo inet loopback

iface ens33 inet manual

auto vmbr0
iface vmbr0 inet static
        address 172.16.41.132/24
        gateway 172.16.41.2
        bridge-ports ens33
        bridge-stp off
        bridge-fd 0

auto vmbr1
iface vmbr1 inet static
        address 10.10.10.1/24
        bridge-ports none
        bridge-stp off
        bridge-fd 0
        post-up   echo 1 > /proc/sys/net/ipv4/ip_forward
        post-up   iptables -t nat -A POSTROUTING -s 10.10.10.0/24 -o vmbr0 -j MASQUERADE
        post-down iptables -t nat -D POSTROUTING -s 10.10.10.0/24 -o vmbr0 -j MASQUERADE
```

Before applying this configuration:

1.  Confirm the physical interface name with `ip link`.
2.  Confirm the management IP, subnet, and gateway for your VMware
    network.
3.  Back up `/etc/network/interfaces`.
4.  Make sure you have console access in case a network change
    disconnects the management session.

Bring up the internal bridge after saving the configuration:

``` bash
ifup vmbr1
```

Verify the bridge and forwarding:

``` bash
ip address show vmbr1
sysctl net.ipv4.ip_forward
iptables -t nat -S
```

The example enables IPv4 forwarding when the interface is brought up.
For a more persistent configuration, configure `net.ipv4.ip_forward=1`
through a file under `/etc/sysctl.d/` and ensure the NAT rule is
restored reliably after reboot.

## Phase 2: Create the Ubuntu Cloud-Init template

OpenTofu will clone a reusable Proxmox template rather than install an
operating system from an ISO for every VM.

### 2.1 Create the base Ubuntu VM in Proxmox

In the Proxmox Web UI, create a VM using an Ubuntu Server ISO.

Suggested lab settings:

  Setting            Example
  ------------------ ------------------------------
  Operating system   Ubuntu Server 20.04 or 24.04
  SCSI controller    VirtIO SCSI single
  QEMU Guest Agent   Enabled
  CPU type           `host`
  Network bridge     `vmbr1`
  Network model      VirtIO (paravirtualized)

The exact options depend on the Proxmox version and the Ubuntu image
being used.

### 2.2 Install Cloud-Init and QEMU Guest Agent

Inside the Ubuntu guest:

``` bash
sudo apt update
sudo apt install -y cloud-init qemu-guest-agent
sudo systemctl enable --now qemu-guest-agent
```

Check the agent:

``` bash
systemctl status qemu-guest-agent --no-pager
```

### 2.3 Clean the guest before converting it to a template

Run these commands inside the base VM after completing its
configuration:

``` bash
sudo cloud-init clean --logs
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id
sudo ln -s /etc/machine-id /var/lib/dbus/machine-id
sudo poweroff
```

Cleaning the machine ID allows cloned instances to generate unique
identities. Cloud-Init cleanup prepares the image to receive new
instance data when cloned.

### 2.4 Add the Cloud-Init drive and convert the VM to a template

In the Proxmox Web UI:

1.  Select the base VM.
2.  Open **Hardware** → **Add** → **CloudInit Drive**.
3.  Select the appropriate storage, such as `local-lvm`.
4.  Confirm the VM is powered off.
5.  Convert the VM to a template using **More** → **Convert to
    template** (the menu wording may vary by Proxmox version).
6.  Record the template VM ID. This README uses `9000`.

Verify that VM `9000` appears as a template and that the Cloud-Init
drive is attached.

## Phase 3: Install OpenTofu and configure Proxmox API access

### 3.1 Install OpenTofu on the Ubuntu workstation

Install the required tools:

``` bash
sudo apt update
sudo apt install -y apt-transport-https ca-certificates curl gnupg git
```

Configure the OpenTofu package repository and install the CLI:

``` bash
sudo install -m 0755 -d /etc/apt/keyrings

curl -fsSL https://get.opentofu.org/opentofu.gpg \
  | sudo tee /etc/apt/keyrings/opentofu.gpg >/dev/null

curl -fsSL https://packages.opentofu.org/opentofu/tofu/gpgkey \
  | sudo gpg --dearmor -o /etc/apt/keyrings/opentofu-repo.gpg

sudo chmod a+r /etc/apt/keyrings/opentofu.gpg /etc/apt/keyrings/opentofu-repo.gpg

echo "deb [signed-by=/etc/apt/keyrings/opentofu.gpg,/etc/apt/keyrings/opentofu-repo.gpg] https://packages.opentofu.org/opentofu/tofu/any/ any main" \
  | sudo tee /etc/apt/sources.list.d/opentofu.list >/dev/null

sudo apt update
sudo apt install -y tofu
```

Verify the installation:

``` bash
tofu version
```

### 3.2 Create a Proxmox API user and token

In the Proxmox Web UI:

1.  Go to **Datacenter** → **Permissions** → **Users** and create
    `tofu-user@pve`.
2.  Go to **Datacenter** → **Permissions** → **API Tokens** and create a
    token:
    -   User: `tofu-user@pve`
    -   Token ID: `tofu-token`
    -   Privilege Separation: the example lab setup has it unchecked.
3.  Assign permissions at the appropriate path for the resources the
    configuration manages.

The original lab setup used the `Administrator` role at `/`. This is
broad access and should be treated as a lab-only shortcut. For a safer
setup, create a custom role with only the required privileges and grant
it at the narrowest suitable path. If privilege separation is enabled,
assign permissions to the token as well as the user as required by
Proxmox.

Copy the token secret when it is created. Proxmox does not display the
full secret again.

### 3.3 Export connection variables on the workstation

Set the endpoint and token in the shell that will run OpenTofu:

``` bash
export PROXMOX_VE_ENDPOINT="https://172.16.41.132:8006/"
export PROXMOX_VE_API_TOKEN="tofu-user@pve!tofu-token=YOUR-SECRET-TOKEN-UUID"
export PROXMOX_VE_INSECURE="true"
```

Replace the example endpoint and token with your own values.

`PROXMOX_VE_INSECURE=true` disables normal TLS certificate verification.
It may be convenient for a self-signed lab certificate, but it is not
recommended for production. Prefer configuring a trusted certificate and
removing this setting.

Environment variables set with `export` are available only to the
current shell and its child processes. Do not put the token in Git,
README examples, screenshots, or shell scripts committed to the
repository.

## Phase 4: Configure SSH Key Authentication

The project now prefers SSH-key authentication instead of a hardcoded VM password.

Generate an Ed25519 key if needed:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519 -N ""
cat ~/.ssh/id_ed25519.pub
```

The private key remains on the workstation. Cloud-Init injects the public key into each cloned VM. The OpenTofu configuration keeps `vm_password` only as an optional sensitive fallback.

## Phase 5: Multi-VM OpenTofu Configuration

The original single hardcoded VM has been replaced with a VM map and `for_each`. Each VM can independently define its VM ID, CPU, memory, bridge, IP, gateway, VLAN, tags, and role.

Example development fleet:

```hcl
vms = {
  web-01 = {
    vm_id   = 111
    cores   = 1
    memory  = 1024
    bridge  = "vmbr1"
    ip      = "10.10.10.111/24"
    gateway = "10.10.10.1"
    tags    = ["dev", "web"]
    role    = "webserver"
  }
  db-01 = {
    vm_id   = 112
    cores   = 2
    memory  = 2048
    bridge  = "vmbr1"
    ip      = "10.10.10.112/24"
    gateway = "10.10.10.1"
    tags    = ["dev", "database"]
    role    = "database"
  }
  storage-01 = {
    vm_id   = 113
    cores   = 1
    memory  = 1024
    bridge  = "vmbr1"
    ip      = "10.10.10.113/24"
    gateway = "10.10.10.1"
    tags    = ["dev", "storage"]
    role    = "storage"
  }
}
```

The resource uses:

```hcl
for_each = var.vms

agent {
  enabled = true
}

network_device {
  bridge  = each.value.bridge
  model   = "virtio"
  vlan_id = each.value.vlan_id
}
```

`agent = true` is important because the Ubuntu template contains the QEMU Guest Agent and OpenTofu uses it for guest information and IP reporting.

The internal `vmbr1` network is used for the cloned VMs because nested VMware NAT can drop unknown nested MAC addresses on `vmbr0`.

## Phase 6: Deploy the Development Environment

### 4.1 Create local variable files

From the project root:

``` bash
cd ~/iac-proxmox

cp dev/terraform.tfvars.example dev/terraform.tfvars
cp staging/terraform.tfvars.example staging/terraform.tfvars
```

Edit each real `.tfvars` file and set values that match your Proxmox
environment, such as the template ID, target node, VM ID, name, CPU,
memory, disk, and network configuration.

The variable names and required values must match the declarations in
`variables.tf` and the resources in `main.tf`.

### 4.2 Initialize, format, validate, and plan

``` bash
# Download the provider plugins and initialize the working directory
tofu init

# Format the OpenTofu files
tofu fmt

# Validate configuration syntax and internal consistency
tofu validate

# Preview the development environment changes
tofu plan -var-file="dev/terraform.tfvars"
```

Review the plan before applying it. Confirm that it will create or
change the intended VM and will not unexpectedly modify unrelated
infrastructure.

### 4.3 Apply the development configuration

``` bash
tofu apply -var-file="dev/terraform.tfvars"
```

Review the proposed actions and confirm when prompted. After deployment,
inspect the outputs and verify the VM in the Proxmox UI.

### 4.4 Destroy and redeploy

Only run `destroy` when you intend to remove the resources managed by
the selected state:

``` bash
tofu destroy -var-file="dev/terraform.tfvars"
```

To recreate the development VM from the configuration:

``` bash
tofu apply -var-file="dev/terraform.tfvars"
```

**Warning:** `tofu destroy` is destructive. Verify the current
workspace, variable file, and plan before confirming.

## Phase 7: Manage Development and Staging Environments

OpenTofu workspaces provide separate state instances for the same
configuration. In this lab, the `default` workspace is used for
development and `staging` is used for staging.

Create and select the staging workspace:

``` bash
tofu workspace new staging
tofu workspace show
```

Plan and deploy staging with its own variable file:

``` bash
tofu plan -var-file="staging/terraform.tfvars"
tofu apply -var-file="staging/terraform.tfvars"
```

List workspaces and switch back to development:

``` bash
tofu workspace list
tofu workspace select default
tofu workspace show
```

The workspace does **not** automatically load a matching directory's
`.tfvars` file. Pass the correct `-var-file` explicitly, as shown above.

**State isolation note:** Workspaces separate state, but they do not
provide strong access-control or configuration isolation. For larger or
production environments, consider separate root configurations and/or
separate backends with appropriate permissions.

## Phase 8: Test the Infrastructure Configuration

Run the following checks from the project root:

``` bash
# Check whether files are correctly formatted
tofu fmt -check

# Validate configuration syntax and consistency
tofu validate

# Execute tests declared in main.tftest.hcl
tofu test
```

The tests in `main.tftest.hcl` should assert expected configuration
behavior. Plan-based tests can validate configuration logic without
creating real infrastructure when the test setup does not request an
apply. Review the test file to understand exactly which operations it
performs.

## Phase 9: Run an AWS CDK Synthesis Lab Locally

This optional exercise demonstrates how AWS CDK code can synthesize a
CloudFormation template locally. Synthesis does not, by itself, deploy
resources to AWS or require an AWS account.

Install Node.js and npm if they are not already installed. Then install
the AWS CDK CLI:

``` bash
sudo npm install -g aws-cdk
cdk --version
```

Create and initialize a TypeScript project:

``` bash
mkdir -p ~/cdk-lab
cd ~/cdk-lab
cdk init app --language typescript
```

Synthesize the app:

``` bash
cdk synth
```

The generated CloudFormation template is written under the project's
`cdk.out` directory. This is a separate learning exercise and is not
required to provision the Proxmox VMs.

## Migrating the Old Single VM

The old resource was a single hardcoded resource such as:

```text
proxmox_virtual_environment_vm.ubuntu
```

The new configuration uses:

```text
proxmox_virtual_environment_vm.fleet
```

with `for_each = var.vms`.

If the old resource still exists in OpenTofu state, remove it from state before using the new resource address:

```bash
tofu state rm proxmox_virtual_environment_vm.ubuntu
```

This command removes the resource from OpenTofu state; it does **not** delete the VM from Proxmox. For a disposable lab, the old VM can then be deleted and the new fleet deployed. If the VM contains important data, consider importing it into the new resource address instead of deleting it.

## Updated Best-Practice Checklist

- Prefer SSH public keys over VM passwords.
- Keep `terraform.tfvars`, state files, API tokens, and private keys out of Git.
- Use `sensitive = true` for the optional password variable.
- Use `agent { enabled = true }` with the QEMU Guest Agent template.
- Use `for_each` to manage a scalable VM fleet.
- Define per-VM networking rather than hardcoding one bridge/IP.
- Use `vmbr1` for the internal NAT network in this nested VMware lab.
- Use tags, descriptions, and consistent names such as `web-01`, `db-01`, and `storage-01`.
- Prefer scoped Proxmox permissions instead of `Administrator` for production.
- Review `tofu plan` before every apply or destroy.
- Keep OpenTofu responsible for infrastructure and use Ansible/cloud-init for software configuration inside VMs.

## Troubleshooting and Verification

Use these checks to narrow down common issues in this lab.

### Proxmox Web UI or API is unreachable

From the Ubuntu workstation:

``` bash
ping -c 4 172.16.41.132
curl -k https://172.16.41.132:8006/api2/json
```

Check that the Proxmox VM is running, its management IP is correct, and
VMware networking allows the workstation to reach it. The `-k` option
skips certificate verification for this diagnostic request; do not use
it as a general security practice.

### Guest VMs cannot access the internet

On Proxmox:

``` bash
ip address show vmbr0
ip address show vmbr1
sysctl net.ipv4.ip_forward
iptables -t nat -S
```

Inside a guest VM:

``` bash
ip route
ping -c 4 10.10.10.1
ping -c 4 1.1.1.1
```

Confirm that the guest is attached to `vmbr1`, has an address in the
expected subnet, uses `10.10.10.1` as its gateway, and has working DNS
configuration. Check the NAT rule and upstream connectivity from
Proxmox.

### OpenTofu cannot authenticate to Proxmox

Check that the variables are present without printing the token value:

``` bash
test -n "$PROXMOX_VE_ENDPOINT" && echo "Endpoint is set"
test -n "$PROXMOX_VE_API_TOKEN" && echo "API token is set"
```

Then verify the token ID, username/realm, secret, endpoint, and Proxmox
permissions. Re-export the variables if you opened a new terminal.

### OpenTofu cannot find a template or target node

Verify the template ID and node name in the Proxmox UI. Confirm that the
values in the selected `.tfvars` file match the actual Proxmox resources
and the variable/resource names used in the configuration.

### A workspace deploys the wrong environment

Check the active workspace and pass the intended variable file
explicitly:

``` bash
tofu workspace show
tofu plan -var-file="dev/terraform.tfvars"
# or
tofu plan -var-file="staging/terraform.tfvars"
```

Do not assume that selecting a workspace automatically selects a
matching `.tfvars` file.

### Inspect OpenTofu state and outputs

``` bash
tofu workspace show
tofu state list
tofu output
```

Treat state files and output values as potentially sensitive. Do not
publish them in issue reports or commit them to Git.

## Security practices

-   **Protect API credentials:** Keep Proxmox API tokens in environment
    variables or a secure secrets manager. Never hardcode secrets in
    `.tf` files or commit them.
-   **Use least privilege:** Avoid broad `Administrator` permissions
    outside a disposable lab. Grant only the permissions required by the
    provider and resources.
-   **Protect state:** OpenTofu state can contain sensitive values and
    infrastructure metadata. Keep local state files out of Git and
    restrict filesystem access.
-   **Ignore real variable files:** Commit only safe `.tfvars.example`
    files. Real `.tfvars` files may contain private IPs, credentials, or
    other environment-specific data.
-   **Use trusted TLS:** Avoid `PROXMOX_VE_INSECURE=true` outside a
    controlled lab. Configure a trusted certificate where possible.
-   **Review destructive plans:** Inspect `tofu plan` before every apply
    or destroy operation.
-   **Keep backups:** Back up important Proxmox VMs and state files
    using an appropriate secure process.

## Final verification and Git commit

From the project root, verify the files:

``` bash
cd ~/iac-proxmox

ls -la
ls -la dev/ staging/
```

Stage only the intended safe project files:

``` bash
git add main.tf variables.tf outputs.tf main.tftest.hcl .gitignore README.md \
  dev/terraform.tfvars.example staging/terraform.tfvars.example
```

Review the staged changes before committing:

``` bash
git status
git diff --cached --stat
git diff --cached
```

Make sure real `.tfvars` files, API tokens, and state files are not
staged. Then commit:

``` bash
git commit -m "refactor: scale Proxmox infrastructure to multi-VM fleet"
```

## Learning outcomes

After completing this lab, you should be able to:

-   Prepare a nested Proxmox environment and configure an internal NAT
    network.
-   Build a reusable Ubuntu Cloud-Init template.
-   Connect OpenTofu to Proxmox through its API.
-   Provision and manage VMs using Infrastructure as Code.
-   Separate development and staging state with workspaces.
-   Validate and test infrastructure configuration.
-   Synthesize a CloudFormation template locally with AWS CDK.
-   Apply basic security and Git hygiene to an IaC project.

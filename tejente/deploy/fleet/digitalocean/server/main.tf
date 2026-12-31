# The server of one instance in DigitalOcean: droplet, reserved IP and firewall (docs/fleet-design.md).
# tejente-fleet copies this module to a temporary directory and runs OpenTofu there, with the token of the
# account in DIGITALOCEAN_TOKEN and the encryption of the state and plan in TF_ENCRYPTION.

terraform {
  required_version = ">= 1.13.0"
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "2.115.0"
    }
  }
  backend "local" {}

  # without the passphrase of TF_ENCRYPTION, nothing is read or written
  encryption {
    state {
      enforced = true
    }
    plan {
      enforced = true
    }
  }
}

# the token and the address of the API come from the environment
provider "digitalocean" {}

variable "name" {
  type = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,29}$", var.name))
    error_message = "The name of an instance is small letters, digits and hyphens, from 2 to 30."
  }
}

variable "region" {
  type = string
}

variable "size" {
  type    = string
  default = "s-2vcpu-4gb"
}

variable "image" {
  type    = string
  default = "ubuntu-24-04-x64"
}

# fingerprints of keys that the account already has: the module registers none, so that destroy removes none
variable "ssh_keys" {
  type = list(string)
  validation {
    condition     = length(var.ssh_keys) > 0
    error_message = "A server is made with one SSH key at least: there is no password."
  }
}

# the addresses that may use SSH; empty for any
variable "ssh_from" {
  type    = list(string)
  default = []
  validation {
    condition     = alltrue([for range in var.ssh_from : can(cidrhost(range, 0))])
    error_message = "Each address of ssh_from is a block of addresses, such as 203.0.113.7/32."
  }
}

# the weekly backups of the droplet: a second way out, not the backup of Tejente
variable "droplet_backups" {
  type    = bool
  default = true
}

# tags besides those of the instance: the test with a real droplet knows its own by one
variable "extra_tags" {
  type    = list(string)
  default = []
}

# no secret goes here: whoever reaches the metadata of the droplet reads it
variable "user_data" {
  type    = string
  default = <<-CLOUD
    #cloud-config
    ssh_pwauth: false
  CLOUD
}

locals {
  anywhere = ["0.0.0.0/0", "::/0"]
  ssh_from = length(var.ssh_from) > 0 ? var.ssh_from : local.anywhere
}

resource "digitalocean_droplet" "server" {
  name       = var.name
  region     = var.region
  size       = var.size
  image      = var.image
  ssh_keys   = var.ssh_keys
  user_data  = var.user_data
  monitoring = true
  backups    = var.droplet_backups
  tags       = concat(["tejente-fleet", var.name], var.extra_tags)

  # changing any of these would make the droplet again, and its data would be lost
  lifecycle {
    ignore_changes = [user_data, ssh_keys, image]
  }
}

resource "digitalocean_reserved_ip" "server" {
  region     = var.region
  droplet_id = digitalocean_droplet.server.id
}

resource "digitalocean_firewall" "server" {
  name        = "tejente-${var.name}"
  droplet_ids = [digitalocean_droplet.server.id]

  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = local.ssh_from
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "80"
    source_addresses = local.anywhere
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = local.anywhere
  }
  inbound_rule {
    protocol         = "udp"
    port_range       = "443"
    source_addresses = local.anywhere
  }

  # with no outbound rule, a firewall of DigitalOcean lets nothing out
  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = local.anywhere
  }
  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = local.anywhere
  }
  outbound_rule {
    protocol              = "icmp"
    destination_addresses = local.anywhere
  }
}

output "address" {
  value = digitalocean_reserved_ip.server.ip_address
}

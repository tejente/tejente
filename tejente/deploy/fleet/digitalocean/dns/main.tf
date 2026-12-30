# The DNS record of one instance, in the account of DigitalOcean that holds the base domain. Its own state, so
# that the token of one account never reaches the other (docs/fleet-design.md).

terraform {
  required_version = ">= 1.13.0"
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "2.115.0"
    }
  }
  backend "local" {}

  encryption {
    state {
      enforced = true
    }
    plan {
      enforced = true
    }
  }
}

provider "digitalocean" {}

# the base domain, which the account of the token holds
variable "domain" {
  type = string
}

# the part of the instance in it: `acme` of acme.example.org, or @
variable "record" {
  type = string
}

variable "address" {
  type = string
}

resource "digitalocean_record" "instance" {
  domain = var.domain
  type   = "A"
  name   = var.record
  value  = var.address
  ttl    = 300
}

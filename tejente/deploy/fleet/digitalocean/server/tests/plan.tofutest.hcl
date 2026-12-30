# The resources of the server, with a simulated provider: no token and no call
mock_provider "digitalocean" {
  # the id of a droplet is a number, which the reserved IP and the firewall ask for
  mock_resource "digitalocean_droplet" {
    defaults = {
      id = "1001"
    }
  }
}

variables {
  name     = "acme"
  region   = "fra1"
  ssh_keys = ["aa:bb:cc:dd:ee:ff:00:11:22:33:44:55:66:77:88:99"]
}

run "default_account" {
  assert {
    condition = (digitalocean_droplet.server.name == "acme" && digitalocean_droplet.server.region == "fra1" &&
      digitalocean_droplet.server.size == "s-2vcpu-4gb" && digitalocean_droplet.server.image == "ubuntu-24-04-x64" &&
    digitalocean_droplet.server.monitoring == true && digitalocean_droplet.server.backups == true)
    error_message = "the droplet is not an Ubuntu LTS of 4 GB and 2 vCPU with monitoring and backups"
  }
  assert {
    condition     = digitalocean_droplet.server.tags == toset(["tejente-fleet", "acme"])
    error_message = "the droplet has not the tags tejente-fleet and its name"
  }
  assert {
    condition = toset([for rule in digitalocean_firewall.server.inbound_rule :
      "${rule.protocol}/${rule.port_range} ${join(",", sort(rule.source_addresses))}"]) == toset([
      "tcp/22 0.0.0.0/0,::/0",
      "tcp/80 0.0.0.0/0,::/0",
      "tcp/443 0.0.0.0/0,::/0",
      "udp/443 0.0.0.0/0,::/0",
    ])
    error_message = "the firewall does not open exactly 22, 80, 443/tcp and 443/udp, for IPv4 and IPv6"
  }
  assert {
    condition = toset([for rule in digitalocean_firewall.server.outbound_rule :
      "${rule.protocol} ${join(",", sort(rule.destination_addresses))}"]) == toset([
      "tcp 0.0.0.0/0,::/0", "udp 0.0.0.0/0,::/0", "icmp 0.0.0.0/0,::/0",
    ])
    error_message = "the server cannot reach out"
  }
  assert {
    condition     = digitalocean_firewall.server.name == "tejente-acme" && length(digitalocean_firewall.server.droplet_ids) == 1
    error_message = "the firewall is not that of the droplet"
  }
  assert {
    condition     = digitalocean_reserved_ip.server.region == "fra1"
    error_message = "the reserved address is not in the region of the droplet"
  }
  assert {
    condition     = digitalocean_droplet.server.user_data == "#cloud-config\nssh_pwauth: false\n"
    error_message = "the user data holds more than the setting that refuses passwords"
  }
}

run "account_with_addresses" {
  variables {
    ssh_from = ["203.0.113.7/32", "2001:db8::/48"]
  }

  assert {
    condition = toset([for rule in digitalocean_firewall.server.inbound_rule :
      "${rule.protocol}/${rule.port_range} ${join(",", sort(rule.source_addresses))}"]) == toset([
      "tcp/22 2001:db8::/48,203.0.113.7/32",
      "tcp/80 0.0.0.0/0,::/0",
      "tcp/443 0.0.0.0/0,::/0",
      "udp/443 0.0.0.0/0,::/0",
    ])
    error_message = "22 is not open only to the addresses of the account"
  }
}

run "an_address_that_is_not_a_block" {
  command = plan

  variables {
    ssh_from = ["203.0.113.7"]
  }

  expect_failures = [var.ssh_from]
}

run "no_key" {
  command = plan

  variables {
    ssh_keys = []
  }

  expect_failures = [var.ssh_keys]
}

run "tags_of_a_test_with_a_real_droplet" {
  variables {
    extra_tags = ["fleet-test"]
  }
  assert {
    condition     = digitalocean_droplet.server.tags == toset(["tejente-fleet", "acme", "fleet-test"])
    error_message = "the tag of the test is not added to those of the instance"
  }
}

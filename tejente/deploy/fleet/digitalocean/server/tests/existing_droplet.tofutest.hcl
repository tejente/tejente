# What would make a droplet again, and lose its data, changes nothing of one that exists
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

run "created" {}

run "the_account_changes" {
  command = plan

  variables {
    ssh_keys  = ["99:88:77:66:55:44:33:22:11:00:ff:ee:dd:cc:bb:aa"]
    image     = "ubuntu-26-04-x64"
    user_data = "#cloud-config\n"
  }

  # without ignore_changes these values would be the new ones. That the real provider then plans nothing is
  # proved by tofu_test.sh against the stand-in of the API
  assert {
    condition = (digitalocean_droplet.server.image == "ubuntu-24-04-x64" &&
      digitalocean_droplet.server.user_data == "#cloud-config\nssh_pwauth: false\n" &&
    digitalocean_droplet.server.ssh_keys == toset(["aa:bb:cc:dd:ee:ff:00:11:22:33:44:55:66:77:88:99"]))
    error_message = "the image, the user data or the SSH keys of the droplet would change"
  }
}

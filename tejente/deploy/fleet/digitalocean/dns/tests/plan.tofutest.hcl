mock_provider "digitalocean" {}

variables {
  domain  = "example.org"
  record  = "acme"
  address = "192.0.2.50"
}

run "record" {
  assert {
    condition = (digitalocean_record.instance.domain == "example.org" && digitalocean_record.instance.type == "A" &&
      digitalocean_record.instance.name == "acme" && digitalocean_record.instance.value == "192.0.2.50" &&
    digitalocean_record.instance.ttl == 300)
    error_message = "the record is not the address of the instance under the base domain"
  }
}

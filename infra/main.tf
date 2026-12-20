terraform {
  backend "gcs" {
    bucket = "main-project-402906-tfstate"
    prefix = "terraform/state"
  }
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }
}

provider "google" {
  project = "main-project-402906"
  region  = "us-central1"
}

# --- INFRASTRUCTURE ---

# 1. Custom Zero-Trust VPC Network
resource "google_compute_network" "zero_trust_vpc" {
  name                    = "zero-trust-vpc"
  auto_create_subnetworks = true
}

# 2. Deny-All Ingress Rule (Default VPC behavior explicitly defined)
resource "google_compute_firewall" "deny_all_ingress" {
  name    = "deny-all-ingress"
  network = google_compute_network.zero_trust_vpc.name

  deny {
    protocol = "tcp"
    ports    = ["0-65535"]
  }

  source_ranges = ["0.0.0.0/0"]
}

# 3. Allow SSH Ingress ONLY from Google secure Identity-Aware Proxy (IAP)
resource "google_compute_firewall" "allow_iap_ssh" {
  name     = "allow-iap-ssh"
  network  = google_compute_network.zero_trust_vpc.name
  priority = 900
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  # Google secure IAP proxy IP range
  source_ranges = ["35.235.240.0/20"]
}

# 4. VM identity with no IAM roles. The monitor calls no Google APIs, so it
#    needs no permissions; it only exists so the box does not run as the
#    default compute service account.
resource "google_service_account" "monitor" {
  account_id   = "uptime-kuma"
  display_name = "Uptime Kuma host"
  description  = "VM identity for the monitor host. No IAM roles: the host needs no Google Cloud API access."
}

# 5. Compute Instance (e2-micro is free tier eligible in us-central1)
# Monitor host: Uptime Kuma + cloudflared run as a Compose stack on loopback.
# Terraform injects the compose file, the bi-weekly maintenance script and the
# tunnel token into the startup script, so apply -> boot -> running stack with
# no CI shell on the box. Zero ingress at the firewall.
resource "google_compute_instance" "vm_instance" {
  name         = "portfolio-zero-trust-node"
  machine_type = "e2-micro"
  zone         = "us-central1-a"

  service_account {
    email  = google_service_account.monitor.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  # Startup script in the plain "startup-script" metadata key (not the
  # metadata_startup_script attribute, which forces VM replacement on every
  # edit). The workflow resets the VM when apply changes this metadata, so the
  # script reruns on the same boot disk and Uptime Kuma's data survives.
  metadata = {
    startup-script = replace(templatefile("${path.module}/startup-script.sh.tftpl", {
      compose_gzb64     = base64gzip(file("${path.module}/uptime-kuma/docker-compose.yml"))
      maintenance_gzb64 = base64gzip(file("${path.module}/uptime-kuma/maintenance.sh"))
      tunnel_env_b64    = base64encode("TUNNEL_TOKEN=${var.cloudflare_tunnel_token}\n")
    }), "\r", "")
  }

  boot_disk {
    initialize_params {
      # Debian 13 family tracks the latest point release (trixie).
      image = "debian-cloud/debian-13"
      type  = "pd-standard"
      size  = 25
    }
  }

  network_interface {
    network = google_compute_network.zero_trust_vpc.id
    access_config {
      # Public IP for outbound internet access (docker pull, apt, tunnel egress).
      # Ingress remains fully locked down by deny-all-ingress + IAP-only SSH.
    }
  }
}

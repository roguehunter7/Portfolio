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
# Monitor host: one Uptime Kuma container (127.0.0.1:3001) plus a cloudflared
# container, both driven by infra/uptime-kuma/docker-compose.yml and pushed over
# IAP-SSH by .github/workflows/monitor-setup.yml. Zero ingress at the firewall.
resource "google_compute_instance" "vm_instance" {
  name         = "portfolio-zero-trust-node"
  machine_type = "e2-micro"
  zone         = "us-central1-a"

  service_account {
    email  = google_service_account.monitor.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  # Startup script lives in the plain "startup-script" metadata key, not the
  # metadata_startup_script attribute: the attribute forces VM replacement on
  # every edit, and the monitor's SQLite history lives on the boot disk. The
  # workflow resets the VM after each apply so the script reruns.
  metadata = {
    startup-script = replace(<<-EOF
      #!/bin/bash
      set -euo pipefail

      export DEBIAN_FRONTEND=noninteractive

      # 1. Host baseline: Docker Engine + Compose v2 plugin (official repo),
      #    plus cron for the monthly maintenance entry below.
      apt-get update -y
      apt-get install -y ca-certificates curl gnupg cron
      install -m 0755 -d /etc/apt/keyrings
      curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
      chmod a+r /etc/apt/keyrings/docker.gpg
      echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
        > /etc/apt/sources.list.d/docker.list
      apt-get update -y
      apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

      # 2. Bring up Docker and cron at boot.
      systemctl enable --now docker
      systemctl enable --now cron

      # 3. Compose project dir. The compose file and .env are written later by
      #    the monitor-setup workflow over IAP-SSH.
      mkdir -p /opt/uptime-kuma

      # 4. Monthly pass: refresh the pinned images, upgrade the OS, reboot.
      #    Guarded on the compose file so a pre-deploy cron is a clean no-op.
      #    Written via printf so the crontab lines start at column 0.
      printf '%s\n' \
        'SHELL=/bin/bash' \
        'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' \
        '5 3 5 * * root cd /opt/uptime-kuma 2>/dev/null && [ -f docker-compose.yml ] && docker compose pull --quiet && docker compose up -d --remove-orphans ; DEBIAN_FRONTEND=noninteractive apt-get update -y && apt-get upgrade -y && shutdown -r now' \
        > /etc/cron.d/uptime-kuma
      chmod 0644 /etc/cron.d/uptime-kuma

      # Marker in tmpfs: cleared on every boot, so the workflow can wait for the
      # current boot's run instead of a stale file on disk.
      touch /run/startup_script_complete
    EOF
    , "\r", "")
  }

  boot_disk {
    initialize_params {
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

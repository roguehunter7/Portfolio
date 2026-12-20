# infra/uptime-kuma: the monitor host

The GCP e2-micro is the independent monitor. Terraform builds the whole host;
the VM runs Uptime Kuma `127.0.0.1:3001` and `cloudflared` as one Compose stack.
`status.sreeramkr.com` is the only way in, behind Cloudflare Access. No ingress
rule, no public port.

Monitoring lives off the Oracle box on purpose: a monitor on the host it watches
cannot report that host being down.

## What Terraform owns

`infra/main.tf` creates the VPC, the IAP-only SSH firewall rule, a no-role
service account and the VM (latest Debian 13 family, e2-micro, us-central1-a).
It renders `infra/startup-script.sh.tftpl` into the VM's `startup-script`
metadata. The rendered script carries:

* `docker-compose.yml`, from `infra/uptime-kuma/docker-compose.yml`
* `maintenance.sh`, from `infra/uptime-kuma/maintenance.sh`
* the tunnel token, from `TF_VAR_cloudflare_tunnel_token` (GitHub secret
  `CLOUDFLARE_TUNNEL_TOKEN_MONITOR`)

On boot the script installs Docker + cron, sets the timezone to Asia/Kolkata,
writes `/opt/uptime-kuma/.env` (0600) and `docker-compose.yml`, installs the
bi-weekly cron, starts the stack and touches `/run/uptime-kuma-ready`.

No CI shell is used to deploy files. The workflow only applies Terraform and
verifies the result over IAP SSH.

The token is therefore present in Terraform state and instance metadata, and in
`/opt/uptime-kuma/.env` on the box. The state bucket and metadata are private to
this project; the same trade-off the OCI host accepts.

## One-time setup

Cloudflare (dashboard -> Zero Trust):

1. Use the existing tunnel. Its public hostname must be
   `status.sreeramkr.com` -> `http://uptime-kuma:3001` (the compose service
   name, not `localhost`: cloudflared runs in its own container).
2. Access application for `status.sreeramkr.com`, policy: allow your email only.
   Uptime Kuma's own login is the second layer.

GitHub:

| Name | Kind | Used for |
|---|---|---|
| `CLOUDFLARE_TUNNEL_TOKEN_MONITOR` | secret | `TF_VAR_cloudflare_tunnel_token` |
| `GCP_PROJECT_ID`, `GCP_WORKLOAD_IDENTITY_PROVIDER`, `GCP_SERVICE_ACCOUNT` | variable | WIF auth for the workflow |
| `OCI_*` secrets | secret | still needed by the OCI workflow, unrelated to this host |

## Deploy

Run Actions -> Monitor Setup. Two modes:

* **Normal:** `terraform apply`. Creates or updates the managed resources. If
  the startup-script metadata changed on a VM that survived the apply, the job
  resets the VM so the script reruns on the same boot disk (Kuma's SQLite data
  survives).
* **`reset` ticked:** `terraform destroy` first, then `terraform apply`. Every
  Terraform-managed GCP resource is removed and rebuilt from scratch. The GCS
  bucket holding Terraform state is the backend and is not managed here, so it
  stays.

Then the job waits for `/run/uptime-kuma-ready` and verifies: both containers up,
`localhost:3001/api/entry-page` answers, `.env` has the token key, the cron
entry exists, and cloudflared registered.

## First run

Open `https://status.sreeramkr.com` (through Access) and create the admin account.
Then add monitors:

* `https://sreeramkr.com` - HTTP(s), 60s.
* `https://hermes.sreeramkr.com` - HTTP(s). It sits behind Access; create an
  Access service token for the monitor and send `CF-Access-Client-Id` and
  `CF-Access-Client-Secret` headers.
* A Push monitor for the Hermes snapshot, interval slightly over 6h (for
  example 7h), wired from the OCI backup script later.

Keep the status page behind Access for now. To publish it, add a second tunnel
route/DNS name that is not Access-gated; the dashboard would then rely on
Uptime Kuma's own login.

## Updates

The cron at `/etc/cron.d/uptime-kuma` runs on the 1st and 15th at 03:00 IST:
`maintenance.sh` upgrades OS packages, pulls both container images
(`docker compose pull`), recreates the stack and reboots the VM. Log:
`/var/log/uptime-kuma-maintenance.log`.

Image tags float on purpose so the bi-weekly pull finds updates:
`louislam/uptime-kuma:2-slim` (major pinned; v3 needs a deliberate bump; slim
omits Chromium, fonts and embedded MariaDB, ~186 MB vs ~619 MB) and
`cloudflare/cloudflared:latest`.

Base image: `debian-cloud/debian-13`, the Debian 13 family, which tracks the
latest trixie point release.

## Limits and trade-offs

* No backup of Uptime Kuma's data. VM replacement or `reset` means recreating
  monitors by hand.
* Monitor definitions are UI state, not code. This host is not declarative
  beyond the stack itself.
* The VM identity has no IAM roles; the host needs no Google Cloud API access.
* Uptime Kuma 2.x default image runs as root; the data volume is root-owned.
* e2-micro has 1 GB RAM. The slim image has no Chromium, so real-browser
  monitors and screenshots are unavailable by design.

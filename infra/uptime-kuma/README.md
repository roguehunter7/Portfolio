# infra/uptime-kuma: the monitor host

The GCP e2-micro is the independent monitor. It runs one Uptime Kuma container
on loopback `127.0.0.1:3001` and one `cloudflared` container; `status.sreeramkr.com`
is the only way in, behind Cloudflare Access. No ingress rule, no public port.

Monitoring lives off the Oracle box on purpose: a monitor on the host it watches
cannot report that host being down.

## What it replaces

The previous workload was Vaultwarden. Its stack is retired in this repo:
`infra/vaultwarden/` and `.github/workflows/vaultwarden-setup.yml` are gone.
The base VM, VPC, IAP-only SSH and Terraform state are reused.

## One-time setup

Cloudflare (dashboard -> Zero Trust):

1. Create a tunnel for this host (for example `portfolio-monitor`).
2. Add a public hostname route: `status.sreeramkr.com` -> `http://uptime-kuma:3001`
   (the compose service name, not `localhost`: cloudflared runs in its own container).
3. Create an Access application for `status.sreeramkr.com`, policy: allow your
   email only. Uptime Kuma's own login is the second layer.

GitHub:

| Name | Kind | Used for |
|---|---|---|
| `CLOUDFLARE_TUNNEL_TOKEN_MONITOR` | secret | the monitor tunnel token |
| `GCP_PROJECT_ID`, `GCP_WORKLOAD_IDENTITY_PROVIDER`, `GCP_SERVICE_ACCOUNT` | variable | WIF auth for the workflow |
| `OCI_*` secrets | secret | still needed by the OCI workflow, unrelated to this host |

Delete the Vaultwarden-only secrets when you retire the old tunnel:
`CLOUDFLARE_TUNNEL_TOKEN_VW`, `VAULTWARDEN_ADMIN_TOKEN`.

## Retire the old Vaultwarden data (one time, manual)

Terraform will delete the old backup bucket on the first monitor apply, and it
refuses while the bucket holds objects. Empty it first. These backups contain
the password database; delete them deliberately, once:

```bash
gcloud storage rm -r gs://main-project-402906-vaultwarden-backups
```

Also remove in Cloudflare: the `vault.sreeramkr.com` route, its tunnel, its
Access application and service token.

## Deploy

Run Actions -> Monitor Setup -> Run workflow. The job:

1. `terraform apply` (VPC, firewall, service account, VM; removes the old
   Vaultwarden resources that used to be in state).
2. Resets the VM when it survived the apply, so the startup script reruns.
3. Waits for `/run/startup_script_complete` and for Docker.
4. Pushes `docker-compose.yml` and the tunnel `.env` over IAP-SSH, then
   `docker compose up -d`.
5. Verifies the app answers on `localhost:3001` and cloudflared registered.

`rebuild_vm` destroys and recreates the VM. The monitor's SQLite history is on
the boot disk and there is no off-host backup: a rebuild starts with no monitors.
Recreate them afterwards.

## First run

Open `https://status.sreeramkr.com` (through Access) and create the admin account.
Then add the monitors worth having:

* `https://sreeramkr.com` - HTTP(s), 60s.
* `https://hermes.sreeramkr.com` - HTTP(s). It sits behind Access; create an
  Access service token for the monitor and send `CF-Access-Client-Id` and
  `CF-Access-Client-Secret` headers.
* A Push monitor for the Hermes snapshot, interval slightly over 6h (for
  example 7h). The OCI backup cron can call the push URL later; until then the
  monitor is not wired and will alert.

Keep the status page behind Access for now. To publish it, add a second tunnel
route/DNS name that is not Access-gated; the dashboard would then rely on
Uptime Kuma's own login.

## Updates

Image tags are pinned in `docker-compose.yml`. Bump the tag in a commit, then run
the workflow. The monthly cron (`/etc/cron.d/uptime-kuma`, 5th at 03:05) pulls the
pinned images, upgrades the OS and reboots.

## Limits and trade-offs

* No backup of Uptime Kuma's data. Rebuild = recreate monitors by hand.
* Monitor definitions are UI state, not code. This host is not declarative.
* The VM identity has no IAM roles; the host needs no Google Cloud API access.
* Uptime Kuma 2.x default image runs as root; the data volume is root-owned.
* Avoid real-browser monitors (the Chromium ones). The e2-micro has 1 GB RAM;
  HTTP checks and push monitors are cheap, a headless browser is not.

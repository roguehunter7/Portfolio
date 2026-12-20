# Sreeram K R | Portfolio

A live case study in free-tier cloud infrastructure. A static portfolio on Cloudflare Pages, a Hermes
assistant and an independent Uptime Kuma monitor on two free-tier boxes, no open ports anywhere, and
**$0/month**.

## Quick links

- Live site: https://sreeramkr.com
- The full story, every phase with architecture diagrams: https://sreeramkr.com/archive
- Resume (HTML): https://sreeramkr.com/resume.html
- Resume (PDF): https://sreeramkr.com/resume.pdf
- Status: https://status.sreeramkr.com (public; admin at /dashboard)

## What this repo is

The site started on one hand-built VM and moved through nine phases: a GitOps polling loop that redeployed
on every commit, a serverless rebuild that cost more than it was worth, a retreat to a single VM with no open
ports, a move to the edge, and finally two free-tier boxes running an assistant and a monitor. The reversals are
part of the story, so they stayed in.

The Oracle box does the work: Ubuntu 24.04, Hermes native under systemd, SSH and dashboard over the
Cloudflare Tunnel behind Access, six-hourly snapshots to OCI Object Storage. Full runbook in
`infra/oci/README.md`.

The GCP e2-micro is the independent monitor: one Uptime Kuma container and one cloudflared container,
both loopback, served at status.sreeramkr.com. The status page is public; admin lives at /dashboard behind
Uptime Kuma's login. It watches the site and the Oracle box, so a dead host cannot silently report itself
healthy. Runbook in `infra/uptime-kuma/README.md`.

The single source of truth for the story is the site's [`/archive`](https://sreeramkr.com/archive).
Each phase there has its own architecture diagram plus the *why* and *how* behind it, all grounded in the
commit history in this repository.

## Repository layout

```
site/                 Static site (Cloudflare Pages): index.html, archive.html, resume.html, assets/,
                      plus _worker.js (same-origin live-status proxy for /api/status)
infra/                Terraform for GCP (main.tf) + Oracle (oci/) + Uptime Kuma monitor stack
infra/hermes/         Hermes Agent model config (every call runs DeepSeek v4-flash)
infra/oci/            Ubuntu 24.04 Hermes host: Terraform, cloud-init, runbook
infra/uptime-kuma/    Monitor host: docker-compose.yml + runbook
scripts/              provision.sh (first boot), maintenance.sh (monthly),
                      hermes-backup.sh / hermes-restore.sh (OCI snapshots),
                      check-cloud-init.py (CI guard), render-pdf.sh
tools/                og-source.html (source for the 1200x630 social card) and diagrams/ (Archify
                      specs; only phase 8 has one, the rest were generated ad hoc)
resume.json           Master resume data (machine-readable, long-form)
.github/workflows/    Deploy (Pages), OCI Provision, Monitor Setup (all manual dispatch)
```

## Deploying

The site is static and deployed to Cloudflare Pages:

```bash
bash scripts/render-pdf.sh site/resume.html site/resume.pdf   # render the ATS-safe PDF
npx wrangler pages deploy site --project-name=portfolio
```

## License

MIT.

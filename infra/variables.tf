# --- Secrets (injected by CI from GitHub secrets) ---------------------------

variable "cloudflare_tunnel_token" {
  description = "Tunnel token (secret CLOUDFLARE_TUNNEL_TOKEN_MONITOR). Rendered into the VM startup script, which writes it to a 0600 .env for the cloudflared container. Also lands in Terraform state and instance metadata; both are private to this project."
  type        = string
  sensitive   = true
}

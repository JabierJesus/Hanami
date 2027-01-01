# Hanami sandbox webhook tunnel

This tunnel is intentionally restricted to the Klap webhook route. It does not
proxy the storefront, admin pages, or any other local path.

1. Create a disposable Cloudflare Tunnel in the sandbox Cloudflare account.
2. Copy its generated credentials JSON to the local `.cloudflared` directory.
3. Replace the two placeholders in `hanami-sandbox.yml` locally only.
4. Set `KLAP_WEBHOOK_BASE_URL=https://<sandbox-hostname>` in the ignored
   `.env.local.staging` file. Set `KLAP_RETURN_BASE_URL` separately to the
   browser return origin (for local testing, `http://127.0.0.1:3000`).
5. Run `cloudflared tunnel --config cloudflared/hanami-sandbox.yml run`.

The config has an explicit `404` catch-all so accidental access to any other
Hanami route is not forwarded through the tunnel.

#!/usr/bin/env bash
# init-ssl.sh — Run ONCE on the VM to issue the initial Let's Encrypt certificate.
#
# Prerequisites:
#   - vm-setup.sh has already been run (Docker + repo are in place)
#   - DNS A record for wildleague.org (and www) points to this VM's IP
#   - Ports 80 and 443 are open in the firewall
#   - CERTBOT_EMAIL is set in the environment or passed as an argument
#
# Usage:
#   CERTBOT_EMAIL=you@example.com bash scripts/init-ssl.sh
#   # or
#   bash scripts/init-ssl.sh you@example.com

set -euo pipefail

DEPLOY_PATH="${DEPLOY_PATH:-/opt/wildleague/backend}"
DOMAIN="wildleague.org"
EMAIL="${1:-${CERTBOT_EMAIL:?Set CERTBOT_EMAIL env var or pass email as first argument}}"

info()  { echo "[INFO]  $*"; }
error() { echo "[ERROR] $*" >&2; exit 1; }

cd "$DEPLOY_PATH"

# ── 1. Download recommended TLS params from certbot (needed before nginx starts) ─
CONF_DIR="data/certbot/conf"
mkdir -p "$CONF_DIR"

if [ ! -f "$CONF_DIR/options-ssl-nginx.conf" ]; then
	info "Downloading TLS parameters..."
	curl -fsSL https://raw.githubusercontent.com/certbot/certbot/master/certbot-nginx/certbot_nginx/_internal/tls_configs/options-ssl-nginx.conf \
		> "$CONF_DIR/options-ssl-nginx.conf"
	curl -fsSL https://raw.githubusercontent.com/certbot/certbot/master/certbot/certbot/ssl-dhparams.pem \
		> "$CONF_DIR/ssl-dhparams.pem"
fi

# ── 2. Create temporary self-signed cert so nginx can start ──────────────────────
LIVE_DIR="$CONF_DIR/live/$DOMAIN"
if [ ! -f "$LIVE_DIR/fullchain.pem" ]; then
	info "Creating temporary self-signed certificate..."
	mkdir -p "$LIVE_DIR"
	docker run --rm \
		-v "$(pwd)/$CONF_DIR:/etc/letsencrypt" \
		certbot/certbot \
		certonly --non-interactive \
		--staging \
		--standalone \
		--domain "$DOMAIN" \
		--email "$EMAIL" \
		--agree-tos \
		--no-eff-email 2>/dev/null || true

	# Fallback: plain openssl stub if certbot staging also fails (e.g. DNS not ready)
	if [ ! -f "$LIVE_DIR/fullchain.pem" ]; then
		openssl req -x509 -nodes -newkey rsa:2048 -days 1 \
			-keyout "$LIVE_DIR/privkey.pem" \
			-out "$LIVE_DIR/fullchain.pem" \
			-subj "/CN=$DOMAIN" 2>/dev/null
		cp "$LIVE_DIR/fullchain.pem" "$LIVE_DIR/chain.pem"
	fi
fi

# ── 3. Start nginx (using stub cert) ─────────────────────────────────────────────
info "Starting nginx..."
docker compose up -d nginx

# Give nginx a moment to bind the port
sleep 3

# ── 4. Obtain real certificate via webroot challenge ─────────────────────────────
info "Requesting Let's Encrypt certificate for $DOMAIN and www.$DOMAIN..."
docker compose run --rm certbot certonly \
	--webroot \
	--webroot-path=/var/www/certbot \
	--email "$EMAIL" \
	--agree-tos \
	--no-eff-email \
	--force-renewal \
	-d "$DOMAIN" \
	-d "www.$DOMAIN"

# ── 5. Reload nginx with real cert ───────────────────────────────────────────────
info "Reloading nginx..."
docker compose exec nginx nginx -s reload

# ── 6. Bring up remaining services ───────────────────────────────────────────────
info "Starting all services..."
docker compose up -d

info ""
info "SSL setup complete. Certificate will auto-renew every 12 hours via the certbot container."
info "Test renewal with: docker compose run --rm certbot renew --dry-run"

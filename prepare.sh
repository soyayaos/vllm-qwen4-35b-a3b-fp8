#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

ENV_FILE=${ENV_FILE:-.env}
HOST_PORT=${HOST_PORT:-42424}
VLLM_PORT=${VLLM_PORT:-8000}
NAME=${NAME:-vllm-qwen4-35b-a3b-fp8}
NGINX_CONF=/etc/nginx/conf.d/$NAME.conf

SUDO=
[ "$(id -u)" -eq 0 ] || SUDO=sudo

die() { echo "Error: $*" >&2; exit 1; }

[[ $HOST_PORT =~ ^[0-9]+$ && $VLLM_PORT =~ ^[0-9]+$ ]] || die "HOST_PORT and VLLM_PORT must be numbers"

env_get() { sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1; }
env_set() {
    { grep -v "^$1=" "$ENV_FILE" || true; printf '%s=%s\n' "$1" "$2"; } > "$ENV_FILE.tmp"
    mv "$ENV_FILE.tmp" "$ENV_FILE"
}
ask() {
    local reply
    if [ -n "${2:-}" ]; then
        read -rs -p "$1" reply || die "no input (run make prepare in a terminal)"
        echo >&2
    else
        read -r -p "$1" reply || die "no input (run make prepare in a terminal)"
    fi
    printf '%s' "$reply"
}
behind_cloudflare() {
    local trace
    trace=$(curl -s -L --max-time 8 "http://$1/cdn-cgi/trace" 2> /dev/null || true)
    grep -q '^colo=' <<< "$trace"
}
ufw_blocks() {
    local status
    status=$($SUDO ufw status verbose 2> /dev/null) || return 1
    grep -q '^Status: active' <<< "$status" &&
        grep -qE '^Default: (deny|reject) \(incoming\)' <<< "$status" &&
        ! grep -qE "^(([0-9]+,)*$1(,[0-9]+)*(/tcp)?|${2:-$1})( \(v6\))?[[:space:]]+ALLOW" <<< "$status"
}

umask 077
[ -f "$ENV_FILE" ] || { : > "$ENV_FILE"; echo "Creating $ENV_FILE"; }

if [ -z "$(env_get VLLM_API_KEY)" ]; then
    key=$(openssl rand -hex 32)
    [ -n "$key" ] || die "openssl failed to generate VLLM_API_KEY"
    env_set VLLM_API_KEY "$key"
    echo "Generated VLLM_API_KEY"
fi
[ -n "$(env_get HF_XET_HIGH_PERFORMANCE)" ] || env_set HF_XET_HIGH_PERFORMANCE 1
[ -n "$(env_get VLLM_USE_RUST_FRONTEND)" ] || env_set VLLM_USE_RUST_FRONTEND 0

if [ -z "$(env_get HF_TOKEN)" ]; then
    hf_token=$(ask "Hugging Face token (input hidden, Enter to skip): " hidden)
    env_set HF_TOKEN "$hf_token"
fi

domain=$(env_get DOMAIN)
[ -n "$domain" ] || domain=$(ask "Domain for the API (its DNS A record must point to this server): ")
domain=${domain,,}
[[ $domain =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]] || die "invalid domain: '$domain'"
env_set DOMAIN "$domain"

if behind_cloudflare "$domain"; then
    die "$domain is proxied by Cloudflare (orange cloud). Let's Encrypt and port $HOST_PORT do not work through the proxy:
switch its DNS record to \"DNS only\" (grey cloud), wait a few minutes and re-run make prepare"
fi

missing=()
command -v nginx > /dev/null || [ -x /usr/sbin/nginx ] || missing+=(nginx)
command -v certbot > /dev/null || missing+=(certbot)
if [ ${#missing[@]} -gt 0 ]; then
    echo "Installing: ${missing[*]}"
    $SUDO apt-get update -q
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${missing[@]}"
fi

if command -v docker > /dev/null && docker ps -a --format '{{.Names}}' | grep -qx "$NAME-nginx"; then
    echo "Removing old nginx container $NAME-nginx"
    docker rm -f "$NAME-nginx" > /dev/null
fi

if $SUDO test -f "/etc/letsencrypt/live/$domain/fullchain.pem"; then
    echo "Certificate for $domain already exists"
else
    if ufw_blocks 80 'Nginx (HTTP|Full)'; then
        die "ufw blocks port 80, Let's Encrypt needs it for issuing and renewing the certificate: sudo ufw allow 80/tcp"
    fi
    echo "Requesting certificate for $domain (nginx is stopped for a few seconds)"
    $SUDO certbot certonly --standalone -d "$domain" \
        --non-interactive --agree-tos --register-unsafely-without-email \
        --pre-hook "systemctl stop nginx" --post-hook "systemctl start nginx"
fi

sed -e "s/__DOMAIN__/$domain/g" \
    -e "s/__HOST_PORT__/$HOST_PORT/g" \
    -e "s/__VLLM_PORT__/$VLLM_PORT/g" \
    nginx.conf | $SUDO tee "$NGINX_CONF" > /dev/null
echo "Wrote $NGINX_CONF"
$SUDO nginx -t
$SUDO systemctl enable --now nginx
$SUDO systemctl reload nginx

code=
for _ in 1 2 3 4 5; do
    code=$(curl -sk -o /dev/null -w '%{http_code}' --resolve "$domain:$HOST_PORT:127.0.0.1" \
        "https://$domain:$HOST_PORT/" || true)
    [ "$code" = 404 ] && break
    sleep 1
done
[ "$code" = 404 ] || die "nginx does not answer on https://$domain:$HOST_PORT (got '$code'; see: journalctl -u nginx)"

if ufw_blocks "$HOST_PORT"; then
    echo "Note: ufw blocks port $HOST_PORT for clients: sudo ufw allow $HOST_PORT/tcp"
    echo "      (or only from one address: sudo ufw allow from <IP> to any port $HOST_PORT proto tcp)"
fi

echo
echo "Ready: https://$domain:$HOST_PORT/v1  (API key: VLLM_API_KEY in $ENV_FILE)"
echo "Next:  make start"

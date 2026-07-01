# Caddy with the Cloudflare DNS plugin compiled in. The stock caddy:2-alpine
# image has no DNS providers, so it can't solve ACME DNS-01 challenges. We need
# DNS-01 because the home connection may not expose port 80 for http-01.
FROM caddy:2-builder-alpine AS builder
RUN xcaddy build \
    --with github.com/caddy-dns/cloudflare

FROM caddy:2-alpine
COPY --from=builder /usr/bin/caddy /usr/bin/caddy

# Stalwart Mail + Cypht webmail (Flux app)

Copy-ready Flux app for the cloudlab repo (e.g. into `gitops/apps/stalwart/`).
Deploys [Stalwart](https://stalw.art/) + [Cypht](https://cypht.org/) webmail from
the `mail-stack` Helm chart, exposed via Gateway API (Istio). Same layout as the
`actual` app, plus L4 routing for the mail protocols.

> The Helm chart is **not** in this folder — it lives in the `mail-on-azure` repo
> at `charts/mail-stack` and is pulled by `stalwart-gitrepo.yaml`. You only copy
> this folder; do not copy the chart.

## How to use in cloudlab

1. Copy this folder to `gitops/apps/stalwart/` in cloudlab.
2. Make sure your top-level Flux `Kustomization` includes `apps/stalwart` (or that
   `apps` is reconciled recursively, as with the other apps).
3. Create the recovery-admin Secret (below) — it is intentionally not committed.
4. Edit hostnames in `stalwart-helmrelease.yaml` + `stalwart-httproute.yaml` to
   your domain, and point DNS (below).
5. Commit & push. Flux reconciles: `GitRepository` → `HelmRelease` → workloads.

## Prerequisites (cloudlab cluster)

- Gateway API CRDs **including `TCPRoute` (`v1alpha2`)** — the *experimental*
  channel, not standard. Install the experimental CRD set.
- Istio as the `istio` GatewayClass.
- The shared `gateway`/`istio-system` must allow HTTPRoutes from the `stalwart`
  namespace, and serve a cert covering `webmail.<domain>`.
- A LoadBalancer provider (MetalLB / Cilium / cloud) for `stalwart-gateway`.
- `local-path` StorageClass (or edit `stalwart-pvc.yaml`).

## Recovery-admin Secret (create out-of-band)

The HelmRelease references `existingSecret: stalwart-recovery-admin`. Create it
with SOPS or a sealed secret (never commit plaintext), key
`STALWART_RECOVERY_ADMIN=admin:<password>`:

```sh
kubectl -n stalwart create secret generic stalwart-recovery-admin \
  --from-literal=STALWART_RECOVERY_ADMIN='admin:CHANGE-ME-long-random' \
  --dry-run=client -o yaml | sops -e /dev/stdin > stalwart-recovery-admin.sops.yaml
# add it to kustomization.yaml (under your SOPS-decrypting Kustomization)
```

## Routing

| Traffic | Gateway | How |
|---------|---------|-----|
| SMTP 25 / submissions 465 / submission 587 / IMAPS 993 / JMAP+admin 443 | dedicated `stalwart-gateway` | TCP passthrough; **Stalwart terminates its own TLS** (ACME DNS-01) |
| Webmail `https://webmail.<domain>` | shared `gateway`/`istio-system` | HTTPRoute; TLS terminated by your ingress cert |

Istio materializes `stalwart-gateway` as LoadBalancer Service
`stalwart-gateway-istio`. **Point `mail.<domain>` (and the MX) at that IP**; pin
it via `spec.addresses` in `stalwart-gateway.yaml` if your LB supports it.

## First-boot wizard

Stalwart boots in **bootstrap mode**; listeners come up only after the wizard
(on `:8080`, intentionally not exposed):

```sh
kubectl -n stalwart port-forward deploy/stalwart 8080:8080
# open http://localhost:8080/admin  (login: admin / your recovery password)
```

| Section    | Setting |
|------------|---------|
| Data store | RocksDB at `/opt/stalwart/data` |
| Blob store | Filesystem at `/opt/stalwart/blobs` |
| TLS / ACME | Let's Encrypt, **DNS-01 → Cloudflare**, host `mail.<domain>` |
| Listeners  | smtp/25, submissions/465, submission/587, imaps/993, https/443 |
| Domains    | add `<domain>`; generate DKIM |
| Outbound   | Brevo relay `smtp-relay.brevo.com:587`, STARTTLS, PLAIN |

## DNS (Cloudflare, grey-cloud)

- `mail.<domain>` A → `stalwart-gateway-istio` LB IP
- `<domain>` MX 10 → `mail.<domain>.`
- `webmail.<domain>` A → shared gateway/ingress IP
- SPF `include:spf.brevo.com`, Stalwart + Brevo DKIM, DMARC

## Gotchas

- **`STALWART_RECOVERY_ADMIN` shadows the real `admin`** for IMAP/JMAP until you
  remove the secret ref and restart (do this after creating real accounts).
- **Cypht login username is the bare local-part** (`admin`), not the full address.
- **Cypht → Stalwart** uses `mail.<domain>` (so Stalwart's cert validates); the
  pod needs to reach it via LB hairpin or a `cypht.hostAliases` mapping.
- **Inbound port 25** must actually reach the cluster LB IP to receive mail.

## Files

| File | Purpose |
|------|---------|
| `namespace.yaml` | `stalwart` namespace |
| `stalwart-pvc.yaml` | `stalwart-data` + `cypht-data` PVCs |
| `stalwart-gitrepo.yaml` | Flux GitRepository (chart source = mail-on-azure repo) |
| `stalwart-helmrelease.yaml` | HelmRelease (mail-stack chart + values) |
| `stalwart-gateway.yaml` | Dedicated L4 Istio Gateway for mail ports |
| `stalwart-tcproutes.yaml` | TCPRoutes: mail ports → Stalwart |
| `stalwart-httproute.yaml` | HTTPRoute: webmail → shared gateway |

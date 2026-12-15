# Secret rotation

Runbook for rotating the credentials this stack holds or originates. The
authoritative list is `variables.tf` (inputs), `runtime-secrets.tf` (which
inputs go to the runtime secrets vault), `rotation-tracking.tf` (which inputs
get a rotation timestamp) and this repo's `catalog-info.yaml`
(one Backstage `Resource` per credential, with its source variable and
consumers; metadata only, never values). Start there if a name below does not
match.

Credentials fall into six classes, each with its own procedure:

| Class | Examples | Rotated by |
|---|---|---|
| [Runtime secrets (Vault)](#runtime-secrets-vault) | Discord bot token, vendor API keys, VPN keys, Eastbay, Grafana admin, Backstage, hathor, the Cloudflare token for cert-manager and external-dns | Mint at the vendor, edit the input, re-apply this stack: a new Vault secret version, no CI run |
| [Operator-rotated secrets](#operator-rotated-secrets) | Discord management token, GitLab token, the hathor URL token (for `infra/`), SSH key | Mint at the vendor, edit the input, re-apply this stack |
| [GitHub App private keys](#github-app-private-keys) | `tnoff-terraform`, `tnoff-ci`, `tnoff-flux`, `tnoff-backstage` | New key in the App settings, edit the input, re-apply |
| [OCI keys generated here](#oci-keys-generated-by-this-stack) | `terraform-admin`, `mcp-readonly-bot` | `terraform apply -replace` |
| [Token-exchange apps](#token-exchange-apps) | `terraform-oidc-spike-exchange` (the in-cluster `k8s-workload-exchange` moved to tnoff/terraform) | Deactivate, then `apply -replace`, then apply `trust/` |
| [Slot-managed credentials](#credentials-rotated-elsewhere) | OCI API keys (`cluster-autoscaler`, `oidc-jwks-publisher`, `eso-reader`), Discord webhooks | Generation flags in the `terraform` repo |

## How a rotation reaches consumers

There are two paths. Application runtime secrets (the ones that become
Kubernetes Secrets) go through OCI Vault and External Secrets Operator; see
[Runtime secrets (Vault)](#runtime-secrets-vault). Everything CI itself needs
goes through the push described here.

1. You change an input and `terraform apply` here (locally; this stack is
   never applied by CI).
2. The apply rewrites the values pushed to the `terraform` repo's GitHub
   Actions secrets and variables (`TF_VAR_*`, plus `OCI_*`), and `bin/tf` then
   refreshes the generated `.envrc` in KeePass. See [infra-bootstrap.md](infra-bootstrap.md) for
   the mechanism.
3. For an operator-rotated input, `rotation-tracking.tf` replaces the matching
   `terraform_data.<name>_version` (its trigger is the sha256 of the value) and
   so re-stamps `time_static.<name>_rotated_at`. `runtime-secrets.tf` writes
   that stamp to the runtime secrets vault as `rotation_<name>`, so the
   rotation is a new secret version, and the secret-age tracker's Vault reader
   ages it by that version's creation time. (Nothing reads the stamp's value; it is
   written only so a rotation creates a version. The old `layer-1-rotation-ledger`
   ConfigMap is retired.) No manual bookkeeping is needed.
4. The workload stacks pick the new value up only when they next **apply**.
   `terraform`'s `apply.yml` runs a stack only if files under that stack's
   directory changed (or repo-wide files such as `root.hcl`, `ci/` or
   `.github/` changed), so a rotation that does not touch `apps/` or `infra/`
   does not re-render anything. Land a trivial change under the consuming
   stack (a comment on the relevant resource) so CI applies it.
5. In-cluster consumers read a Secret as an environment variable, so the pod
   must restart to see it. Deployments annotated for Reloader roll on their
   own; otherwise `kubectl rollout restart`.

Run applies from a clean checkout of `main`. Back up the local state file
first if you are changing anything destructive.

## Runtime secrets (Vault)

The values that exist only to become Kubernetes Secrets are not pushed to CI.
`runtime-secrets.tf` writes each one to the runtime secrets vault as an
`oci_vault_secret` named after its input (renaming is breaking), and
External Secrets Operator (ESO) syncs it into the Secret the pod already
mounts. The ExternalSecret for each lives next to its app in `tnoff/docker-apps`
(`creationPolicy: Merge`, `deletionPolicy: Retain`, `refreshInterval: 1h`).

| Input (= Vault secret name) | Source | Secret it ends up in |
|---|---|---|
| `discord_bot_token` | Discord developer portal, live application bot | `discord-bot-token` |
| `discord_spotify_client_id`, `discord_spotify_client_secret`, `discord_youtube_api_key` | Spotify dashboard; Google Cloud console | `discord-search-creds` |
| `discord_vpn_private_key`, `discord_vpn_addresses` | Self-generated WireGuard key (Mullvad holds only the public half) and the `Address` (CIDR) Mullvad assigned to that device; replace them together | `discord-vpn-key` (`WIREGUARD_PRIVATE_KEY`, `WIREGUARD_ADDRESSES`) |
| `openweather_api_key` | OpenWeather | `mirror-openweather-key` in each mirror namespace |
| `bart_api_key` | 511.org | `mirror-bart-key` in mirror-concord |
| `five11_api_key` | 511.org (api.511.org token) | `mirror-511-key` in mirror-dublin and mirror-sanjose |
| `eastbay_contact_email`, `eastbay_contact_number`, `eastbay_email_host_user`, `eastbay_email_host_password`, `eastbay_flask_secret_key` | Business details; SMTP account; `python -c 'import secrets; print(secrets.token_hex(32))'`. Enter them plain | `eastbay-website-creds` |
| `grafana_admin_user`, `grafana_admin_password` | Chosen by the operator. Enter them plain | `grafana-admin-creds` (see caveat) |
| `backstage_app_id`, `backstage_app_client_id`, `backstage_app_private_key_pem` (from the `backstage_app_private_key_b64` input, stored decoded) | The tnoff-backstage App settings | `backstage-github-app-credentials` (`private-key.pem` is mounted as a file) |
| `public_probe_dispatcher_app_id`, `public_probe_dispatcher_app_private_key_pem` (from the `public_probe_dispatcher_app_private_key_b64` input, stored decoded) | The dispatcher App's settings (Actions: write only) | `public-probe-dispatcher` in `monitoring` (`PRIVATE_KEY` is mounted as a file) |
| `backstage_mcp_token` | `openssl rand -hex 24` | `backstage-mcp-token` |
| `hathor_vpn_private_key`, `hathor_vpn_addresses`, `hathor_vpn_server_hostnames` | A **new** Mullvad WireGuard device (mullvad.net/en/account/wireguard-config; never the discord device's): `PrivateKey` and `Address` from the same file, replaced together. The hostnames are a comma-separated list of Mullvad WireGuard servers that exist in gluetun's server list | `hathor-vpn-key` |
| `hathor_url_token` | `openssl rand -hex 32`. The only auth on the hathor endpoint; rotate on any leak. **Dual-use**: also pushed to CI as `TF_VAR_hathor_url_token` because `infra/` reads it | `hathor-url-token` |
| `hathor_google_api_key`, `hathor_twitch_client_id`, `hathor_twitch_client_secret` | Google Cloud console (YouTube Data API v3); dev.twitch.tv console | `hathor-api-keys` |
| `hathor_youtube_cookies_b64` (stored decoded as `hathor_youtube_cookies_txt`) | A Netscape-format cookies file stripped to YouTube only (`scripts/filter_cookies.py cookies.txt --b64` in tnoff/docker-apps, which also prints the one-line base64; a raw browser export holds a login for every site). Expires; replace regularly | `hathor-youtube-cookies` |
| `cloudflare_api_token` | Cloudflare dashboard, one token with Zone:DNS:Edit + Zone:Zone:Read on both zones. Vault only (`terraform/dns` is gone, tnoff/terraform#377) | `cloudflare-api-key` in cert-manager and `external-dns-cloudflare` in kube-system (external-dns). Verify with `tokens/verify` and a TXT write/delete before applying (see the Caveats below) |

Procedure:

1. Mint the new value at its source.
2. Set the new value in your private env file (or the matching `TF_VAR_*`) and
   re-source it.
3. `terraform plan` in this repo. Expect the matching
   `oci_vault_secret.runtime["<name>"]` to update in place (a new secret
   version). Nothing under `github_actions_secret` changes for these inputs.
   Then `terraform apply`.
4. Wait for ESO: the ExternalSecret refreshes within its 1h interval. To force
   it now, annotate it (`kubectl -n <ns> annotate externalsecret <name>
   force-sync=$(date +%s) --overwrite`). `kubectl -n <ns> get externalsecret`
   should show `SecretSynced` and a fresh *last sync*.
5. Pods that read the Secret as environment variables must restart.
   Deployments annotated for Reloader (the Discord gateway and dispatcher,
   mirror, backstage, eastbay) roll on their own; otherwise
   `kubectl rollout restart`.
6. Revoke the old value at its source.

No `apps/` apply is involved and no `*_rotated_at` is stamped. The secret-age
tracker (`ENABLE_VAULT_READER=true`) reads each secret's age from its Vault
secret version, so a rotation shows up there as soon as the version exists.

Caveats:

- **A broken ExternalSecret keeps the old value.** The Kubernetes Secret
  persists with its last good data (`deletionPolicy: Retain`), so a failed sync
  does not break running pods, but a rotation will not arrive. Two Grafana
  alerts cover it: `ExternalSecret or Store Not Ready` and `No ExternalSecret
  Reporting Ready`.
- **Reloader restarts on any data change.** A wrong value in Vault rolls the
  gateway and dispatcher onto a bad token. Check the value before applying.
- **Grafana admin credentials** are only read by Grafana when it first
  initialises its database. Changing them updates the Kubernetes Secret but
  not the live admin account; a real rotation also needs the Grafana UI, API or
  `grafana-cli`.
- **`cloudflare_api_token`** feeds cert-manager and external-dns, and
  Let's Encrypt reuses a validated authorization for about 30 days, so a renewal
  will not exercise a new token on demand. Before step 3, and again after
  both ExternalSecrets (`cloudflare-api-key` and `external-dns-cloudflare`) have
  synced, prove it against both zones. external-dns reads the token as an
  environment variable, so it only picks up the new value when its pod restarts:
  `kubectl -n kube-system rollout restart deploy/external-dns`, then check its
  logs show `All records are already up to date` and no Cloudflare errors. This writes one TXT record and deletes it; `TOKEN` is the new value:

  ```bash
  curl -s -H "Authorization: Bearer $TOKEN" https://api.cloudflare.com/client/v4/user/tokens/verify | jq '.result.status'   # "active"
  for Z in tyler-north.com eastbaymassageandlymph.com; do
    ZONE=$(curl -s -H "Authorization: Bearer $TOKEN" "https://api.cloudflare.com/client/v4/zones?name=$Z" | jq -r '.result[0].id')
    REC=$(curl -s -X POST -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
      "https://api.cloudflare.com/client/v4/zones/$ZONE/dns_records" \
      --data "{\"type\":\"TXT\",\"name\":\"_token-check.$Z\",\"content\":\"token-check\",\"ttl\":120}" | jq -r '.result.id')
    curl -s -X DELETE -H "Authorization: Bearer $TOKEN" "https://api.cloudflare.com/client/v4/zones/$ZONE/dns_records/$REC" | jq '.success'   # true
  done
  ```

  A failure at the zone step means Zone:Zone:Read is missing; at the record
  step, Zone:DNS:Edit.
- **Adding a runtime secret** is a code change, not a rotation: add the input to
  `variables.tf`, add an entry to `local.runtime_secrets` in `runtime-secrets.tf`,
  apply here, then add an ExternalSecret next to the app in tnoff/docker-apps. To
  move an existing terraform-managed Secret across without a gap, see
  tnoff/terraform's `docs/runtime-secrets.md`.

## Operator-rotated secrets

What is still pushed to `terraform`'s CI: values a CI job itself needs. Every
variable below is an input (set it via `TF_VAR_<name>` or a gitignored
`terraform.tfvars`), pushed to `terraform`'s CI, and rotation-tracked. The
consumer column names the stack that uses it. Application runtime secrets are
not here; see [Runtime secrets (Vault)](#runtime-secrets-vault).

| Input | Source | Consumer |
|---|---|---|
| `discord_management_token` | Discord developer portal, separate bot application | `discord/` provider (CI only) |
| `cloudflare_api_token` | Cloudflare dashboard, one token with Zone:DNS:Edit + Zone:Zone:Read on both zones | cert-manager and external-dns, through the runtime vault (see [Runtime secrets (Vault)](#runtime-secrets-vault), which has the verification steps) |
| `hathor_url_token` | `openssl rand -hex 32` | `infra/` (the `HATHOR_TOKEN` repo secret) in CI. Also written to Vault for the hathor pods |
| `gitlab_api_key` | GitLab personal access token, scope `api` (admin user) | `infra/` GitLab provider (CI only) |
| *(none: `GITLAB_MIRROR_TOKEN`)* | Not an operator input. `terraform/infra` mints it for the `tnoff-ci` service account (`read_api` + `write_repository`, 90 days) and writes it to the `github-workflows` repo; it re-mints itself when an apply runs in its last 14 days. See [fleet-mirror](https://github.com/tnoff/github-workflows/blob/main/docs/fleet-mirror.md). Verify with `gh workflow run fleet-mirror.yml --repo tnoff/github-workflows -f dry_run=true` | `github-workflows` Actions secret |
| `ssh_public_key` | `ssh-keygen` | `oci/` OKE node cloud-init |

Procedure:

1. Mint the new value at its source.
2. Set the new value in your private env file (or the matching `TF_VAR_*`) and
   re-source it.
3. `terraform plan` in this repo. Expect the `terraform_data.<name>_version`
   and `time_static.<name>_rotated_at` for that input to be replaced, and
   the corresponding `github_actions_secret.terraform["TF_VAR_<name>"]` to
   update in place. Then `terraform apply`.
4. Confirm it landed: `gh secret list --repo tnoff/terraform` shows a fresh
   *updated* time for `TF_VAR_<name>`, and the `rotation_<name>` secret in the
   runtime secrets vault has a new version (see
   [Rotation stamps](#rotation-stamps)). The `*_rotated_at` timestamps are no
   longer pushed to `terraform` as variables; only the `tnoff-flux` key's still
   goes out, to the bootstrap Environments.
5. Land a trivial change under the consuming stack's directory (see
   [How a rotation reaches consumers](#how-a-rotation-reaches-consumers)) and
   confirm `apply:<stack>` succeeded.
6. Revoke the old value at its source.

Caveats:

- **`ssh_public_key`** only affects newly created nodes. Existing nodes keep
  the old authorised key until the node pool is cycled (see the node pool cycle
  runbook in the docker-apps TechDocs).
- **`hathor_url_token`** is dual-use: one input,
  two destinations (CI and Vault). Rotating it updates both in the same
  apply, but the cluster copy then follows the Vault path (ESO refresh and pod
  restart) while CI picks it up on its next apply.
- **`discord_management_token` and the bot token** are two different bot
  applications; never point `terraform/discord` at the live bot's token (see
  [AGENTS.md](AGENTS.md#two-discord-bot-tokens-not-one)).

### Rotation stamps

Credentials that never become a Kubernetes Secret (the admin-only ones above)
have no Vault secret of their own to age. For each, `runtime-secrets.tf` writes
a `rotation_<name>` secret whose value is the `time_static.<name>_rotated_at`
stamp from `rotation-tracking.tf`. The value is not sensitive and nothing reads
it: a rotation replaces the stamp, which creates a new secret version, and the
secret-age tracker ages the credential by that version's creation time.

| Vault secret | Credential |
|---|---|
| `rotation_discord_management_token` | `discord_management_token` |
| `rotation_gitlab_api_key` | `gitlab_api_key` |
| `rotation_ssh_public_key` | `ssh_public_key` |
| `rotation_ci_app_private_key` | `tnoff-ci` App key |
| `rotation_changelog_app_private_key` | Changelog App key |
| `rotation_terraform_app_private_key` | `tnoff-terraform` App key |
| `rotation_oidc_exchange_client_secret` | token-exchange app client secret |

A new operator-rotated input needs a stamp in `rotation-tracking.tf` and a
`rotation_<name>` entry in `runtime-secrets.tf`, or the tracker will not see it.

## GitHub App private keys

Seven Apps, deliberately separate so each has its own blast radius.

| Input | App | Where it ends up |
|---|---|---|
| `terraform_app_private_key_b64` | `tnoff-terraform` (repo admin) | This stack's own GitHub provider; `terraform`'s CI (`infra/` provider) |
| `ci_app_private_key_b64` | `tnoff-ci` (Contents + Workflows write; installed on selected repos, not `terraform` or `terraform-admin`; no ruleset bypass) | `CI_APP_PRIVATE_KEY` Actions secret in every repo it is installed on |
| `changelog_app_private_key_b64` | changelog App (Contents write only; the only ruleset bypass actor) | `CHANGELOG_APP_PRIVATE_KEY` Actions secret on the repos that run `assemble-changelog` only |
| `renovate_app_private_key_b64` | The Renovate App (repo-scoped: installed on `terraform` and `terraform-admin` only; no ruleset bypass) | `RENOVATE_APP_PRIVATE_KEY` Actions secret on `terraform` (stored decoded). `terraform-admin`'s own copy is hand-set, see below |
| `flux_app_private_key_b64` | `tnoff-flux` (Contents read on `docker-apps`) | `bootstrap/`: the `.envrc` locally and the `bootstrap-plan` / `bootstrap-apply` Environment secrets in CI (never a repo-level secret) |
| `backstage_app_private_key_b64` | `tnoff-backstage` (Contents + Metadata read) | The runtime secrets vault (stored decoded), then ESO -> `backstage-github-app-credentials` |
| `public_probe_dispatcher_app_private_key_b64` | The public-probe dispatcher App (Actions: write only, on the five repos it dispatches; deliberately not `tnoff-ci`, which is a ruleset bypass actor) | The runtime secrets vault (stored decoded), then ESO -> `public-probe-dispatcher` in `monitoring` |

The Renovate App is the one App with a copy this stack cannot manage: `terraform-admin`'s own `RENOVATE_APP_CLIENT_ID` and `RENOVATE_APP_PRIVATE_KEY` are hand-set (the bootstrap stack cannot own its own repo). `terraform`'s copy comes from the two `renovate_app_*` inputs, so one key rotation has two destinations.

Procedure:

1. In the App's settings (`https://github.com/settings/apps/<app>`) generate a
   new private key. Leave the old one active.
2. `base64 -w0 <downloaded>.pem` and set the matching `*_private_key_b64`
   input. Re-source, `terraform plan`, `terraform apply`.
3. Do the per-App step below, verify, then delete the old key in the App
   settings and shred the downloaded PEM.

Per-App steps:

- **`tnoff-terraform`:** the apply above updates `terraform`'s secret.
  Subsequent `infra/` runs authenticate with the new key. This App has no
  rotation timestamp in `rotation-tracking.tf`.
- **`tnoff-ci`:** every repo's `CI_APP_PRIVATE_KEY` is written by
  `terraform/infra`, so land a change under `infra/` for it to re-apply.
  Neither `terraform` nor this repo holds a copy: the App is not installed on
  either. Renovate on both runs as the repo-scoped Renovate App instead (below).
- **Renovate App:** the apply above updates `terraform`'s `RENOVATE_APP_PRIVATE_KEY`
  (and `RENOVATE_APP_CLIENT_ID`). `terraform-admin`'s own copy is hand-managed (the
  bootstrap stack cannot own its own repo), so set it too, from the same new key:

  ```bash
  gh secret set RENOVATE_APP_PRIVATE_KEY --repo tnoff/terraform-admin < key.pem
  ```
- **`tnoff-flux`:** apply this stack (it updates the Environment secrets), then run
  `terraform/bootstrap` (the CI `bootstrap` workflow, approving the apply); it rewrites the `flux-system-github-app`
  Secret. Check `flux get sources git flux-system` shows `Ready: True` with a
  recent update. Flux mints its own hourly tokens, so there is no expiry to
  chase.
- **`tnoff-backstage`:** applying this stack writes a new Vault secret version
  (`backstage_app_private_key_pem`); ESO syncs it within the hour, and the
  Backstage Deployment rolls via Reloader (restart it if it does not).
- **Public-probe dispatcher App:** applying this stack writes a new Vault secret version
  (`public_probe_dispatcher_app_private_key_pem`); ESO syncs it within the hour. Nothing restarts: the
  `smoke-public-dispatch` CronJob reads the mounted key on its next run (every 15 minutes), so generate the new
  key on the App, apply, wait for the sync, then delete the old key. Check the next run's log says it minted an
  installation token.

## OCI keys generated by this stack

This stack generates RSA key pairs, registers the public half with OCI and
exposes the private half as a sensitive output that `bin/tf` stores in KeePass.

| Key | Resource | Output |
|---|---|---|
| `terraform-admin` user | `tls_private_key.terraform_admin` | KeePass `generated/admin-key`; `OCI_API_KEY_B64` and `OCI_FINGERPRINT` in the `.envrc` there only (CI holds no OCI key since tnoff/terraform#135: every job signs in with its GitHub OIDC token) |
| `mcp-readonly-bot` user | `tls_private_key.mcp_readonly` | KeePass `generated/mcp-readonly-key` and a ready-made profile in `generated/mcp-readonly-oci-config` |

Rotate with a targeted replace:

```bash
terraform apply -replace=tls_private_key.terraform_admin
terraform apply -replace=tls_private_key.mcp_readonly
```

This is destroy-then-recreate, so there is a short window where the old key is
gone before the new one is live. For `terraform-admin`:

1. Make sure no `terraform` CI run is in flight.
2. Apply with `bin/tf apply`. The new fingerprint and PEM land in the KeePass `.envrc`
   and admin-key entries; they are no longer
   pushed to `terraform`'s Actions secrets (tnoff/terraform#135).
3. Nothing to re-source: `bin/tf-env` reads the fresh values from KeePass on every run
   (`OCI_FINGERPRINT` changed).
4. Verify: `oci iam api-key list --user-id <terraform-admin-user-ocid>` shows
   one fresh key, and a local `bin/tf plan` authenticates.

The CI identities and the in-cluster workloads have no key to rotate; the one stored secret on each
path is a token-exchange app's client secret. See [Token-exchange apps](#token-exchange-apps).

For `mcp-readonly-bot`, afterwards paste the regenerated
profile from the KeePass entry `generated/mcp-readonly-oci-config` into `~/.oci/config`
(and its PEM from `generated/mcp-readonly-key` to `~/.oci/mcp_readonly_api_key.pem`)
(and see the local OCI MCP setup in mcp-local).

KMS keys are never rotated here: re-keying would invalidate every state bucket.

### Minting a personal OCI API key by hand

Only for your own CLI profile or a throwaway key; service-user keys must flow
through terraform (a hand-uploaded key drifts from state).

```bash
openssl genrsa -out ~/.oci/oci_api_key.pem 2048 && chmod 600 ~/.oci/oci_api_key.pem
openssl rsa -pubout -in ~/.oci/oci_api_key.pem -out ~/.oci/oci_api_key_public.pem
# Fingerprint (matches the Console):
openssl rsa -pubout -outform DER -in ~/.oci/oci_api_key.pem 2>/dev/null \
  | openssl md5 -c | awk '{print $NF}'
```

Add the public key under User Settings -> API Keys in the Console, then set
`fingerprint=` and `key_file=` in `~/.oci/config`.

- The SDK's "append an extra line with `OCI_API_KEY`" warning is cosmetic.
  Silence it with `export SUPPRESS_LABEL_WARNING=True`, or append
  `OCI_API_KEY` as a line **after** the `-----END` footer of the private key
  only. Never label the public key: that changes its fingerprint.
- A new key can return `NotAuthenticated` for a call or two while IAM
  propagates it; do not re-mint on the first 401.

## Token-exchange apps

The one confidential Identity Domains app this stack holds, `terraform-oidc-spike-exchange`
(`oidc-exchange.tf`), is CI's own login: its client id and secret are the `OIDC_EXCHANGE_*` Actions
secrets every `terraform` job uses to get an OCI token. The secret is useless on its own: an exchange
also needs a GitHub OIDC token the `github-actions-oidc-spike` trust (tnoff/terraform `trust/`)
accepts. It stays here, not in CI, because if CI replaced it every job would fail to log in until the
new secret reached GitHub, and CI could not repair itself.

The in-cluster app, `k8s-workload-exchange`, moved to tnoff/terraform `trust/` next to the trust that
lists it; its rotation runbook is in
[Rotating the exchange app](https://github.com/tnoff/terraform/blob/main/docs/k8s-workload-federation.md#rotating-the-exchange-app).

The secret is **not slot-managed**. A rotation replaces the app, so it has a gap: from the moment the
old app stops working until the new secret reaches GitHub *and* the trust lists the new client id, every
`terraform` job fails to log in. An active app cannot be deleted: Terraform's delete returned
`400-BadErrorResponse` with no message. Deactivate it first. Until the delete succeeds, reactivating it
is the rollback.

Never run `terraform state show` on the app: it prints the client secret.

### Rotating `terraform-oidc-spike-exchange`

Not exercised yet. Look the app up (the lookup is in the tnoff/terraform runbook linked above) with
`displayName eq "terraform-oidc-spike-exchange"` and deactivate it, then replace it from this stack:

```bash
bin/tf apply -replace=oci_identity_domains_app.oidc_exchange
```

Read the plan before accepting it: it should name only the app, its version helper and stamp, and the
Actions secrets and variables derived from them (the `OIDC_EXCHANGE_*` and `TF_VAR_oidc_exchange_*` values). Then, **from `trust/` in tnoff/terraform with this repo's `.envrc` loaded**,
`terragrunt apply`: the GitHub trust lists the app by `TF_VAR_oidc_exchange_client_id`, so it is stale until
then and every login fails in the meantime. Because every `terraform` job logs in through this app, run it
when no CI is in flight and re-run the whole pipeline afterwards. The trust ignores its rules (the provider
cannot read them back), so its plan shows only `oauth_clients`; do not apply a trust update you did not expect.

## Stored OCI credentials

What is left once everything that can federate has been moved. Every other IAM user is
federated and has no password, API key or token. Re-list the users with
`oci iam user list --all --query 'data[].name'` before trusting this table.

| Credential | Consumer | Rotate |
|---|---|---|
| `cluster-autoscaler-bot` API key | `cluster-autoscaler-oci-creds` Secret | Generation slot (`api_key_generations`). The upstream autoscaler has no resource-principal path, so this key stays |
| `oidc-jwks-publisher-bot` API key | `jwks-publisher-oci-creds` Secret | Generation slot. Kept on purpose: it must not depend on the federation it repairs |
| `eso-reader` API key | `eso-oci-credentials` Secret in `external-secrets`, written by `terraform/bootstrap` (it cannot come from the vault it opens) | Generation slot in `terraform`, then run the `bootstrap` workflow and approve its apply |
| `terraform-admin` API key | `.envrc` on the operator's machine | [OCI keys generated by this stack](#oci-keys-generated-by-this-stack) |
| `mcp-readonly-bot` API key | `~/.oci/config` for the OCI MCP | [OCI keys generated by this stack](#oci-keys-generated-by-this-stack) |
| `terraform-oidc-spike-exchange` client secret | `OIDC_EXCHANGE_*` | [Token-exchange apps](#token-exchange-apps) |
| The human login | the operator, with MFA | Not rotated here |

## Credentials rotated elsewhere

- **Slot-managed (zero downtime):** the `cluster_autoscaler`, `oidc_jwks_publisher` and
  `eso_reader` API keys and Discord webhooks
  rotate through generation flags in the `terraform` repo. Follow its
  [generation-slot rotation runbook](https://github.com/tnoff/terraform/blob/main/docs/generation-slot-rotation.md);
  never `apply -replace` them. (OCI auth tokens, the scanner and monitoring-reader
  keys and the `os-push-dev-bot` user with its S3 key no longer exist: tnoff/terraform#217, #252, #452.)
- **Flux GitLab deploy token:** `terraform/infra/flux-deploy-token.tf` creates it
  and `bootstrap/` renders `flux-system-https` from it. Flux now syncs from
  GitHub with the `tnoff-flux` App, so this token is the rollback path. To
  rotate, set `var.flux_deploy_token_expires_at` (`infra/variables.tf`) to a
  new date, apply `infra/` (CI), then run the `bootstrap` workflow and approve its apply.
- **Grafana service-account tokens** are minted in-cluster by docker-apps'
  `grafana-sa-bootstrap` and are not terraform-managed.

## Cadence

Nothing enforces a schedule. The secret-age tracker reports each credential's
age from Vault secret versions (runtime secrets and the rotation stamps above)
and from annotations on the Kubernetes Secrets it still reads. Target cadence,
decided 2026-11-28 (tnoff/terraform#341):

| Credential | Rotate every |
|---|---|
| GitHub App private keys (`tnoff-terraform`, `tnoff-ci`, changelog, `tnoff-flux`, `tnoff-backstage`, Renovate) | 12 months |
| `OIDC_EXCHANGE_CLIENT_SECRET` (token-exchange app client secret) | 12 months |
| Everything else operator-rotated | when the tracker flags it, or the vendor expires it |

The tracker's own thresholds are generic: it reports `warn` at 90 days and `rotate` at 180, whatever
the cadence above says, so a yearly credential such as a GitHub App key shows `warn` about 90 days
after each rotation. That is expected; rotate it at the cadence, not when the tracker first warns.

Rotate sooner on suspected exposure, and whenever a repo that held a copy of a
key is made public or loses its ruleset. A key rotation touches every repo
that holds a copy (the tnoff-ci key is written by `terraform/infra`, so land a
change under `infra/` for it to re-apply), which is why the cadence is yearly
rather than tighter until those copies move to Vault.

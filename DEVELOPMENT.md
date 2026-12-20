# Development

## Setup

1. Install Terraform `~> 1.9` and Docker (used by the pre-commit hooks).
2. Configure `~/.oci/config` with a profile that has full tenancy access. The
   `DEFAULT` profile is used unless you override `config_file_profile`.
3. Install pre-commit and the hooks:

   ```bash
   pre-commit install
   ```

## Inputs

All inputs (see
[variables.tf](https://github.com/tnoff/terraform-admin/blob/main/variables.tf))
are passed as `TF_VAR_*` environment variables (a gitignored `terraform.tfvars`
also works, but leaves plaintext on disk). `bin/tf` loads them from KeePass into
the process environment, so the plaintext never touches disk. Nothing is checked
in; every secret lives only in KeePass, your environment and the state file.

### KeePass layout

Everything is under one group (`TF_KEEPASS_BASE`, default
`Tyler/Tech/terraform-creds`), one entry per value, with the value in the
**Password** field:

```
<base>/
  inputs/<folder>/<variable_name>    one per TF_VAR_*
  restic/repository-password        restic repository password
```

[bin/tf-inputs](https://github.com/tnoff/terraform-admin/blob/main/bin/tf-inputs)
lists every `<folder>/<variable_name>` and is the checklist for creating the
entries (names only, no values). It must stay in sync with the `variable` blocks in the root `.tf` files (`variables.tf` and `human-lockout.tf`): add a
line when you add a variable without a default. A `?` prefix marks an input that
has a default, so a missing entry is skipped.

Entry titles must be the exact variable name; `bin/tf` exports the Password field as
`TF_VAR_<title>`. Values are single-line (the PEMs and cookies are already
base64 inputs).

### Running with KeePass

```bash
export TF_KEEPASS_DB=<path to the .kdbx>
export TF_KEEPASS_KEYFILE=<path to the keyfile>   # if the database uses one
bin/tf --check-keepass                            # every entry present? runs nothing
bin/tf plan
```

`bin/tf` asks for the master password once per run (read from the terminal, kept
only in a shell variable, passed to `keepassxc-cli` on stdin). Because it needs
that prompt, it cannot run unattended. If the database has a keyfile and no
password, set `TF_KEEPASS_NO_PASSWORD=1`. All missing entries are reported
together. The restic password is read before terraform starts, so a bad entry
fails the run before an apply changes anything.

### Generated values (`.envrc` and PEMs)

The apply generates values the workload repo needs: an `.envrc`, the admin PEM,
the MCP read-only PEM and a `~/.oci/config` profile for it. They are sensitive
outputs, not files. After a successful `bin/tf apply`, `bin/tf` copies each into
KeePass as an attachment (the entries are created if missing):

```
<base>/generated/envrc                 .envrc
<base>/generated/admin-key             terraform_admin_private_key.pem
<base>/generated/mcp-readonly-key      mcp_readonly_api_key.pem
<base>/generated/mcp-readonly-oci-config   mcp_readonly_oci_config
```

If the sync fails (the state is unaffected), rerun `bin/tf --sync-keepass`;
`TF_NO_SYNC=1` skips it. Attachments go through a private directory on `/dev/shm`
and are shredded. Close the database in KeePassXC first, or expect it to reload.

Run workload-repo commands through `bin/tf-env`:

```bash
cd <terraform checkout>
<terraform-admin checkout>/bin/tf-env terragrunt run --all plan
```

It loads the `.envrc` from KeePass, writes the admin PEM to `/dev/shm`, points
`OCI_PRIVATE_KEY_PATH` and `TF_VAR_oci_private_key_path` at it, runs the command
and shreds the PEM afterwards, even if the command fails. The values are copies:
if you change an input in KeePass, apply here so the `.envrc` is regenerated.

The old plaintext files are opt-in: export `TF_VAR_write_local_files=true` before
running `bin/tf`. They are gitignored; do not commit them.

### Backing up the KeePass database

The `.kdbx` holds every input and the restic password, and the state backups
are useless without that password, so it is the one thing here that cannot be
lost. Two things must survive together:

- the database file itself, and
- its keyfile, which is not inside the database. A copy of the `.kdbx` without
  the keyfile (and the master password) cannot be opened.

Keep the database in a synced or backed-up location, and keep a separate
break-glass copy of the keyfile somewhere that is not the same place as the
database: a hardware token, or a printed copy in a safe. Note where the copy is
and who can reach it. Test a restore (open the backup copy with the backup
keyfile and run `bin/tf --check-keepass` against it) after any change to the
keyfile or the master password.

## Terraform commands

```bash
terraform init
terraform plan
terraform apply
terraform destroy   # tears down state buckets, IAM, KMS: only if you mean it
```

### The patched github provider

This stack runs `integrations/github` from a fork,
[`tnoff/terraform-provider-github`](https://github.com/tnoff/terraform-provider-github)
(upstream v6.13.0 plus the fork-PR contributor approval resources that
terraform-modules' `github/repo` uses; upstream
[#3446](https://github.com/integrations/terraform-provider-github/pull/3446) was
closed unmerged). The source address is unchanged, so no `.tf` file or state
changes; Terraform is pointed at a local mirror instead.

- `ci/provider-fork.version` pins the fork release; `ci/install-provider-mirror.sh`
  downloads it, verifies its checksum and attestation, and prints the CLI config
  file. `bin/tf` runs it for you (needs `gh auth login`). For plain `terraform`:

  ```bash
  export TF_CLI_CONFIG_FILE="$(ci/install-provider-mirror.sh)"
  ```

  Without it, `init` fails on a checksum mismatch rather than using the
  registry's provider, which lacks the resource.
- `renovate.json` stops Renovate proposing registry versions of
  `integrations/github`; terraform-modules digest bumps are not held.
- To move to a new fork release, edit `ci/provider-fork.version`, then re-lock
  every platform from the mirror:

  ```bash
  export TF_CLI_CONFIG_FILE="$(ci/install-provider-mirror.sh --all-platforms)"
  terraform providers lock -fs-mirror="$(dirname "${TF_CLI_CONFIG_FILE}")" \
    -platform=linux_amd64 -platform=linux_arm64 -platform=darwin_amd64 -platform=darwin_arm64 \
    registry.terraform.io/integrations/github
  ```

- Retire all of this once an upstream release has the resource.

State is local, at the path configured in
[provider.tf](https://github.com/tnoff/terraform-admin/blob/main/provider.tf),
outside the repo tree. It holds plaintext secrets, so back it up only to an
encrypted target. After every apply (which changes the state and regenerates
the values synced to KeePass), snapshot it with restic:

```bash
export RESTIC_REPOSITORY=<your restic repo>
restic backup <state directory>   # prompts for the password
```

`bin/tf` does both steps: it loads the inputs into the environment, runs
`terraform` with your arguments, and snapshots the state directory with restic
after any command that can change state (`apply`, `destroy`, `import`,
`state mv|rm|push`, ...), even if terraform fails part-way. It reads the restic
repository from `RESTIC_REPOSITORY` or the `repository` file in the restic config
directory and the
password from KeePass (`<base>/restic/repository-password`). If `RESTIC_PASSWORD`,
`RESTIC_PASSWORD_FILE` or `RESTIC_PASSWORD_COMMAND` is already set, that is used
instead. Set `TF_NO_SECRETS=1` for state/output
commands that need no inputs, or `TF_NO_BACKUP=1` to skip the snapshot.

```bash
bin/tf plan
bin/tf apply
```

### When the restic snapshot fails

`tf: BACKUP FAILED (terraform exit N)` means terraform finished with exit code `N` (0 is a clean apply) and
only the snapshot afterwards failed. The state **has** changed and is **not** backed up yet. Do not re-run
`apply` to redo the backup; fix restic and snapshot by hand. `bin/tf` prints the cause just above that line:

- `restic not installed` or `no RESTIC_REPOSITORY ...`: a setup problem;
  fix it (see the settings above) and snapshot by hand.
- `repository is already locked` / `the unlock command can be used to remove stale locks`: an earlier restic
  run (an interrupted backup or prune, a timer, another terminal) left a lock behind.

For the lock, with the same settings `bin/tf` uses (`RESTIC_PASSWORD` is prompted
for if unset):

```bash
export RESTIC_REPOSITORY=<your restic repo>

pgrep -a restic        # a restic that is really running owns the lock: wait for it
restic list locks      # then `restic cat lock <id>` shows the host, pid and age of one
restic unlock          # removes stale locks only
restic backup --tag terraform-admin <state directory>
restic forget --tag terraform-admin --keep-last 20 --prune
```

Never use `restic unlock --remove-all` here: it also removes locks held by a live process, and unlocking under
a running prune can corrupt the repository. If `unlock` removes nothing, the lock is still held (or is not
stale yet); find out who holds it before doing anything else. Check `restic snapshots --tag terraform-admin`
afterwards for a fresh snapshot.

See the [security notes](README.md#security-notes).

## Pre-commit and CI

Both hooks in
[.pre-commit-config.yaml](https://github.com/tnoff/terraform-admin/blob/main/.pre-commit-config.yaml)
run in Docker containers so versions are pinned:

- `terraform-fmt`: `hashicorp/terraform fmt -recursive`
- `terraform-docs`: regenerates [terraform.md](terraform.md) in place

```bash
pre-commit run --all-files
pre-commit run terraform-docs --all-files
```

`terraform.md` is generated; never edit it by hand. `.terraform-docs.yml`
disables `lockfile` because `.terraform.lock.hcl` is gitignored and would give
inconsistent provider versions between local and CI.

GitHub Actions: `ci.yml` on pull requests, `cd.yml` on pushes to `main`, `scheduled.yml` weekly, plus the fleet
failure notifier. The checks are one job: a trufflehog secret scan (always), the pre-commit hooks (so a stale
`terraform.md` fails) and checkov (when a `.tf` file, `terraform.md`, the pre-commit config, `ci/`, `bin/` or
`.github/` changed), and the workflow-contract check (when `.github/` changed), with `CI result` as the aggregate.
Because the repo is private on a free plan these checks are advisory (nothing can block a merge). `cd.yml` publishes
`docs/` to Backstage TechDocs when the docs changed; it is the only CD, since this stack is never applied by CI.
`scheduled.yml` runs Renovate and branch cleanup weekly; a manual run does Renovate only unless you opt in to
branch cleanup.

## Adding a workspace state bucket

Append the workspace name to `var.workspaces` in `variables.tf` and apply. The
`terraform_state_buckets` module's `for_each` creates
`terraform-state-<name>` and the KMS policy is extended to cover it. Do this
before the new `terraform` stack's first `init`.

## Rotating credentials

See [docs/secret-rotation.md](https://github.com/tnoff/terraform-admin/blob/main/docs/secret-rotation.md), including how to
regenerate the admin API key (`terraform apply -replace=tls_private_key.terraform_admin`).

## Previewing the docs

```bash
docker run --rm -v "$PWD:/d" -w /d python:3.12-slim sh -c \
  "pip install -q mkdocs-techdocs-core && mkdocs build --strict -d /tmp/site"
```

`docs/README.md`, `AGENTS.md`, `DEVELOPMENT.md`, `CONTRIBUTING.md` and
`terraform.md` are symlinks to the root files so TechDocs can render them.

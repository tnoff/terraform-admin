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
also works, but leaves plaintext on disk). The usual pattern is a
gpg-encrypted file outside the repo, decrypted straight into the shell so the
plaintext never touches disk:

```bash
source <(gpg -d ~/.local/state/terraform-admin/.terraform-secrets.sh.gpg)
terraform plan
```

The decrypted file consists of `export TF_VAR_...` lines, so no `set -a` is
needed. To create or edit it, decrypt to a tmpfs path such as `/dev/shm`, edit,
re-encrypt with `gpg --symmetric --cipher-algo AES256 -o ….gpg`, and `shred -u`
the temporary file. Nothing is checked in; every secret lives only in your
environment, the state file and that encrypted file.

### Updating the secrets file

Full cycle: decrypt to tmpfs, edit, re-encrypt to a `.new` file, swap it in and
shred the plaintext. Encrypting to `.new` first means a failed run or mistyped
passphrase cannot clobber the existing file.

```bash
SECRETS=~/.local/state/terraform-admin/.terraform-secrets.sh.gpg
PLAIN=/dev/shm/terraform-secrets.sh

# 1. decrypt to tmpfs (plaintext never touches disk)
(umask 077; gpg --decrypt -o "$PLAIN" "$SECRETS")

# 2. edit the `export TF_VAR_...` lines
"${EDITOR:-vi}" "$PLAIN"

# 3. re-encrypt to a temporary file, 4. replace the original, 5. shred plaintext
gpg --symmetric --cipher-algo AES256 -o "$SECRETS.new" "$PLAIN" &&
  mv "$SECRETS.new" "$SECRETS" &&
  shred -u "$PLAIN"
```

Use the same passphrase `bin/tf` expects. Before shredding, you can check the
new file with `gpg -d "$SECRETS.new" >/dev/null` (it prompts and exits non-zero
on a wrong passphrase). To start from a fresh plaintext file instead of editing,
skip steps 1 and 2 and point `$PLAIN` at that file.

## Terraform commands

```bash
terraform init
terraform plan
terraform apply
terraform destroy   # tears down state buckets, IAM, KMS: only if you mean it
```

State is local, at the path configured in
[provider.tf](https://github.com/tnoff/terraform-admin/blob/main/provider.tf),
outside the repo tree. It holds plaintext secrets, so back it up only to an
encrypted target. After every apply (which changes the state and rewrites
`generated-output/`), snapshot it with restic:

```bash
export RESTIC_REPOSITORY=<your restic repo> RESTIC_PASSWORD_FILE=~/.config/restic/pass
restic backup ~/.local/state/terraform-admin
```

`bin/tf` does both steps: it decrypts the inputs into the environment, runs
`terraform` with your arguments, and snapshots the state directory with restic
after any command that can change state (`apply`, `destroy`, `import`,
`state mv|rm|push`, ...), even if terraform fails part-way. It reads the restic
repository from `RESTIC_REPOSITORY` or `~/.config/restic/repository` and the
password from `~/.config/restic/pass`. Set `TF_NO_SECRETS=1` for state/output
commands that need no inputs, or `TF_NO_BACKUP=1` to skip the snapshot.

```bash
bin/tf plan
bin/tf apply
```

### When the restic snapshot fails

`tf: BACKUP FAILED (terraform exit N)` means terraform finished with exit code `N` (0 is a clean apply) and
only the snapshot afterwards failed. The state **has** changed and is **not** backed up yet. Do not re-run
`apply` to redo the backup; fix restic and snapshot by hand. `bin/tf` prints the cause just above that line:

- `restic not installed`, `no RESTIC_REPOSITORY ...` or `restic password file ... missing`: a setup problem;
  fix it (see the settings above) and snapshot by hand.
- `repository is already locked` / `the unlock command can be used to remove stale locks`: an earlier restic
  run (an interrupted backup or prune, a timer, another terminal) left a lock behind.

For the lock, with the same settings `bin/tf` uses:

```bash
export RESTIC_PASSWORD_FILE=~/.config/restic/pass
export RESTIC_REPOSITORY="$(cat ~/.config/restic/repository)"

pgrep -a restic        # a restic that is really running owns the lock: wait for it
restic list locks      # then `restic cat lock <id>` shows the host, pid and age of one
restic unlock          # removes stale locks only
restic backup --tag terraform-admin ~/.local/state/terraform-admin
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

GitHub Actions run on pull requests: the pre-commit hooks (so a stale
`terraform.md` fails), a trufflehog secret scan, workflow-contract checks and
checkov, with `CI result` as the aggregate. Because the repo is private on a
free plan these checks are advisory (nothing can block a merge). A weekly
workflow runs Renovate and branch cleanup; `techdocs-publish.yml` publishes
`docs/` to Backstage TechDocs. This stack is never applied by CI.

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

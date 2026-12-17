---
name: deploy-repo
description: "Workflows, safety rules and cross-repo map for NixOS + OpenTofu deploy repos built on devops-templates (Hetzner, Cloudflare, deploy-rs, nixos-anywhere, disko, agenix-rekey, infra-sync). Explains what lives in the deploy repo, in devops-templates (services.ts1997.* modules, deploy workflows, infra/token scripts) and in app repos, and when to read or change each. Use when adding or changing a site/application or service, NixOS host config, age secrets, OpenTofu servers/DNS, infrastructure.nix, app deploys, or when deploying, rekeying, or validating changes."
---

# deploy-repo

Shared skill for deploy repos that use devops-templates. `install-skills` copies it (and the other skills in devops-templates' `nix/lib/agent-skills.nix`) into `.agents/skills/` on dev shell entry, from the **pinned** devops-templates input, so it always matches the module code in `flake.lock`. Never edit the copies; change `skills/deploy-repo/` or the skill list in devops-templates instead.

## Read first, in this repo

Repo-specific facts are not in this skill. Before changing anything, read:

- `README.md`: the workflows, and especially any `## Host <name>` sections (host-specific dangers such as "never run `install-system <host>`") and the `## Sites` table (site, host, domain key, app repo). Rules there override this skill.
- `infrastructure.nix`: hosts, IPs, domains (generated, read-only).
- `nixos/servers/<host>/default.nix` and `applications/*.nix`: what runs where.

## Data flow

```
opentofu/ (root module, remote state) -> output "nix" --infra-sync--> infrastructure.nix --import--> flake.nix
infrastructure/<module>/  child modules, each exposes `nodes`, merged into nix.nodes in opentofu/main.tf
nixos/servers/<name>/     one nixosConfiguration per node in infrastructure.nix
```

NixOS modules receive `node` (this host's entry), `nodes`, `infrastructureMeta`, `inputs` and `authorizedKeys` as module args.

## Repositories and what lives where

| Repo                                                                             | Owns                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| -------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **This deploy repo**                                                             | Cloud infra (OpenTofu), host configs, which sites run on which host with their domain, `env`, options and secrets, host keys and rekeyed secrets, NixOS deploys (deploy-rs, CI).                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| **devops-templates** (`TS1997/devops-templates`, flake input `devops-templates`) | NixOS modules `services.ts1997.{laravelSites,wordpressSites,staticSites,symfonySites,restic,...}` (nginx, PHP-FPM, databases, queues, atomic releases, backups, monitoring); devenv modules for app repos (`services.ts1997.laravelSite` etc.); reusable app deploy workflows (`.github/workflows/*-deploy.yml`); the `flake-setup` CI action; `lib.mkInfraScripts` (`infra-sync`, `infra-check`, `ssh-host`, `install-skills`), `lib.mkTokenScripts` (`tokens`, `add-ssh-key`), `lib.mkSkillScripts` (custom skill sets); `pull-db`/`pull-backup`; this skill. Its README documents releases, backups, secrets and the infra scripts. |
| **App repos** (one per site, see the README `## Sites` table)                    | Application code. Their `devenv.nix` sets `services.ts1997.<type>Site.hosts.<env> = { host = <server IP>; siteName = <site>; }`, and their deploy workflow calls devops-templates' `<type>-deploy.yml`, which ships a release to the server and switches `current`.                                                                                                                                                                                                                                                                                                                                                                    |

A site is split three ways: **this repo** decides that it exists on a host and how it is configured; **devops-templates** defines what those options do on the server; **the app repo** ships code into it. Deploying this repo never deploys app code, and an app deploy never changes the NixOS config. "terraflake" in older devops-templates docs means a deploy repo like this one.

### Finding the other repos

- **Pinned devops-templates** (what this repo actually runs; read this by default):
  ```sh
  nix flake archive --json | jq -r '.inputs["devops-templates"].path'
  # options: nix/app-services/options/ (shared) + nix/app-services/<type>/options/
  # modules: nix/app-services/<type>/<type>-sites.nixos.nix, nix/services/<name>/<name>.nixos.nix
  ```
- **Local checkouts** (devops-templates when changing it, app repos): never assume a path. Run
  `bash .agents/skills/deploy-repo/scripts/find-repo.sh OWNER/REPO` (e.g. `TS1997/devops-templates`, or the app repo from the `## Sites` table). It checks `$<REPO>_DIR` (e.g. `DEVOPS_TEMPLATES_DIR`), the folders next to this repo, `$REPOS_ROOT` and then `$HOME`, matching `git remote get-url origin`. If it finds nothing, ask the user for the path.

### When to look in the other repos

- **Read devops-templates (pinned)** before setting or changing any `services.ts1997.*` option, when a site misbehaves at nginx/PHP-FPM/systemd/release level, for backups or monitoring, when the dev shell or CI setup fails (`mkTokenScripts`, `mkInfraScripts`, `flake-setup`).
- **Read the app repo** when a change affects what the app expects: new or renamed env vars (set them in `env` or the `envSecretsFile` secret here), PHP version/extensions, queues/scheduler/SSR, shared paths, the health-check domain. Also when an app deploy fails after a NixOS change.
- **Change the app repo too** when a site's name, host IP or domain changes: `hosts` in its `devenv.nix`, the health-check domain in its deploy workflow and, if the deploy key changes, its GitHub `SSH_KEY` secret. The IP is copied there by hand; `infrastructure.nix` is the source.
- **Change devops-templates instead of working around it here** when an option is missing or a module bug affects every site (see below).
- **Don't** read app repos for infra/NixOS-only changes, or devops-templates for pure OpenTofu/DNS changes.

### New service: ask first

Before writing a new service, module, app type or reusable script in this repo (anything beyond setting options of an existing `services.ts1997.*` entry), **stop and ask the user**: "Would this be better in devops-templates, since other projects could use it?" Give a short recommendation:

- **Lean devops-templates** if it's generic (a database, cache, search engine, mail, monitoring, backup target, a new site type like Node/Python, a CI/deploy helper) or would be copied into another deploy repo or app.
- **Lean here** if it's specific to one host or site (a one-off cron job, host tuning, one app's quirks) or experimental; it can move to devops-templates later.

### Changing devops-templates

1. Find the checkout with `find-repo.sh TS1997/devops-templates`; follow its layout (`nix/services/<name>/<name>.nixos.nix`, `nix/app-services/<type>/` for a site type, options under `services.ts1997.*`). Never edit the Nix store copy.
2. Test from this repo without pushing:
   ```sh
   nix build .#nixosConfigurations.<host>.config.system.build.toplevel \
     --override-input devops-templates "git+file://$(bash .agents/skills/deploy-repo/scripts/find-repo.sh TS1997/devops-templates)"
   ```
   The checkout may be ahead of the pin with unrelated commits; mention that when reporting results.
3. After it's pushed: `nix flake update devops-templates` here, then rebuild. Only enable the new option here after that.

## Hard rules

- Obey the README's `## Host <name>` sections. Hosts installed with nixos-infect have a no-op `disk-config.nix`: **never run `install-system` on them**, it wipes the disk.
- Never hand-edit `infrastructure.nix`; regenerate it with `infra-sync`. Never put secrets in the OpenTofu `nix` output (it lands in the Nix store).
- Never bump `system.stateVersion`.
- Never commit `terraform.tfstate*`, decrypted secrets, `.direnv/`, or the generated skills listed in `.agents/skills/.gitignore`.
- Don't run `tofu apply`, `deploy-*`, `install-system` or `agenix rekey` without the user's explicit go-ahead; they touch live servers or shared state.
- New files must be `git add`ed before Nix sees them (flakes only read tracked files).
- Run commands in the dev shell (`nix develop` or direnv); it provides `tofu`, `agenix`, `deploy-*`, `infra-*`, `ssh-host`, `add-ssh-key`.

## Add a site to an existing host

1. Create `nixos/servers/<host>/applications/<app>.nix`, starting from an existing application file of the same type. If no `services.ts1997.*` type fits, see "New service: ask first".
2. Add the file name to `applicationFileNames` in `nixos/servers/<host>/default.nix`.
3. Domain: read `node.domains.<key>`. For a new key, add it to the node's `domains` and the DNS record in `infrastructure/<module>/`, then run `infra-sync` before committing.
4. Secrets: `age.secrets.<x>.rekeyFile = ../secrets/<app>/<file>.age` (plus `generator.script` if it can be generated), then `agenix generate -a`, `agenix rekey -a`, `git add nixos/ secrets/`.
5. Add the site to the README `## Sites` table.
6. Validate (below) and commit. Pushing to the default branch runs CI: plan, approved apply, then `deploy-changed`.

## Secrets (agenix-rekey)

- Edit: `agenix edit <file.age>`. Generate missing: `agenix generate -a`. Rekey for hosts: `agenix rekey -a` (writes `secrets/rekeyed/<host>/`).
- Recipients (who can decrypt) are this repo's `secrets/master-identity.nix`; after changing it: `agenix update-masterkeys && agenix rekey -a`.
- Provisioning tokens: `secrets/tofu-tokens/tokens.json.age`; the exported variables are listed in `tokenVariablePairs` in `secrets/ci.nix`.

## OpenTofu changes

- Run in `opentofu/` (`tofu init` once per checkout). Follow HashiCorp style.
- Hetzner servers use `data "hcloud_ssh_key" "main"`; never create their own `hcloud_ssh_key`.
- Moving resources between modules: add a `moved {}` block and remove it after the apply.
- Changed node data (domains, label, ...): run `infra-sync` before committing. New or replaced server (IP unknown at plan time): apply first, then `infra-sync`.

## New server

Follow the README's new-server section exactly: server and node in the module's `nodes` output, apply, `infra-sync`, create `nixos/servers/<name>/` (generic Hetzner `hardware.nix`/`disk-config.nix`, not a nixos-infect host's), generate the host key into a temp dir, write `ssh-host-key.pub`, `agenix generate -a && agenix rekey -a`, commit everything together, then `install-system <name> root@<ip> --extra-files "$keys"`.

## Validate

```sh
nix fmt -- $(git ls-files '*.nix')       # add --check to only verify
nix build .#nixosConfigurations.<host>.config.system.build.toplevel --dry-run   # evaluates the host
tofu -chdir=opentofu fmt -check -recursive && tofu -chdir=opentofu validate
```

`nix flake check --no-build` doesn't work here: agenix-rekey's rekeyed secrets must be realised, so it fails with "path ... is not valid". Use the dry-run build per host.

## Deploy (manual)

```sh
add-ssh-key
deploy-system <host> --dry-activate   # preview
deploy-system <host>                  # auto-rollback if SSH breaks
deploy-changed                        # only hosts whose running system differs
```

Domains behind Cloudflare's proxy don't reach the server over SSH; use the IP (`ssh-host --host=<host>`).

# AGENTS.md — Ansible Role

## What this is

An Ansible role that installs [Tailscale](https://tailscale.com/).

Standard role layout: `tasks/`, `handlers/`, `defaults/`, `vars/`, `templates/`, `files/`, `meta/`.

The role's Galaxy namespace and name are defined in `meta/main.yml`: `carlosroman.tailscale`.

## Dev commands

All driven by `make`:

| Command | What it does |
|---|---|
| `make setup` | Runs `uv sync` to create `.venv` from `uv.lock` |
| `make lint` | Runs `uv run yamllint .` |
| `make test` | Runs `uv run molecule test` (single distro, defaults to `ubuntu2404`) |

`converge.yml` references the role by its FQCN `carlosroman.tailscale`.
Proven 2026-12-01: a `~/.ansible/roles/carlosroman.tailscale` install (e.g.
the homelab controller's) shadows the working tree during molecule, so a
stale install makes molecule silently test OLD code. After editing the role,
re-sync before `make test`:
`rsync -a --exclude .venv --exclude .env --exclude .git --exclude .molecule ./ ~/.ansible/roles/carlosroman.tailscale/`
| `make test/ubuntu-2404` | Test against a specific distro |
| `make test/all` | Test against all 9 distros sequentially |

Available distro targets: `ubuntu-2604`, `ubuntu-2404`, `ubuntu-2204`, `debian-13`, `debian-12`, `fedora-44`, `rocky-10`, `rocky-9`, `amazonlinux-2023`.

Override distro without a make target: `MOLECULE_DISTRO=debian12 uv run molecule test`.

### `make test` requires a Tailscale auth key

`converge.yml` sets `tailscale_up: true`, so every converge runs `tailscale up --authkey=…` and the `verify` step asserts the node actually comes online. The key is read from the `TS_AUTHKEY` env var (`lookup('env', 'TS_AUTHKEY')`):

- **Local**: put `TS_AUTHKEY=tskey-…` in a gitignored `.env`. The Makefile does `-include .env` and `export TS_AUTHKEY`, so `make test` forwards it to molecule. Without a key, converge fails at the "Connect host to Tailscale" task.
- **CI**: the `test` job supplies `TS_AUTHKEY: ${{ secrets.TS_AUTHKEY }}`.

Tests also need outbound network access to the Tailscale control plane.

## Molecule setup

- **Driver**: Docker (uses `geerlingguy/docker-${MOLECULE_DISTRO}-ansible:latest` images)
- **Config**: `molecule/default/molecule.yml`
- **Converge playbook**: `molecule/default/converge.yml` — references the role by its Galaxy name
- Requires Docker running locally. The devcontainer includes docker-in-docker.

## CI workflow (`.github/workflows/ci.yml`)

Two jobs run on push/PR (both use `astral-sh/setup-uv` then `make setup`):
1. **Lint** — `make lint`
2. **Test** — `make test` across matrix: `ubuntu2604`, `ubuntu2404`, `ubuntu2204`, `debian13`, `debian12`, `fedora44`, `rockylinux10`, `rockylinux9`, `amazonlinux2023`. The `test` job sets `TS_AUTHKEY: ${{ secrets.TS_AUTHKEY }}`.

## Dependencies

Managed by [uv](https://docs.astral.sh/uv/): declared in `pyproject.toml`, pinned in `uv.lock`, installed into `.venv` by `make setup` (devcontainer does this automatically on create). Run everything through `uv run <tool>` or a `make` target. Locked versions: ansible-core 2.21, molecule 26.11, molecule-plugins 26.11, ansible-lint 26.11, yamllint 1.38. Targets Python **3.12+** (`requires-python`); the dev container pins exactly 3.12 via `.python-version`.

## YAML linting

Config in `.yamllint`: extends default, line-length max 120 (warning level). Ignores `venv/` and `.venv/`.

## Conventions

- All YAML files start with `#SPDX-License-Identifier: MIT-0` header
- Standard Ansible role structure; add tasks to `tasks/main.yml`, defaults to `defaults/main.yml`
- `tasks/main.yml` uses `include_tasks: setup-{{ ansible_os_family }}.yml` for OS-family-specific setup
- `tasks/connect.yml` owns the connection: it includes `tasks/connect-state.yml` to read the
  advertised state, runs `tailscale up --reset` only when that state differs from the role's
  variables, waits for `BackendState: Running`, and re-reads the state after a real `up`.
  `--accept-dns` / `--accept-routes` are rendered only when `tailscale_accept_dns` /
  `tailscale_accept_routes` are set; a null variable omits the flag, so `--reset` leaves
  that choice with the Tailscale CLI defaults
- `tasks/connect-state.yml` reads `tailscale status --json` (`BackendState`, `Self.Online`) and
  `tailscale debug prefs` (`AdvertiseRoutes`, `RunSSH`, `WantRunning`, `LoggedOut`, `CorpDNS`
  and `RouteAll`, the names the client stores `--accept-dns` / `--accept-routes` under), and
  sets `tailscale_needs_up` plus the `tailscale_advertised_state` fact that consuming plays
  gate on. An absent or null `CorpDNS` / `RouteAll` (or its `AcceptDNS` / `AcceptRoutes`
  alias) is normalised to the CLI default - DNS `true`, routes `false` on Linux - before
  comparison, and an unset role variable skips the comparison entirely
- `molecule/default/converge.yml` installs Tailscale, enables `tailscaled`, connects with
  `tailscale up` (auth key from `TS_AUTHKEY`) advertising an exit node and the `10.99.99.0/24`
  test route, pins `tailscale_accept_dns` / `tailscale_accept_routes` to `false`, prints the
  version, and asserts `tailscale_advertised_state` converged
- `molecule/default/verify.yml` asserts Tailscale's `BackendState` is `Running`, the node is
  online, the exit node and subnet route are advertised, and the stored `CorpDNS` / `RouteAll`
  preferences say `false`; it then logs the node out
- `changed` on the connection means a real `(re)advertisement`: an already converged host skips
  `tailscale up`. Do not paper over this with `changed_when: false`
- Admin-console approval of an advertised route, and IP forwarding, are out of band and never
  asserted; `Self.AllowedIPs` only lists what the control plane has distributed
- Anything key-shaped (`tailscale up --authkey=…`, `tailscale debug prefs`, which contains the
  node's private key) runs with `no_log: true`; registered values survive `no_log`, so state
  parsing still works while the output stays clean
- IP forwarding is intentionally **out of scope**: the role only installs and configures Tailscale. Enable `net.ipv4.ip_forward` / IPv6 forwarding in the playbook that consumes the role
- Note: converge installs the Tailscale package and connects to the live control plane; tests take several minutes

## License

This role is licensed under MIT. See `LICENSE` file for details.

## Repository Management

- **Debian/Ubuntu**: See `CONVENTIONS-DEBIAN.md` for APT repository patterns (uses `deb822_repository`)
- **RedHat/CentOS/Rocky/Amazon Linux**: See `CONVENTIONS-REDHAT.md` for YUM/DNF repository patterns (uses `yum_repository`)

## Commit Messages

This role uses Conventional Commits format. See `.agents/skills/conventional-commits/SKILL.md` for the skill definition.

Trigger with: "commit these changes" or similar requests.

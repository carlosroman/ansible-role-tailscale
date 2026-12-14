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

Available distro targets: `ubuntu-2604`, `ubuntu-2404`, `ubuntu-2204`, `debian-13`, `debian-12`, `rocky-10`, `rocky-9`, `fedora-44`, `amazonlinux-2023`.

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
- Fedora 45+ targets ship Python 3.15, which ansible-core 2.21 cannot run modules on (only 2.22+ supports it, and 2.22 drops Python 3.12). `molecule/default/prepare.yml` bootstraps `python3.14` on those targets; `MOLECULE_PYTHON_INTERPRETER` (consumed via `molecule/default/group_vars/targets.yml`, default `auto` discovery) points the play at it. The CI test job sets it for `fedora45`; the Makefile and CI matrix stay on `fedora-44` for the Python 3.12 toolchain.

## CI workflow (`.github/workflows/ci.yml`)

Two jobs run on push/PR:
1. **Lint** — `make lint`
2. **Test** — `make test` across matrix: `ubuntu2604`, `ubuntu2404`, `ubuntu2204`, `debian13`, `debian12`, `fedora44`, `rockylinux10`, `rockylinux9`, `amazonlinux2023`. The `test` job sets `TS_AUTHKEY: ${{ secrets.TS_AUTHKEY }}`.

## Dependencies

Managed by [uv](https://docs.astral.sh/uv/): declared in `pyproject.toml`, pinned in `uv.lock`, installed into `.venv` by `make setup` (devcontainer does this automatically on create). Run everything through `uv run <tool>` or a `make` target. Never hand-edit `uv.lock` — change `pyproject.toml` (or run `uv add`/`uv lock`) and commit both files together; the lock also embeds the project name, so renaming the project requires a `uv lock` regeneration. Key locked versions: ansible-core 2.21, molecule 26.11, molecule-plugins 26.11, ansible-lint 26.11, yamllint 1.38. Python is pinned to 3.12 (`.python-version`); ansible-core is capped at `<2.22` because 2.22 drops Python 3.12 support.

## YAML linting

Config in `.yamllint`: extends default, line-length max 120 (warning level). Ignores `venv/` and `.venv/`.

## Conventions

- All YAML files start with `#SPDX-License-Identifier: MIT-0` header
- Standard Ansible role structure; add tasks to `tasks/main.yml`, defaults to `defaults/main.yml`
- **No invisible knobs**: every variable the role reads must appear in `defaults/main.yml`. Tunables get a working default; genuinely required variables get an empty placeholder (e.g. `tailscale_version: ""`) whose comment names the accepted values, and validate them with an `ansible.builtin.assert` early in `tasks/main.yml` so an unset or invalid value fails fast with an actionable message. `vars/main.yml` is only for internal constants the operator must never override
- `tasks/main.yml` is the orchestrator: setup, package install, service enable, then `connect.yml` when `tailscale_up`. Include `setup-{{ ansible_os_family }}.yml` only when there is genuinely OS-specific work — here it is: `tasks/setup-Debian.yml` adds the Tailscale APT repo via `deb822_repository` (`install_python_debian: true` for minimal images) and `tasks/setup-RedHat.yml` adds the YUM repos for RedHat and Amazon Linux. If the role ever needs no OS-specific setup, delete both and include the shared task file directly (test-only dependencies then belong in the molecule converge pre-task)
- **Keep the role in scope**: do not install generic tools it only depends on (e.g. `unzip`, `curl`, `gnupg`). Assert each is present and fail with an actionable message; install it in the molecule converge pre-task for tests (see [Out-of-scope dependencies](#out-of-scope-dependencies))
- **Pin package releases through the package name**, not a `version` parameter: `apt` has never had one and ansible-core 2.21 dropped it from `dnf` too (proven in molecule 2026-12-14). Use `name=version` on Debian and a `name-version` NEVRA spec on RPM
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
- `molecule/default/converge.yml` installs Tailscale (`tailscale_version` from
  `MOLECULE_TS_VERSION`, default `latest`; set it to a published release to exercise the
  pinning path), enables `tailscaled`, connects with `tailscale up` (auth key from
  `TS_AUTHKEY`) advertising an exit node and the `10.99.99.0/24`
  test route, pins `tailscale_accept_dns` / `tailscale_accept_routes` to `false`, sets
  `tailscale_hostname: molecule-router`, prints the version, and asserts
  `tailscale_advertised_state` converged; its pre-task updates the apt cache and installs
  `python3-debian` for tests
- `molecule/default/verify.yml` asserts Tailscale's `BackendState` is `Running`, the node is
  online, the exit node and subnet route are advertised, the node announces the
  `molecule-router` machine name, and the stored `CorpDNS` / `RouteAll` preferences say
  `false`; it then logs the node out
- `changed` on the connection means a real `(re)advertisement`: an already converged host skips
  `tailscale up`. Do not paper over this with `changed_when: false`
- Admin-console approval of an advertised route, and IP forwarding, are out of band and never
  asserted; `Self.AllowedIPs` only lists what the control plane has distributed
- Anything key-shaped (`tailscale up --authkey=…`, `tailscale debug prefs`, which contains the
  node's private key) runs with `no_log: true`; registered values survive `no_log`, so state
  parsing still works while the output stays clean
- IP forwarding is intentionally **out of scope**: the role only installs and configures Tailscale. Enable `net.ipv4.ip_forward` / IPv6 forwarding in the playbook that consumes the role
- Note: converge installs the Tailscale package and connects to the live control plane; tests take several minutes

## Out-of-scope dependencies

A role installs and manages only its own target software. It must not pull in generic tools
it merely depends on to do its job — for example `unzip`, `curl`, or `gnupg`. Silently
installing such packages changes the host beyond the role's remit and can clash with choices
the operator has already made. Follow three rules instead:

- **The role checks, never installs.** Before using a dependency, assert it is available and
  fail with an actionable message that names the package to install.
- **Molecule provides it.** Install the tool in the converge pre-task
  (`molecule/default/converge.yml`), where test-only requirements already live.
- **README documents it.** List the requirement under *Requirements* so operators provision
  it themselves.

Recorded exception (operator-approved 2026-12-14): `tasks/setup-Debian.yml` keeps
`install_python_debian: true` on `deb822_repository` so minimal images that lack the
`debian` Python library (e.g. PVE cloud templates) self-heal instead of failing. It is a
module runtime dependency, not a general-purpose tool, and it is documented in the README
*Requirements* section in place of an assert.

Example — a role that unpacks a `.zip` archive needs `unzip` (prefix the registered variable
with the role's `<role_name>_`):

```yaml
- name: Assert unzip is available on the target
  ansible.builtin.command: which unzip
  changed_when: false
  failed_when: false
  register: role_unzip_check

- name: Fail when unzip is missing
  ansible.builtin.fail:
    msg: >-
      This role requires the 'unzip' command on the managed host but it was not found in
      PATH. Install it first (Debian/Ubuntu: apt install unzip; RedHat: dnf install unzip).
  when: role_unzip_check.rc | default(2) != 0
```

```yaml
# molecule/default/converge.yml -> pre_tasks
- name: Install unzip for tests
  ansible.builtin.package:
    name: unzip
    state: present
```

## License

This role is licensed under MIT. See `LICENSE` file for details.

## Repository Management

- **Debian/Ubuntu**: See `CONVENTIONS-DEBIAN.md` for APT repository patterns (uses `deb822_repository`)
- **RedHat/CentOS/Rocky/Amazon Linux**: See `CONVENTIONS-REDHAT.md` for YUM/DNF repository patterns (uses `yum_repository`)

## Commit Messages

This role uses Conventional Commits format. See `.agents/skills/conventional-commits/SKILL.md` for the skill definition.

Trigger with: "commit these changes" or similar requests.

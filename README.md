Ansible Role: Tailscale
=========

Installs and configures [Tailscale](https://tailscale.com/) on RHEL/CentOS or Debian/Ubuntu servers.

Requirements
------------

* Outbound HTTPS to `pkgs.tailscale.com` for the Tailscale package repository
  (on Fedora the client ships in the distro repositories and no Tailscale
  repository is added). With `tailscale_up: true`, outbound access to Tailscale's
  control plane is also needed to connect.
* Debian/Ubuntu: the `deb822_repository` module needs the `debian` Python
  library (`python3-debian`). The role passes `install_python_debian: true`, so
  a minimal image missing the library gets it installed automatically. This is
  the one deliberate exception to "the role only installs its own target
  software", kept because minimal cloud templates (e.g. Proxmox VE) ship without
  it and the library is a module runtime dependency, not a general-purpose tool.
* Nothing else generic is required: the role needs neither `gpg` nor `curl`.
  APT key download is done by the module itself and RPM key import by dnf.

Role Variables
--------------

| Variable | Default | Description |
|---|---|---|
| `tailscale_version` | **required** (`""`) | Which Tailscale release to install: `present` installs the newest release once and never upgrades, `latest` upgrades whenever Tailscale publishes a new release, or pin an explicit release such as `1.106.4`. An unset or invalid value fails the play before the package manager is touched. |
| `tailscale_auth_key` | `""` | Auth key passed to `tailscale up`. It is only used while the node logs in; an already connected node ignores it. |
| `tailscale_up` | `false` | Connect the host to Tailscale. |
| `tailscale_ssh_enable` | `false` | Run the Tailscale SSH server (`tailscale up --ssh`), which permits access per the tailnet policy. |
| `tailscale_advertise_exit_node` | `false` | Offer the host as an exit node for outbound internet traffic (`--advertise-exit-node`). |
| `tailscale_advertise_routes` | `[]` | Subnet routes to advertise (`--advertise-routes`), as a list of CIDRs with unset host bits, e.g. `["10.99.99.0/24"]`. |
| `tailscale_accept_dns` | unset (`null`) | Accept the tailnet's DNS configuration (`--accept-dns`), i.e. let Tailscale serve the nameservers and search domains the admin panel publishes. Unset omits the flag and lets the Tailscale CLI decide, which is `true` on a Linux client. |
| `tailscale_accept_routes` | unset (`null`) | Accept the subnet routes other tailnet nodes advertise (`--accept-routes`). Unset omits the flag and lets the Tailscale CLI decide, which is `false` on a Linux client. A subnet router should pin this to `false`. |
| `tailscale_hostname` | empty (`""`) | Machine name the node announces to the tailnet (`--hostname`), shown in the admin console and used for the node's MagicDNS name; must be a valid DNS label. Empty omits the flag, which keeps the client default: the OS hostname. Changing it on a connected node is applied by the client at runtime, without re-authentication. |

Pinning the Tailscale release
-----------------------------

`tailscale_version` has no default on purpose: how a node tracks the Tailscale
release train is a decision every operator makes explicitly.

* `present` installs the newest release once; later runs leave the package alone,
  so upgrades only happen when you change the variable.
* `latest` upgrades the package on every run in which Tailscale has published
  something newer.
* an explicit release (`1.106.4`) pins the node; the playbook variable becomes
  the upgrade mechanism. Tailscale's apt and RPM repositories publish versions
  exactly as `x.y.z`, so the same value works everywhere. Current
  ansible-core package modules have no `version` parameter, so the role pins
  through the package name itself: `tailscale=1.106.4` for apt, a
  `tailscale-1.106.4` NEVRA spec for dnf/yum.

Downgrading is the one asymmetry: apt happily replaces a newer installed release
with an older pin, while the role does not force `allow_downgrade` on RPM systems
— moving a pin backwards there surfaces as a dnf error and stays an operator
action.

Connecting is change-aware
--------------------------

Before touching the node, the role reads what the client already does:

* `tailscale status --json` for the runtime state (`BackendState`, `Self.Online`);
* `tailscale debug prefs` for what the node advertises and accepts
  (`AdvertiseRoutes`, `RunSSH`, `WantRunning`, `LoggedOut`, `CorpDNS`, `RouteAll`,
  `Hostname`). Advertising an exit node is stored as the two default routes,
  `0.0.0.0/0` and `::/0`, so the exit node is compared as part of the advertised
  route set; a stored `Hostname` of `""` means the node announces its OS hostname.

`tailscale up --reset` then runs only when that state differs from the variables
above: the node is logged out or stopped, the advertised route set differs (order
and letter case are ignored), the SSH flag differs, a set `tailscale_accept_dns`
or `tailscale_accept_routes` differs from what the client stores, or the stored
`Hostname` differs from `tailscale_hostname` (an empty `tailscale_hostname`
matching an empty stored name is converged). A converged host reports `ok`, and
the task reports `changed` exactly when the node is (re)advertised. If the state
cannot be read, the role assumes drift and converges.

Because `--reset` is used, the flags are authoritative: routes removed from
`tailscale_advertise_routes` are withdrawn, and settings the role does not pass go
back to their Tailscale defaults, so manual `tailscale up` changes on the node are
undone by the next run. A variable left unset is the exception: the role never
reconnects a node *because of* it, so a hand-made change to a setting the role does
not manage survives until something else triggers an `up`.

After a real `tailscale up`, the role waits up to 60 seconds for `BackendState`
to become `Running` and fails if it does not.

`tailscale_ssh_enable` and `tailscale_advertise_exit_node` are independent flags
that the role passes in the same `tailscale up` call: the SSH flag is compared
with the stored `RunSSH` preference, the exit node with the two default routes.
Flipping either one therefore triggers exactly one `(re)advertisement`, and the
node's own Tailscale SSH policy and exit-node approval are decided by the tailnet
admin, not by this role.

Accepting DNS and routes
------------------------

`tailscale_accept_dns` and `tailscale_accept_routes` are the two flags the role is
allowed to leave alone. The default `null` omits `--accept-dns` /
`--accept-routes` from `tailscale up` completely, so the Tailscale CLI decides; on a
Linux client that is `true` for DNS and `false` for routes. A preference the client
never stored is compared as that same CLI default, so setting a variable to the
value the client already uses does not reconnect the node.

The client stores the two settings under its internal preference names, `CorpDNS`
and `RouteAll` - `tailscale up` maps the public flag names onto them - and the role
reads those names as well as the public `AcceptDNS` / `AcceptRoutes` spellings.

Set the variables only when the CLI default is not what the node should do:

* `tailscale_accept_dns: false` keeps the node on the resolver it already has,
  whatever the admin panel publishes (MagicDNS included);
* `tailscale_accept_routes: false` on a node that advertises a subnet - the router
  use case. Installing other nodes' routes on the machine that routes for a subnet
  of its own risks a loop or a blackhole as soon as two advertisements overlap, and
  it silently makes the node a transit hop for subnets its owner did not choose.
  Pinning it also records that decision in the playbook instead of leaving it to a
  client default that a future client could change.

The resulting state is exposed as `tailscale_advertised_state`, so a consuming
play can gate on it:

```yaml
tailscale_advertised_state:
  backend_state: Running
  online: true
  advertised_routes: ['10.99.99.0/24']
  exit_node_advertised: true
  ssh_enabled: false
  accept_dns: false
  accept_routes: false
  needs_up: false
```

`accept_dns` and `accept_routes` are what the node does now: the stored preference,
or the CLI default when the client never stored one - not the role's variables,
which may be unset.

Advertised is not the same as approved
--------------------------------------

The node only speaks for its own advertisement. A subnet route is distributed to
peers after an administrator approves it in the Tailscale admin console, and an
advertised exit node and Tailscale SSH are only usable to the extent the tailnet
policy allows. None of that can be read back reliably from the node, so the role
never waits or fails on it. `Self.AllowedIPs` in `tailscale status --json` lists
what the control plane has actually distributed; an advertised route that is
missing from it is waiting for approval.

A subnet router or exit node must also forward packets. `net.ipv4.ip_forward` and
`net.ipv6.conf.all.forwarding` are intentionally out of scope for this role:
enable them in the playbook that uses it. `tailscale status --json` reports
`Health` warnings such as "Subnet routing is enabled, but IP forwarding is
disabled" while forwarding is missing.

Example Playbook
----------------

```yaml
- name: Subnet router
  hosts: subnet-router
  vars:
    # Required: 'present', 'latest', or a pinned release such as '1.106.4'.
    tailscale_version: present
    tailscale_up: true
    tailscale_auth_key: "{{ vault_tailscale_auth_key }}"
    tailscale_advertise_exit_node: true
    tailscale_advertise_routes:
      - 10.99.99.0/24
    # A router pins this: it routes for its own subnet and must not import the
    # routes other nodes advertise on top of that.
    tailscale_accept_routes: false
  pre_tasks:
    - name: Enable IPv4 forwarding
      ansible.posix.sysctl:
        name: net.ipv4.ip_forward
        value: '1'
        sysctl_set: true
        reload: true
  roles:
    - role: carlosroman.tailscale
  post_tasks:
    - name: Assert the subnet route is advertised
      ansible.builtin.assert:
        that:
          - "'10.99.99.0/24' in tailscale_advertised_state.advertised_routes"
```

Approve the route in the admin console afterwards, otherwise the node advertises
it and the control plane ignores it.

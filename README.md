Ansible Role: Tailscale
=========

Installs and configures [Tailscale](https://tailscale.com/) on RHEL/CentOS or Debian/Ubuntu servers.

Role Variables
--------------

| Variable | Default | Description |
|---|---|---|
| `tailscale_auth_key` | `""` | Auth key passed to `tailscale up`. It is only used while the node logs in; an already connected node ignores it. |
| `tailscale_up` | `false` | Connect the host to Tailscale. |
| `tailscale_ssh_enable` | `false` | Run the Tailscale SSH server (`tailscale up --ssh`), which permits access per the tailnet policy. |
| `tailscale_advertise_exit_node` | `false` | Offer the host as an exit node for outbound internet traffic (`--advertise-exit-node`). |
| `tailscale_advertise_routes` | `[]` | Subnet routes to advertise (`--advertise-routes`), as a list of CIDRs with unset host bits, e.g. `["10.99.99.0/24"]`. |

Connecting is change-aware
--------------------------

Before touching the node, the role reads what the client already does:

* `tailscale status --json` for the runtime state (`BackendState`, `Self.Online`);
* `tailscale debug prefs` for what the node advertises (`AdvertiseRoutes`,
  `RunSSH`, `WantRunning`, `LoggedOut`). Advertising an exit node is stored as
  the two default routes, `0.0.0.0/0` and `::/0`, so the exit node is compared as
  part of the advertised route set.

`tailscale up --reset` then runs only when that state differs from the variables
above: the node is logged out or stopped, the advertised route set differs (order
and letter case are ignored), or the SSH flag differs. A converged host reports
`ok`, and the task reports `changed` exactly when the node is (re)advertised. If
the state cannot be read, the role assumes drift and converges.

Because `--reset` is used, the flags are authoritative: routes removed from
`tailscale_advertised_routes` are withdrawn, and settings the role does not pass
(for example `--accept-routes`) go back to their Tailscale defaults, so manual
`tailscale up` changes on the node are undone by the next run.

After a real `tailscale up`, the role waits up to 60 seconds for `BackendState`
to become `Running` and fails if it does not.

`tailscale_ssh_enable` and `tailscale_advertise_exit_node` are independent flags
that the role passes in the same `tailscale up` call: the SSH flag is compared
with the stored `RunSSH` preference, the exit node with the two default routes.
Flipping either one therefore triggers exactly one `(re)advertisement`, and the
node's own Tailscale SSH policy and exit-node approval are decided by the tailnet
admin, not by this role.

The resulting state is exposed as `tailscale_advertised_state`, so a consuming
play can gate on it:

```yaml
tailscale_advertised_state:
  backend_state: Running
  online: true
  advertised_routes: ['10.99.99.0/24']
  exit_node_advertised: true
  ssh_enabled: false
  needs_up: false
```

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
    tailscale_up: true
    tailscale_auth_key: "{{ vault_tailscale_auth_key }}"
    tailscale_advertise_exit_node: true
    tailscale_advertise_routes:
      - 10.99.99.0/24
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

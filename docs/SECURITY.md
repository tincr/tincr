# Security model

A mesh VPN has two kinds of attackers: those outside the mesh and those who are already a member of it.
Tincr protects you well against outsiders. By default, it does **not** protect you against a malicious member.

If all nodes in the mesh belong to you, the defaults are fine.
If you want to invite a friend, a customer or a CI runner, read on before you hand out the invitation.

## Protection against outsiders

All traffic between nodes is encrypted and authenticated with SPTPS, tinc's own transport protocol
(see [PROTOCOL.md](PROTOCOL.md#sptps) for the details). It provides:

- **Authentication.** Both ends prove their identity with their Ed25519 key.
- **Confidentiality and integrity.** Nobody on the network path can read or modify the traffic.
- **Forward secrecy.** A key stolen later does not decrypt traffic recorded earlier.
- **Replay protection.** Recorded packets cannot be sent again.

This also holds for traffic that is relayed through other nodes: a relay forwards packets without being able to decrypt them.

## Post-quantum key exchange

An attacker can record encrypted traffic today and decrypt it once quantum computers are able to break X25519.
With `SPTPSKex = x25519-mlkem768`, tincr combines X25519 with ML-KEM-768, which is designed to resist quantum computers.
An attacker would have to break both to read the recorded traffic.

New nodes use it by default: `tinc init` adds the setting to the host file, and invitations pass it on if the inviting node uses it.
Existing nodes keep their configuration. To enable it for one of them, add this line to its host file and copy the file to all other nodes:

```conf
# hosts/NAME
SPTPSKex = x25519-mlkem768
```

Two nodes use it with each other if both of their host files contain this line. Otherwise they use X25519, which is also the case for connections to tinc nodes.

Both nodes decide this from their own copies of the two host files.
**If the copies differ, the nodes cannot connect** and log `BadKex`. The setting is therefore ignored in `tinc.conf`, which other nodes cannot see.

It adds about 2.3 KB to each handshake and does not affect throughput.
Joining a network with an invitation always uses X25519. The invitation contains no private keys, but an attacker who records it could later read the configuration that is sent to the new node.

## What a malicious member can do

**By default, every member of the mesh is trusted to make routing decisions for the entire mesh.**
Nodes announce subnets and connections to their neighbours, which forward these announcements to the rest of the mesh.
The announcements are not signed by the node they are about.
If B announces that C owns `10.0.0.0/8`, the other nodes cannot verify that this really came from C.

This is part of the tinc 1.1 protocol, and tincr keeps it to stay compatible. A malicious member can:

- **Hijack traffic.** It can announce any subnet as its own (`ADD_SUBNET`). Traffic for these addresses is then sent to it, and it can read or drop it.
- **Redirect traffic.** It can invent connections between other nodes (`ADD_EDGE`) to pull their traffic through itself or away from a victim. It cannot decrypt this traffic, but it can drop it.
- **Split the mesh.** It can announce that connections between other nodes are gone (`DEL_EDGE`).
- **Overload other nodes.** It can flood the mesh with announcements that every node has to process.

## Restricting members

Two options in `tinc.conf` limit what a member can do. Both are off by default, as in tinc 1.1.

- **`StrictSubnets = yes`** only accepts subnets that are listed in your local `hosts/NAME` file of the node that announces them.
  This prevents hijacking. Use it if nodes belong to different people or run on hardware you do not control.
  It only protects the node it is set on, so set it on every node.
- **`TunnelServer = yes`** is meant for a central hub whose clients should not influence each other.
  The hub ignores what a client announces about other nodes and does not pass announcements on. It implies `StrictSubnets`.

Some attacks remain possible. `StrictSubnets` does not check announced connections, so a member can still redirect traffic or split the mesh.
With either option, a member can still drop traffic for its own subnets or flood the nodes it is connected to.

### Example configuration

```conf
# tinc.conf
StrictSubnets = yes
# On a hub that should isolate its clients from each other, also set:
# TunnelServer = yes
Broadcast = no
AutoConnect = no        # only connect to nodes listed in ConnectTo
```

```conf
# hosts/NAME: list every subnet that NAME is allowed to use
Subnet = 10.42.7.0/24
Ed25519PublicKey = ...
```

With `StrictSubnets`, the `hosts/` directory decides who may use which addresses.
Review changes to it as carefully as you would review firewall rules.
Restart tincd after changing it, as a reload does not pick up all changes yet.

## Sandboxing the daemon

On Linux, tincd can limit its own file access, so that a bug in it does less damage.
It uses Landlock, which needs kernel 5.13 or newer. Set `Sandbox` in `tinc.conf`:

| Value | File access | Hook scripts | Without Landlock support |
| --- | --- | --- | --- |
| `none` (default) | not restricted | work | - |
| `normal` | only the files tincd needs | scripts that need an interpreter, such as `#!/bin/sh`, fail | logs a warning and continues |
| `high` | only the files tincd needs | never run | refuses to start |

The sandbox starts after `tinc-up` has run, so `tinc-up` normally works with every setting.
The exception is `DeviceStandby = yes`, where `tinc-up` runs later.
All later scripts, including `tinc-down`, `host-up` and `subnet-up`, are affected.

The sandbox only covers files. It does not restrict system calls or network access.

## Reporting security issues

Please do not open a public issue for security problems.
Report them privately through [GitHub security advisories](https://github.com/tincr/tincr/security/advisories/new) instead.

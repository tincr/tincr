# tincr

tincr connects your machines into one private network (a mesh VPN),
even when they sit behind home routers or firewalls. Nodes connect
to each other directly where possible. There is no central server that
all traffic passes through.

It is written in Rust and compatible with
[tinc 1.1](https://github.com/gsliepen/tinc), so it can join or replace
an existing tinc mesh (see [Compatibility](#compatibility-with-tinc)).

## Install

```sh
# cargo
cargo install --git https://github.com/Mic92/tincr --locked tincd
ln -s tincd ~/.cargo/bin/tinc # or use `tincd ctl`

# nix (provides tincd, tinc, tinc-auth)
nix build github:Mic92/tincr#packages.x86_64-linux.tincd
```

> **Older x86_64 CPUs:** the default build targets `x86-64-v3`
> (Haswell/2013+, AVX2) and crashes with `SIGILL` on older or
> low-power chips (pre-Haswell, Atom, AMD Jaguar). Use the
> runtime-dispatched build instead:
>
> ```sh
> nix build github:Mic92/tincr#packages.x86_64-linux.tincd-compat
> ```

### Android

- **Obtainium:** add `https://github.com/tincr/tincr`.
- **F-Droid:** add the repository
  `https://tincr.github.io/tincr/repo?fingerprint=E3B370C2EC784B15CA4FC254B74EE6EF5786E3FB5FE1E4A0391BA56DA637EF12`.

Both offer the same APK. [docs/ANDROID.md](docs/ANDROID.md) shows how to
add a phone to your network.

### Home Assistant

In the app store of Home Assistant, add the repository
`https://github.com/tincr/tincr` and install **tincr**. The
**Documentation** tab of the app shows how to join a network
([homeassistant/tincr/DOCS.md](homeassistant/tincr/DOCS.md)).

## Getting started

[docs/QUICKSTART.md](docs/QUICKSTART.md) sets up a two-node mesh.
It also has a NixOS example.

Adding a machine to an existing mesh takes two commands:

```sh
# on an existing node
tinc -n myvpn invite laptop

# on the new machine, paste the printed URL
tinc -n myvpn join <URL>
```

## Features

### Connectivity

- **NAT traversal (UDP/TCP hole punching).** Most devices sit behind a NAT or firewall that blocks incoming connections.
  Nodes discover their public addresses through other nodes in the mesh and use UDP hole punching to connect directly, usually without port forwarding.
  If UDP is blocked, tincr can also punch through firewalls with TCP, as long as there is no NAT in between (see [docs/PUNCH.md](docs/PUNCH.md)).
- **UDP and TCP support.** Tincr prefers UDP for performance and falls back to TCP, since some networks (e.g. guest Wi-Fis) block UDP.
  If no direct connection is possible, traffic is relayed through other nodes. Relays cannot decrypt it.
- **Latency-based routing.** When traffic has to be relayed, tincr picks
  the lowest-latency path among those with the fewest hops. It
  keeps measuring while connected and updates its routes, ignoring small
  differences to avoid flapping. With `AutoConnect`, nodes that exchange a lot of traffic
  through a relay also try to connect directly.
- **UPnP support** (`UPnP=yes`).
  UPnP is a protocol widely supported by home routers to open up incoming ports.
  Some routers, e.g. the Fritzbox, may need to be configured to enable it.

### Everyday use

- **Invitations.** `tinc invite` prints a one-time URL (also as a QR code for Android),
  `tinc join` uses it to enroll a new node. The key is generated on the device instead of having to be copied around.
- **Mobile (battery) friendly relay mode.** Mesh VPNs can be chatty and cause significant battery drain on mobile devices.
  In this mode (`OnDemand = yes`), an idle device goes to sleep and registers with a relay that wakes it up if traffic arrives.
  It learns for each network how often the connection to the relay needs a keepalive in order to maintain
  the firewall/NAT state of the router (see [docs/ANDROID.md](docs/ANDROID.md)).
- **DNS hostnames (like Tailscale's MagicDNS).** With `DNSAddress` and `DNSSuffix` set,
  `ssh laptop.vpn` just works: the daemon answers DNS queries for
  `NODE.SUFFIX` (and reverse lookups) straight from its routing
  table. See [docs/DNS.md](docs/DNS.md).
- **Web auth from mesh identity (similar to Tailscale's identity support).** `tinc-auth` is an nginx
  `auth_request` backend (`Tinc-Node`/`Tinc-Subnet` headers) and an
  OIDC provider for apps like Gitea and Grafana: being on the mesh
  is the login. See [docs/AUTH.md](docs/AUTH.md).

### Performance and encryption

- **Fast.** Tailscale pioneered many tricks to enable high-throughput VPNs in userspace.
  Tincr uses efficient system calls to reach multi-gigabit throughput by batching multiple packets in one system call (GSO/GRO on Linux, `sendmsg_x` on macOS) and
  leverages CPU-specific instructions for cryptography (e.g. AVX-512 for ChaCha20, AES-NI for AES).
  On a Ryzen AI 7 350, we measured **3.2 Gbit/s** with a single flow and ChaCha20 (**5.7 Gbit/s** with AES).
  On Linux, it can also make use of multiple cores by spreading the traffic of multiple peers across them (`Shards`, on by default).
  With sharding, we measured 8.6 Gbit/s aggregate from 4 peers.
- **Post-quantum key exchange.**
  Adds ML-KEM-768 on top of X25519, so recorded traffic stays
  secret even against a future quantum computer.
  It is enabled by default for new nodes (see [docs/SECURITY.md](docs/SECURITY.md#post-quantum-key-exchange)).
- **AES encryption as an option** (`SPTPSCipher = aes-256-gcm`).
  The default is ChaCha20-Poly1305. On CPUs with AES hardware,
  AES-256-GCM roughly doubles single-flow throughput.
  It needs to be set in the host files of both nodes, otherwise the default is used.

## Documentation

| Topic | Read |
|---|---|
| First mesh setup | [docs/QUICKSTART.md](docs/QUICKSTART.md) |
| Adding an Android phone | [docs/ANDROID.md](docs/ANDROID.md) |
| Day-to-day operation: reloads, logs, `tinc` cheatsheet | [docs/OPERATING.md](docs/OPERATING.md) |
| Debugging a broken mesh | [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) |
| Firewall configuration | [docs/FIREWALL.md](docs/FIREWALL.md) |
| NixOS | [docs/NIXOS.md](docs/NIXOS.md) |
| DNS over the VPN | [docs/DNS.md](docs/DNS.md) |
| Security model | [docs/SECURITY.md](docs/SECURITY.md) |
| Mixing tincr and tinc nodes | [docs/COMPAT.md](docs/COMPAT.md) |
| Internals | [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/PROTOCOL.md](docs/PROTOCOL.md) |

Man pages: `tincd(8)`, `tinc(8)`, `tinc.conf(5)`, `tinc-auth(8)`.

## Compatibility with tinc

tincr interoperates with tinc 1.1pre18 nodes on the same mesh, as
long as the tinc nodes set `ExperimentalProtocol=yes`. Differences:

- Only Ed25519 node keys are supported. Peers without an
  `Ed25519PublicKey` are refused. The legacy RSA-based meta
  protocol is not implemented (`generate-rsa-keys` is a no-op
  stub).
- `SPTPSCipher` and `SPTPSKex` are tincr extensions. Connections to
  tinc nodes use ChaCha20-Poly1305 and X25519.
- There is no `tincctl` binary. The `tinc` CLI covers the same
  functionality.
- `tinc init` is non-interactive and does not probe for a free port.
- `USR1`/`USR2` signals are ignored. Use `tinc dump …` instead.
- New config keys are silently ignored by the tinc daemon.

Details and the full key-by-key matrix: [docs/COMPAT.md](docs/COMPAT.md).

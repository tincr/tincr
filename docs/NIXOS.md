# NixOS

The flake provides the NixOS module `services.tincr`.
It configures your networks and host files,
runs tincd as an unprivileged user and can set up [DNS for the mesh](#dns).

The network interface is managed by systemd-networkd,
so the module sets `networking.useNetworkd = true` by default.
This affects all network interfaces of the machine.
Check your existing network configuration before you deploy.

## Example

```nix
{
  inputs.tincr.url = "github:Mic92/tincr";

  outputs = { self, nixpkgs, tincr, ... }: {
    nixosConfigurations.alpha = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        tincr.nixosModules.tincr
        ({ config, ... }: {
          services.tincr.networks.mesh = {
            nodeName = "alpha";
            ed25519PrivateKeyFile = "/var/lib/tincr/mesh/ed25519_key.priv";
            addresses = [ "10.21.0.1/16" ];
            connectTo = [ "beta" ];
            openFirewall = true;
            hosts = {
              alpha = ''
                Subnet = 10.21.0.1/32
                Ed25519PublicKey = ...
              '';
              beta = ''
                Address = beta.example.com
                Subnet = 10.21.0.2/32
                Ed25519PublicKey = ...
              '';
            };
          };

          # Optional: the `tinc` command for the administrator
          environment.systemPackages = [ config.services.tincr.package ];
        })
      ];
    };
  };
}
```

`hosts` contains one entry for each node in the network, including the machine itself.

## Private key

The module does not generate the private key. Create it on the machine as root before you deploy:

```sh
install -d -m 0700 /var/lib/tincr/mesh
nix shell github:Mic92/tincr#tincd -c \
  tinc -c /var/lib/tincr/mesh generate-ed25519-keys
cat /var/lib/tincr/mesh/ed25519_key.pub
```

The last command prints the `Ed25519PublicKey` line for `hosts`.

If you use a secrets tool such as sops-nix or agenix,
set `ed25519PrivateKeyFile` to the path of the decrypted file.
The file only needs to be readable by root.

## DNS

With `dns.enable`, you can reach other nodes by name, e.g. `beta.mesh`:

```nix
services.tincr.networks.mesh.dns = {
  enable = true;
  suffix = "mesh";
  address4 = "10.21.0.53";
};
```

`address4` is the address on which tincd answers DNS queries.
Pick an unused one from the range of your network.
The module enables systemd-resolved and configures it to send only queries for `*.mesh` to tincd.

See [DNS.md](DNS.md) for the names that can be resolved.

## Multiple networks

Each network needs its own port. The default is 655:

```nix
services.tincr.networks = {
  mesh = {
    listenPort = 655;
    # ...
  };
  staging = {
    listenPort = 656;
    # ...
  };
};
```

The configuration of each network is stored in `/etc/tinc/NETWORK`,
its service is called `tincr-NETWORK`.

## Inviting other devices

Run `tinc invite` as the user `tincr`, for example to add a phone:

```sh
sudo -u tincr tinc -n mesh invite phone
```

`/etc/tinc` is read-only on NixOS.
When the phone joins, tincd therefore stores its host file in `/var/lib/tincr/mesh/hosts`.
Files in this directory take precedence over `hosts` in your NixOS configuration.
If you add the phone to `hosts` later, delete its file there after the deployment.
Otherwise, later changes to `hosts` have no effect for this node.

## Joining a network by invitation

`tinc join` normally writes a complete configuration.
On NixOS, the configuration comes from the module, so you only need the key:

```sh
tinc join --identity-only=./secrets/web1-tinc.priv URL
```

This registers the new node with the inviting node and saves its private key to the given file.
You can run it on any machine, for example where you manage your secrets.
Encrypt the key, deploy it and set `ed25519PrivateKeyFile` to its path.
Without `=FILE`, the key is printed to stdout, so that you can pipe it into a secrets tool.

On the inviting node, an `invitation-accepted` script can add the new host file to your repository automatically.

## Socket activation

By default, systemd opens the TCP port and passes it to tincd. The port stays open while tincd restarts.
Set `socketActivation = false` to let tincd open the port itself. tincd is started at boot in both cases.

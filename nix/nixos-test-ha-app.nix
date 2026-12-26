# The Home Assistant app image, started as the Supervisor starts it:
# host network, NET_ADMIN, /dev/net/tun, and the options of the user in
# /data/options.json. `ha` joins the mesh of `alpha` by invitation.
{
  testers,
  iproute2,
  tincd,
  image,
}:
let
  ref = "${image.imageName}:${image.imageTag}";
  docker = "docker run --init --network host --cap-add NET_ADMIN --device /dev/net/tun -v /data:/data";
in
testers.runNixOSTest {
  name = "tincr-ha-app";

  nodes = {
    alpha = {
      environment.systemPackages = [ tincd ];
      networking.firewall.allowedTCPPorts = [ 655 ];
      networking.firewall.allowedUDPPorts = [ 655 ];
    };
    ha = {
      virtualisation.docker.enable = true;
      virtualisation.diskSize = 2048;
      boot.kernelModules = [ "tun" ];
    };
  };

  testScript =
    { nodes, ... }:
    ''
      import json

      start_all()

      alpha.succeed(
          "tinc -n mesh init alpha",
          "tinc -n mesh add Subnet 10.30.0.1",
          "tinc -n mesh add Address ${nodes.alpha.networking.primaryIPAddress}",
          # A transient unit has no iproute2 on its PATH.
          "printf '#!/bin/sh\\n${iproute2}/bin/ip link set dev $INTERFACE up\\n${iproute2}/bin/ip addr add 10.30.0.1/24 dev $INTERFACE\\n' > /etc/tinc/mesh/tinc-up",
          "systemd-run --unit=tincd-mesh tincd -n mesh -D",
      )
      alpha.wait_for_open_port(655)

      ha.wait_for_unit("docker.service")
      ha.succeed("docker load -i ${image}", "mkdir /data")

      def set_options(options):
          ha.succeed(f"cat > /data/options.json <<'EOF'\n{json.dumps(options)}\nEOF")

      with subtest("a first start without an invitation fails with a hint"):
          set_options({"addresses": [], "log_level": "info"})
          out = ha.fail("${docker} --rm ${ref} 2>&1")
          assert "Invitation URL" in out, out

      with subtest("the first start joins by invitation"):
          url = alpha.succeed("tinc -n mesh invite ha").strip()
          set_options({"invite_url": url, "addresses": ["10.30.0.2/24"], "log_level": "info"})
          ha.succeed("${docker} -d --name tincr ${ref}")
          ha.wait_until_succeeds("ping -c1 -W2 10.30.0.1", timeout=60)
          # The invitation has no Subnet. alpha has a route to ha only if
          # the app announced the address.
          alpha.wait_until_succeeds("ping -c1 -W2 10.30.0.2", timeout=30)

      with subtest("the tinc CLI in the container reaches the daemon"):
          ha.succeed("docker exec tincr tinc -c /data/tinc dump nodes | grep -q '^alpha '")

      with subtest("a restart keeps the identity and ignores the used invitation"):
          key = ha.succeed("cat /data/tinc/ed25519_key.priv")
          ha.succeed("docker restart tincr")
          ha.wait_until_succeeds("ping -c1 -W2 10.30.0.1", timeout=60)
          assert ha.succeed("cat /data/tinc/ed25519_key.priv") == key
          ha.succeed("test \"$(docker inspect -f '{{.State.Running}}' tincr)\" = true")

      with subtest("a new address option applies on the next start"):
          set_options({"addresses": ["10.30.0.2/24", "fd30::2/64"], "log_level": "debug"})
          ha.succeed("docker restart tincr")
          ha.wait_until_succeeds("ip -6 addr show | grep -q fd30::2/64", timeout=60)
    '';
}

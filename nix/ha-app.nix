# Container image of the Home Assistant app in homeassistant/tincr. The
# Supervisor pulls it by the `image` and `version` of the app manifest,
# so both come from there.
{
  lib,
  stdenv,
  dockerTools,
  buildEnv,
  writeShellApplication,
  busybox,
  jq,
  tincd,
}:
let
  manifest = lib.splitString "\n" (builtins.readFile ../homeassistant/tincr/config.yaml);
  # Value of a top-level `key: "value"` line of the manifest.
  field =
    key:
    let
      matches = lib.filter (m: m != null) (map (builtins.match ''${key}: "(.*)"'') manifest);
    in
    assert lib.assertMsg (
      lib.length matches == 1
    ) "homeassistant/tincr/config.yaml: expected one line `${key}: \"...\"`";
    lib.head (lib.head matches);

  version = field "version";
  # The names that Home Assistant uses for the architectures.
  arch =
    {
      x86_64 = "amd64";
      aarch64 = "aarch64";
    }
    .${stdenv.hostPlatform.parsed.cpu.name};

  run = writeShellApplication {
    name = "tincr-app";
    runtimeInputs = [
      tincd
      jq
      busybox
    ];
    text = builtins.readFile ./ha-app/run.sh;
  };
in
assert lib.assertMsg (
  version == tincd.version
) "homeassistant/tincr/config.yaml has version ${version}, but Cargo.toml has ${tincd.version}";
dockerTools.buildLayeredImage {
  name = lib.replaceStrings [ "{arch}" ] [ arch ] (field "image");
  tag = version;
  # For `docker exec`: tinc and a shell on PATH.
  contents = [
    (buildEnv {
      name = "tincr-app-root";
      paths = [
        tincd
        busybox
      ];
      pathsToLink = [ "/bin" ];
    })
  ];
  # /var/run: tincd and the tinc CLI find the control socket there.
  extraCommands = "mkdir -p data tmp var/run";
  config = {
    Entrypoint = [ (lib.getExe run) ];
    Env = [ "PATH=/bin" ];
    Labels = {
      "io.hass.version" = version;
      "io.hass.type" = "app";
      "io.hass.arch" = arch;
    };
  };
}

# Tests of the platform-independent Swift code of the iOS app.
{
  swiftPackages,
  swift,
  swiftpm,
}:
swiftPackages.stdenv.mkDerivation {
  name = "tincr-kit-test";
  src = ../ios/TincrKit;
  nativeBuildInputs = [
    swift
    swiftpm
  ];
  buildPhase = ''
    runHook preBuild
    # The default build system signs with /usr/bin/codesign_allocate, which
    # needs Apple's developer tools.
    swift test --build-system native --disable-sandbox --disable-xctest
    runHook postBuild
  '';
  installPhase = "touch $out";
}

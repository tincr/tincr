# The scripts of the iOS app that run without Xcode, and shellcheck for all.
{
  runCommand,
  openssl,
  shellcheck,
}:
runCommand "ios-scripts"
  {
    nativeBuildInputs = [
      openssl
      shellcheck
    ];
  }
  ''
    cp ${../ios}/*.sh .
    patchShebangs .
    shellcheck *.sh
    ./testflight-secrets-test.sh
    touch $out
  ''

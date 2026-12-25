# tincr for iOS

`App` is the app, `Tunnel` the VPN extension that runs tincd, and `TincrKit`
the code that needs neither. tincd itself comes from `crates/tincr-embed`.

## Build

You need Xcode 26.6, XcodeGen and Rust:

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
ios/build.sh
open ios/Tincr.xcodeproj
```

Without Xcode, `nix build .#checks.aarch64-darwin.tincr-kit` tests `TincrKit`.

## Run on an iPhone

The VPN does not work in the simulator. An iPhone needs a build signed by a
member of the paid Apple Developer Program. Put your values into
`ios/Local.xcconfig`:

```
DEVELOPMENT_TEAM = ABCDE12345
BUNDLE_ID = org.example.tincr
```

Then run `ios/build.sh` and choose your iPhone in Xcode.

## TestFlight

The workflow `TestFlight` builds `main`, signs it and uploads it for internal
testers. Start it by hand on GitHub. `BUNDLE_ID` in `Config.xcconfig` must be
the one registered at Apple.

The secrets are in the environment `testflight` on GitHub. It must allow only
the branch `main` and require a review, or everybody who can push a branch can
read them.

To set them up, make a key and a certificate request in an empty directory:

```sh
openssl req -new -newkey rsa:2048 -nodes -keyout tincr.key -subj /CN=tincr -out tincr.csr
```

Give `tincr.csr` to an admin of the Apple account and keep `tincr.key` to
yourself. Put these files next to the key:

- `distribution.cer`: the *Apple Distribution* certificate made from `tincr.csr`
- `app.mobileprovision`, `tunnel.mobileprovision`: an App Store profile for each
  of the two bundle IDs, made with this certificate
- `AuthKey_….p8`: the individual API key of an App Store Connect user with the
  role Developer and access to tincr only. Team keys reach all apps.

Then run `ios/testflight-secrets.sh DIRECTORY` and delete the directory. After a
year the certificate expires, and all of this is needed again.

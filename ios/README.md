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

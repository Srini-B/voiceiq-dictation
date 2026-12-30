#!/bin/bash
# Rebuild on macOS with Xcode and rustup. No model files enter the app.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
revision=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
git init -q "$work"
cd "$work"
git fetch --depth 1 --filter=blob:none https://github.com/dkaraush/tinyasr.git "$revision"
git checkout FETCH_HEAD -- Cargo.toml src include LICENSE
# SwiftPM flattens static XCFramework headers into one shared include folder.
mkdir include/CTinyASR
mv include/*.h include/CTinyASR/
cat > include/CTinyASR/module.modulemap <<'EOF'
module CTinyASR {
    header "tinyasr.h"
    header "tinylid.h"
    export *
}
EOF
export RUSTUP_TOOLCHAIN=1.101.0 MACOSX_DEPLOYMENT_TARGET=14.0 IPHONEOS_DEPLOYMENT_TARGET=18.0
rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
for arch in aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
    rustup target add "$arch"
    cargo build --release --features c-api --target "$arch"
done
mkdir mac sim ios
lipo -create target/{aarch64,x86_64}-apple-darwin/release/libtinyasr.a -output mac/libCTinyASR.a
lipo -create target/{aarch64-apple-ios-sim,x86_64-apple-ios}/release/libtinyasr.a -output sim/libCTinyASR.a
cp target/aarch64-apple-ios/release/libtinyasr.a ios/libCTinyASR.a
xcodebuild -create-xcframework -library mac/libCTinyASR.a -headers include \
    -library sim/libCTinyASR.a -headers include -library ios/libCTinyASR.a -headers include \
    -output "$work/CTinyASR.xcframework"
rm -rf "$here/CTinyASR.xcframework"
cp -R CTinyASR.xcframework "$here/"

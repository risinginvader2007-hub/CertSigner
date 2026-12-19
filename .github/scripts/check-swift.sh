#!/bin/bash
# Type-checks every Swift file and compiles the shaders without building OpenSSL or zsign: minutes less
# than a build, for finding mistakes. It proves nothing about linking or behaviour; the tests do.
set -uo pipefail
out=$(mktemp -d); sdk=$(xcrun --sdk iphonesimulator --show-sdk-path); target=arm64-apple-ios26.0-simulator
platform=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)
git clone -q --depth 1 --branch 0.9.19 https://github.com/weichsel/ZIPFoundation "$out/zip"
common=(-sdk "$sdk" -target "$target" -swift-version 5 -parse-as-library -module-cache-path "$out/cache" -I "$out" -suppress-warnings)
xcrun swiftc "${common[@]}" -emit-module -module-name ZIPFoundation -emit-module-path "$out/ZIPFoundation.swiftmodule" \
  $(find "$out/zip/Sources" -name "*.swift") || exit 1
# The app's own warnings are wanted, and every file's mistakes, not the first file's.
common=("${common[@]/-suppress-warnings/-no-color-diagnostics}" -continue-building-after-errors -j 4)
bridge=(-import-objc-header Sources/Bridging/CertSigner-Bridging-Header.h -Xcc -IVendor/ZSignBridge)
app=$(find Sources MotionLab/Core MotionLab/UI -name "*.swift" ! -name PrismSigningInstrument.swift)
failed=0
echo "== app (debug)"
xcrun swiftc "${common[@]}" "${bridge[@]}" -D DEBUG -Onone -enable-testing -wmo -emit-module \
  -module-name CertSigner -emit-module-path "$out/CertSigner.swiftmodule" $app >"$out/module.log" 2>&1; echo "module: exit $?"; ls "$out"
xcrun swiftc "${common[@]}" "${bridge[@]}" -D DEBUG -typecheck -module-name CertSigner $app || failed=1
echo "== app (release)"
xcrun swiftc "${common[@]}" "${bridge[@]}" -typecheck -module-name CertSigner $app 2>&1 | grep "error:" && failed=1
if [ -f "$out/CertSigner.swiftmodule" ]; then
  xc=(-F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib" -enable-testing)
  echo "== tests"
  xcrun swiftc "${common[@]}" "${xc[@]}" -Xcc -IVendor/ZSignBridge -D DEBUG -typecheck -module-name CertSignerTests $(find Tests MotionLab/Tests -name "*.swift") || failed=1
  echo "== ui tests"
  xcrun swiftc "${common[@]}" "${xc[@]}" -D DEBUG -typecheck -module-name CertSignerUITests $(find UITests -name "*.swift") || failed=1
else tail -20 "$out/module.log"; echo "error: the app's module couldn't be made, so the tests weren't checked"; failed=1; fi
echo "== shaders"
for f in $(git ls-files "*.metal"); do xcrun -sdk iphonesimulator metal -std=metal3.2 -mios-simulator-version-min=26.0 -c "$f" -o "$out/shader.air" || failed=1; done
exit $failed

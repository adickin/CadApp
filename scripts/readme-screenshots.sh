#!/bin/zsh
# Makes the README's pictures (docs/images/) by driving the real app in
# AppTests/Docs/ReadmeScreenshots.swift, on an iPhone and an iPad simulator.
#
#   scripts/readme-screenshots.sh
#
# CADAPP_SIM / CADAPP_IPAD_SIM pick the simulators.
set -euo pipefail
cd "${0:A:h}/.."

IPHONE="${CADAPP_SIM:-95C07D11-79C1-4C7E-BC54-A25AB1216F61}"       # iPhone 17 Pro
IPAD="${CADAPP_IPAD_SIM:-C20642E2-0256-40EF-A9B8-A94CC23ABC13}"    # iPad Pro 13-inch (M4)
DD="${CADAPP_DERIVED_DATA:-${TMPDIR:-/tmp}/cadapp-test-dd}"
OUT="$(mktemp -d)"
mkdir -p docs/images
xcodegen generate -q

for sim in "$IPHONE" "$IPAD"; do
  xcrun simctl boot "$sim" 2>/dev/null || true
  TEST_RUNNER_README_SHOTS=1 TEST_RUNNER_APP_SCREENSHOTS="$OUT" \
    xcodebuild test -project CadApp.xcodeproj -scheme CadApp -destination "id=$sim" -derivedDataPath "$DD" \
      -only-testing:CadAppTests/ReadmeScreenshots > "$DD/last-readme.log" 2>&1 \
    || { grep -E " error:|failed \(" "$DD/last-readme.log" | tail -20; echo "full log: $DD/last-readme.log"; exit 1; }
done

# Half size, JPEG: plenty for a README, a fraction of the bytes in git.
rm -f docs/images/*.png docs/images/*.jpg
for png in "$OUT"/*.png; do
  sips --resampleWidth $(( $(sips -g pixelWidth "$png" | awk '/pixelWidth/ {print $2}') / 2 )) \
    -s format jpeg -s formatOptions 80 "$png" --out "docs/images/${png:t:r}.jpg" > /dev/null
done
ls -l docs/images

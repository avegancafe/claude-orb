#!/bin/sh
# Runs the test suite. With Command Line Tools only (no Xcode), swift-testing's
# Testing.framework lives outside the default search paths, and SwiftPM only
# runs swift-testing tests when that path is passed on the command line.
# Extra arguments go straight to `swift test` (e.g. --filter Offscreen).
set -eu
cd "$(dirname "$0")/.."
clt="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
case "$(xcode-select -p 2>/dev/null)" in
  /Library/Developer/CommandLineTools*)
    # The CLT ship swift-testing's Foundation cross-import overlay
    # (_Testing_Foundation) without its module, so `import Foundation` next to
    # `import Testing` fails to compile. Tests don't need the overlay; skip it.
    exec swift test \
      -Xswiftc -F -Xswiftc "$clt" \
      -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
      -Xlinker -F -Xlinker "$clt" \
      -Xlinker -rpath -Xlinker "$clt" \
      "$@" ;;
  *)
    exec swift test "$@" ;;
esac

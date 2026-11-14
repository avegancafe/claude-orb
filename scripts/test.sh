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
    exec swift test \
      -Xswiftc -F -Xswiftc "$clt" \
      -Xlinker -F -Xlinker "$clt" \
      -Xlinker -rpath -Xlinker "$clt" \
      "$@" ;;
  *)
    exec swift test "$@" ;;
esac

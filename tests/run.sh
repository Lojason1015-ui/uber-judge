#!/bin/sh
cd "$(dirname "$0")" || exit 1
out=$(mktemp -d)
clang $(gnustep-config --objc-flags | sed 's/-MMD//; s/-MP//; s/-fgnu-runtime//') \
  -I"$(gcc -print-file-name=include)" test.m ../UPParse.m ../UPCore.m ../UPRoute.m -o "$out/t" $(gnustep-config --base-libs) -lm && "$out/t"

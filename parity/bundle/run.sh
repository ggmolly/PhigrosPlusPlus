#!/usr/bin/env bash
# temporary (deleted at NJ): makes the built-in bundle of the check (the release's files, as version 1.3.0) and its
# bundle.h, then runs check.lua. args: the release's signed bundle (../mod/out/phigrospp.bundle)
set -euo pipefail
HERE=$(dirname "$(realpath "$0")")
SIGNED=$(realpath "$1")
tail -c +65 "$SIGNED" | perl -0777 -pe 's/^(phigros\+\+ \d+) \S+/$1 1.3.0/' > "$HERE/shim/builtin.bundle"
{
  perl -0777 -ne 'print "static const char builtin[] = {", join(",", unpack("C*", $_)), ",0};\n"' "$HERE/shim/builtin.bundle"
  perl -ne 'chomp; print "static const unsigned char release_key[] = {", join(",", map { hex } /(..)/g), "};\n"' \
    "$HERE/../../phigrospp/release.pub"
} > "$HERE/shim/bundle.h"
DIR=$(mktemp -d)
# the release made for this app and game, for another app, and for other versions of the game
for options in "" -Dnative=13 -Dgame=9.9; do
  (cd "$HERE" && zig build --prefix out $options)
  "$HERE/out/bin/check" "$HERE/check.lua" "$SIGNED" "$DIR/x$options"
done
rm -r "$DIR"

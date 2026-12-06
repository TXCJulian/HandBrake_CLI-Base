#!/bin/sh
# License notices and source archives of the Rust crates statically linked
# through libdovi.
#
# Usage: collect-crates.sh <libdovi source dir> <license dest> <crate dest>
#
# HandBrake builds libdovi with cargo, which downloads its dependencies from
# crates.io into $CARGO_HOME/registry. They end up in both HandBrakeCLI
# binaries, so their notices ship in the image and their sources go into the
# source bundle. Only crates named in libdovi's Cargo.lock are taken; the
# registry also holds cargo-c's own crates, which are a build tool and are
# not linked. Lock entries never downloaded (other platforms' dependencies)
# were not compiled and are skipped.
set -eu
tree=$1
licenses=$2
crates=$3
registry="${CARGO_HOME:-/opt/rust}/registry"
mkdir -p "$licenses" "$crates"

# name-version of every crates.io package in the lock file.
awk '
    /^\[\[package\]\]/ { name = ""; version = ""; next }
    /^name = /    { gsub(/"/, "", $3); name = $3 }
    /^version = / { gsub(/"/, "", $3); version = $3 }
    /^source = "registry\+/ { print name "-" version }
' "$tree/Cargo.lock" | sort -u > /tmp/libdovi-crates.txt

count=0
for crate in $(cat /tmp/libdovi-crates.txt); do
    src=$(ls -d "$registry"/src/*/"$crate" 2>/dev/null | head -n 1 || true)
    [ -n "$src" ] || continue
    cp "$registry"/cache/*/"$crate.crate" "$crates/"
    mkdir -p "$licenses/$crate"
    files=$(cd "$src" && find . -maxdepth 2 -type f \( -iname 'LICENSE*' -o -iname 'LICENCE*' \
        -o -iname 'COPYING*' -o -iname 'NOTICE*' -o -iname 'UNLICENSE*' \))
    if [ -n "$files" ]; then
        for f in $files; do
            mkdir -p "$licenses/$crate/$(dirname "$f")"
            cp "$src/$f" "$licenses/$crate/$f"
        done
    else
        # Some crates state their license only in Cargo.toml.
        grep -E '^(license|license-file|authors|repository) *=' "$src/Cargo.toml" \
            > "$licenses/$crate/LICENSE-from-Cargo.toml.txt" || true
        [ -s "$licenses/$crate/LICENSE-from-Cargo.toml.txt" ] \
            || { echo "no license information for crate $crate" >&2; exit 1; }
    fi
    count=$((count + 1))
done
[ "$count" -gt 0 ] || { echo "no libdovi crates found in $registry" >&2; exit 1; }
echo "libdovi: $count crate(s)"

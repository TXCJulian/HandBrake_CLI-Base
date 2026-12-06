#!/bin/sh
# Usage: <registry tags, one per line> | next-build-number.sh <version>
#
# Prints the next build number for <version> (e.g. 1.11.2-svthdr4.3.1): one
# more than the highest N among existing "<version>-<N>" tags, or 1 if there
# are none. Computed from the registry rather than a CI run counter, so the
# immutable <version>-<N> tags never repeat even across re-runs or a move to
# another CI system. (Port of Whisper_Lyric-Transcriber's script, minus its
# per-variant suffix: this image has one variant.)
set -eu
version=$1
# Match dots literally; a bracket class avoids backslash-escaping differences.
escaped=$(printf '%s' "$version" | sed 's/[.]/[.]/g')
max=$(grep -E "^${escaped}-[0-9]+\$" \
    | sed -E "s/^${escaped}-([0-9]+)\$/\1/" \
    | sort -n | tail -n 1 || true)
echo $(( ${max:-0} + 1 ))

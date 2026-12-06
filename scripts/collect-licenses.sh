#!/bin/sh
# Copy every license/notice file of each built HandBrake contrib module.
#
# Usage: collect-licenses.sh <build/contrib dir> <destination dir>
#
# For each module dir under <build/contrib>, the extracted source tree (the
# subdirectory HandBrake unpacked the tarball into) is searched for license and
# notice files, which are copied with their relative paths kept. Header-only
# packages (NVIDIA's nv-codec-headers, AMD's AMF headers) carry their license
# only as a comment at the top of each header; for a module without any
# license file, that comment block is extracted from the first header holding
# a license grant and saved as LICENSE-from-header.txt, naming its source file. Only dirs
# HandBrake actually extracted a module into count (they hold a
# .stamp.<module>.extract file); the install prefix dirs next to them
# (include/, lib/, share/, bin/) are build output, not sources, and are skipped. A module whose source
# carries no license file at all fails the build, so a gap is fixed rather than
# shipped.
set -eu
src=$1
dest=$2
mkdir -p "$dest"
missing=""
for module in "$src"/*/; do
    module=${module%/}
    mname=$(basename "$module")
    ls "$module"/.stamp.*.extract >/dev/null 2>&1 || continue
    found_source=0
    count=0
    for tree in "$module"/*/; do
        [ -d "$tree" ] || continue
        found_source=1
        tree=${tree%/}
        files=$(cd "$tree" && find . -type f \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYING*' \
            -o -iname 'PATENTS*' -o -iname 'NOTICE*' -o -iname 'AUTHORS*' -o -iname 'README.licen*' \) \
            -not -path '*/.git/*')
        for f in $files; do
            mkdir -p "$dest/$mname/$(dirname "$f")"
            cp "$tree/$f" "$dest/$mname/$f"
            count=$((count + 1))
        done
    done
    [ "$found_source" -eq 1 ] || continue
    if [ "$count" -eq 0 ]; then
        header=$(grep -rlE 'Permission is hereby granted|Redistribution and use in source' "$module"/*/ 2>/dev/null             | sort | head -n 1 || true)
        if [ -n "$header" ]; then
            mkdir -p "$dest/$mname"
            {
                echo "License notice extracted from: ${header#"$module"/}"
                echo
                # The leading comment block: every line up to the first line that is
                # neither a comment nor blank.
                awk '/^[[:space:]]*(\/\/|\/\*|\*|$)/ { print; next } { exit }' "$header"
            } > "$dest/$mname/LICENSE-from-header.txt"
            count=1
        fi
    fi
    if [ "$count" -eq 0 ]; then
        missing="$missing $mname"
    else
        echo "$mname: $count license file(s)"
    fi
done
if [ -n "$missing" ]; then
    echo "no license file found for:$missing" >&2
    exit 1
fi

#!/bin/sh
# Swap HandBrake's bundled SVT-AV1 for the SVT-AV1-HDR fork, in the HandBrake
# source tree at the current directory (/src in the Dockerfile).
#
# Usage: swap-svt-av1.sh <fork version, e.g. 4.3.1> <sha256 of the fork's tag tarball>
#
# HandBrake fetches a contrib by the *basename* of SVT-AV1.FETCH.url, looking
# in download/ first, and extracts it expecting a top-level directory equal to
# that basename minus .tar.gz (make/include/contrib.defs: EXTRACT.tarbase).
# GitHub's tag tarball is named v<ver>.tar.gz and unpacks to
# svt-av1-hdr-<ver>/, which matches neither. So the tarball is verified against
# its pinned hash, re-packed under a name HandBrake can use, placed in
# download/, and module.defs is pointed at that name and the re-packed hash.
set -eu
version=$1
sha256=$2
url="https://github.com/juliobbv-p/svt-av1-hdr/archive/refs/tags/v${version}.tar.gz"
name="SVT-AV1-HDR-v${version}"
work=$(mktemp -d)

curl --proto '=https' --tlsv1.2 -fsSL "$url" -o "$work/fork.tar.gz"
echo "${sha256}  $work/fork.tar.gz" | sha256sum -c -

mkdir "$work/x"
tar -xzf "$work/fork.tar.gz" -C "$work/x"
top=$(ls "$work/x")
[ "$(echo "$top" | wc -l)" -eq 1 ] || { echo "unexpected tarball layout: $top" >&2; exit 1; }
mv "$work/x/$top" "$work/x/$name"

# HandBrake's own SVT-AV1 patches target mainline sources. Keep each one that
# still applies to the fork; drop the rest (today only A01, which is
# Windows-on-ARM only and irrelevant to this Linux build).
for p in contrib/svt-av1/*.patch; do
    [ -e "$p" ] || continue
    if patch -p1 --dry-run -s -d "$work/x/$name" < "$p" >/dev/null 2>&1; then
        echo "keeping $p (applies to the fork)"
    else
        echo "dropping $p (does not apply to the fork)"
        rm "$p"
    fi
done

mkdir -p download
tar -czf "download/${name}.tar.gz" -C "$work/x" "$name"
repacked=$(sha256sum "download/${name}.tar.gz" | cut -d' ' -f1)

# One URL (no += mirrors): only its basename matters, the file is already in
# download/. The host is the fork's, so the definition still says where the
# code came from.
sed -i \
    -e '/^SVT-AV1\.FETCH\.url/d' \
    -e "s|^SVT-AV1\.FETCH\.sha256 .*|SVT-AV1.FETCH.url     = https://github.com/juliobbv-p/svt-av1-hdr/${name}.tar.gz\nSVT-AV1.FETCH.sha256  = ${repacked}|" \
    contrib/svt-av1/module.defs
grep -q "${name}.tar.gz" contrib/svt-av1/module.defs || { echo "module.defs was not rewritten" >&2; exit 1; }

git diff > hdr-changes.patch
git status --porcelain --untracked-files=no >> hdr-changes.patch
rm -rf "$work"
echo "SVT-AV1 swapped for SVT-AV1-HDR ${version}"

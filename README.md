# HandBrake CLI Base

Base image for the HandBrake services
([HandBrake_Video-Encoder](https://github.com/TXCJulian/HandBrake_Video-Encoder),
[HandBrake_Preset-Compare](https://github.com/TXCJulian/HandBrake_Preset-Compare)). It builds HandBrake once,
so the apps only add their own code on top, and it ships two builds side by side:

| Path | What it is |
| --- | --- |
| `/usr/local/bin/HandBrakeCLI` | Stock HandBrake 1.11.2 with every encoder: x264, x265, SVT-AV1, NVENC/NVDEC, QSV, VCE |
| `/usr/local/bin/HandBrakeCLI-hdr` | The same HandBrake with SVT-AV1 swapped for [SVT-AV1-HDR](https://github.com/juliobbv-p/svt-av1-hdr) 4.3.1, trimmed to what differs (no x265/NVENC/QSV/VCE) |
| `/usr/local/share/handbrake/encoders.json` | Which virtual encoder name runs on which binary |
| `/usr/local/share/licenses/handbrake-base/` | License texts of everything compiled in, plus `NOTICE.md` |

Both builds link SVT-AV1 statically under the same symbol names, so they can't be one binary. The image has no
entrypoint, no user, no Python and no GPU userspace drivers; the apps add those. It sets
`NVIDIA_VISIBLE_DEVICES=all` and `NVIDIA_DRIVER_CAPABILITIES=compute,video,utility`, so NVENC works under the NVIDIA
container runtime (incl. Kubernetes) without per-deployment env. linux/amd64 only.

## Virtual encoders

A preset picks the fork by its encoder name; nobody picks a binary:

| Preset `VideoEncoder` | Runs |
| --- | --- |
| `svt_av1_hdr` | `HandBrakeCLI-hdr`, encoder `svt_av1` |
| `svt_av1_hdr_10bit` | `HandBrakeCLI-hdr`, encoder `svt_av1_10bit` |
| anything else | `HandBrakeCLI`, unchanged |

The apps translate the name back to the real one before handing the preset to `HandBrakeCLI-hdr`. Fork-only options
go into the preset's `VideoOptionExtra`, e.g. `tune=6:variance-boost-curve=3`. SVT-AV1-HDR allocates bits
differently from mainline SVT-AV1, so the same CRF does not mean the same size or quality.

`encoders.json`:

```json
{
  "schema": 1,
  "handbrake_version": "1.11.2",
  "svt_av1_hdr_version": "4.3.1",
  "default_binary": "/usr/local/bin/HandBrakeCLI",
  "virtual_encoders": {
    "svt_av1_hdr":       { "binary": "/usr/local/bin/HandBrakeCLI-hdr", "encoder": "svt_av1" },
    "svt_av1_hdr_10bit": { "binary": "/usr/local/bin/HandBrakeCLI-hdr", "encoder": "svt_av1_10bit" }
  }
}
```

Names not listed run on `default_binary` under their own name. The versions are filled in from the build arguments,
so the file can't drift from the binaries.

## Tags

| Tag | Meaning |
| --- | --- |
| `<HB>-svthdr<HDR>`, e.g. `1.11.2-svthdr4.3.1` | Moving: rebuilt every Monday 02:00 UTC with Ubuntu security updates. **Apps pin this.** |
| `<HB>-svthdr<HDR>-<N>` | Immutable: one per published build, for rollbacks |
| `latest` | Newest master build |
| `beta` | Newest feature-branch build |

An app only changes HandBrake or SVT-AV1-HDR version when its `FROM` line is changed.

## Updating versions

All versions are `ARG` defaults at the top of the `Dockerfile`; CI reads them from there.

- **HandBrake:** change `HANDBRAKE_VERSION`. Re-check the runtime package list against the build stage (both stay on
  the same Ubuntu release), and check that HandBrake's bundled SVT-AV1 version still matches the fork's major
  version (`contrib/svt-av1/module.defs`).
- **SVT-AV1-HDR:** the fork's versions are git **tags** (repo → branch dropdown → Tags), not GitHub Releases. Its
  Releases page only holds third-party PGO binary builds named `pgo-build-<date>-<commit>`. Set
  `SVT_AV1_HDR_VERSION` to the tag without `v` and `SVT_AV1_HDR_SHA256` to
  `curl -sL https://github.com/juliobbv-p/svt-av1-hdr/archive/refs/tags/v<version>.tar.gz | sha256sum`.
- Then bump the `FROM` tag in each app.

## Build and test locally

```sh
docker build -t handbrake-base:dev .                                     # runtime image (default target)
docker build --target source --output type=local,dest=out .              # source bundle
python -m pip install -r requirements-dev.txt && python -m pytest tests  # script tests
```

CI (`.github/workflows/ci-cd.yaml`) builds the image, encodes a test clip with both binaries, and checks that the
HDR binary's log reports `SVT-AV1-HDR Encoder Lib v<version>` and the stock one doesn't. It also checks
`encoders.json` against the binaries and the license notices, then builds the source bundle. Only after all of
that does it publish.

## Licenses

The build files in this repository (Dockerfile, scripts, CI) are MIT-licensed, see [LICENSE](LICENSE).

The **image** contains third-party software under its own licenses. HandBrake is GPL-2.0 (both binaries link GPL
code, so each is distributed under the GPL v2). SVT-AV1-HDR and SVT-AV1 are BSD-3-Clause-Clear (some files
BSD-2-Clause) with the Alliance for Open Media Patent License 1.0. Every other bundled library ships its own license.
All texts are in `/usr/local/share/licenses/handbrake-base/`, summarised in its `NOTICE.md`. The complete
corresponding source of each version is attached to the GitHub Release of the same name.

This project is not affiliated with or endorsed by the Alliance for Open Media, the HandBrake Team, or the authors
of SVT-AV1-HDR.

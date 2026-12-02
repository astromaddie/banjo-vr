#!/usr/bin/env bash
# Wraps the staged Steam Frame package (tools/docker/build-linux.sh package with BK_VR=1, which
# leaves build-linux-aarch64-vr/package/BanjoRecompiled) into the install zip.
#
#   tools/frame-release/make-release.sh PACKAGE_DIR OUT_DIR VERSION BASE_TARBALL
#
# BASE_TARBALL is the published v0.1.0 download, BanjoVR-0.1.0-linux-arm64.tar.gz (its SHA-256 is
# checked). The release additions come from it unchanged: the component notices and licences,
# and the package-only launcher font (Inter Variable under the OFL, aliased to the family the
# launcher asks for) in place of the repository's font.
#
# Writes OUT_DIR/BanjoVR-v<VERSION>-SteamFrame-install.zip and OUT_DIR/SHA256SUMS. The package
# holds the full build, as upstream's own releases do; never a ROM, save or game data.
set -euo pipefail
src="${1:?package dir (build-linux-aarch64-vr/package/BanjoRecompiled)}"
out="${2:?output dir}"
ver="${3:?version, like 0.1.1}"
base="${4:?the v0.1.0 tarball BanjoVR-0.1.0-linux-arm64.tar.gz}"
base_sha256=a3f6407559bf1ed6cf713c505b2eccf8fd330d7f97f896efcf620001a6d5bf9a
font_sha256=ac23297480322ff3b3252efc15663eefa5b4775f74c59ceb03bc59f0a4588e12
font="Suplexmentary Comic NC.ttf"

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
src="$(cd "$src" && pwd)"; mkdir -p "$out"; out="$(cd "$out" && pwd)"
sha256() { shasum -a 256 "$1" | awk '{print $1}'; }

[[ -x "$src/BanjoRecompiled" && -x "$src/LAUNCH-STEAM-FRAME.sh" ]] || { echo "$src is not a package (no BanjoRecompiled / LAUNCH-STEAM-FRAME.sh)" >&2; exit 1; }
file "$src/BanjoRecompiled" | grep -q 'ARM aarch64' || { echo "BanjoRecompiled is not a Linux ARM64 program" >&2; exit 1; }
[[ "$(sha256 "$base")" == "$base_sha256" ]] || { echo "$base is not the published v0.1.0 tarball" >&2; exit 1; }
[[ -z "$(git -C "$repo" status --porcelain --untracked-files=no --ignore-submodules=all)" ]] || { echo "commit the source first" >&2; exit 1; }

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir -p "$work/base"
tar -xzf "$base" -C "$work/base" BanjoRecompiled/THIRD-PARTY-NOTICES BanjoRecompiled/SOURCE-SUBMODULES.json "BanjoRecompiled/assets/$font"
[[ "$(sha256 "$work/base/BanjoRecompiled/assets/$font")" == "$font_sha256" ]] || { echo "unexpected launcher font in $base" >&2; exit 1; }

top="BanjoVR-v$ver-SteamFrame"
app="$work/$top/app"
mkdir -p "$app" "$work/$top/steam"
cp -Rp "$src/." "$app/"
rm -f "$app"/run-*.txt
cp -Rp "$work/base/BanjoRecompiled/THIRD-PARTY-NOTICES" "$app/"
cp -p "$work/base/BanjoRecompiled/assets/$font" "$app/assets/$font"
cp "$here/steam_shortcut.py" "$work/$top/steam/"
cp "$here/install-banjovr.sh" "$work/$top/"; chmod +x "$work/$top/install-banjovr.sh"
cp "$here/README.txt" "$work/$top/README.txt"
cp "$here/README.txt" "$app/README-STEAM-FRAME.txt"

commit="$(git -C "$repo" rev-parse HEAD)"
# Source pins, as in v0.1.0: every submodule's public URL and commit. The launcher patches on
# top of RecompFrontend and N64ModernRuntime are in the source at this commit.
python3 - "$repo" "$commit" "$app/SOURCE-SUBMODULES.json" "$work/base/BanjoRecompiled/SOURCE-SUBMODULES.json" <<'PY'
import json, subprocess, sys
repo, commit, dest = sys.argv[1:4]
out = subprocess.run(["git", "-C", repo, "submodule", "status", "--recursive"], capture_output=True, text=True, check=True).stdout
subs = []
for line in out.splitlines():
    sha, path = line[1:].split()[:2]
    parent, rel = repo, path
    # the URL comes from the .gitmodules of the repository that holds the submodule
    parts = path.split("/")
    for i in range(len(parts) - 1, 0, -1):
        cand = "/".join(parts[:i])
        if any(s["path"] == cand for s in subs):
            parent, rel = repo + "/" + cand, "/".join(parts[i:])
            break
    key = subprocess.run(["git", "config", "-f", parent + "/.gitmodules", "--get-regexp", r"submodule\..*\.path"], capture_output=True, text=True).stdout
    name = next(l.split()[0][len("submodule."):-len(".path")] for l in key.splitlines() if l.split()[1] == rel)
    url = subprocess.run(["git", "config", "-f", parent + "/.gitmodules", "submodule.%s.url" % name], capture_output=True, text=True).stdout.strip()
    subs.append({"path": path, "url": url, "sha": sha})
# Pins inside submodules this checkout didn't initialise (bk-decomp's tools) come from the
# v0.1.0 manifest, and only while their parent is still at the same commit there.
base = {s["path"]: s for s in json.load(open(sys.argv[4]))["submodules"]}
have = {s["path"]: s for s in subs}
for path, entry in base.items():
    if path in have:
        continue
    parents = [p for p in have if path.startswith(p + "/")]
    if parents:
        parent = max(parents, key=len)
        if base.get(parent, {}).get("sha") == have[parent]["sha"]:
            subs.append(entry)
subs.sort(key=lambda s: s["path"])
json.dump({"source_sha": commit, "submodules": subs}, open(dest, "w"), indent=2)
open(dest, "a").write("\n")
PY

{
	echo "BanjoVR $ver for the Steam Frame"
	echo "source commit: $commit (https://github.com/astromaddie/banjo-vr)"
	echo "built:         $(date -u +%Y-%m-%dT%H:%MZ)"
} > "$app/BUILD-INFO.txt"

# The container can't read a worktree's git metadata, so the package step may record the
# revision as unknown; set it here, and refresh the file hashes after the font swap.
python3 - "$app" "$commit" <<'PY'
import hashlib, json, os, sys
app, commit = sys.argv[1:3]
path = os.path.join(app, "BUILD-METADATA.json")
meta = json.load(open(path))
meta["source_revision"] = commit
meta["tree"] = "clean"
files = {}
for root, _, names in os.walk(app):
    for n in names:
        p = os.path.join(root, n)
        rel = os.path.relpath(p, app)
        if rel != "BUILD-METADATA.json":
            files[rel] = hashlib.sha256(open(p, "rb").read()).hexdigest()
meta["files"] = dict(sorted(files.items()))
json.dump(meta, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY

# no ROMs, saves, game data or generated source
bad="$(find "$work/$top" -type f \( -iname '*.z64' -o -iname '*.n64' -o -iname '*.v64' -o -iname '*.rom' -o -iname '*.bin' \
	-o -iname '*.sav' -o -iname '*.eep' -o -iname '*.sra' -o -iname '*.fla' -o -iname '*.mpk' -o -iname '*.c' -o -iname '*.cpp' \
	-o -iname '*.h' \) -o -type d -name saves)"
[[ -z "$bad" ]] || { echo "ROM, save or source files in the package:" >&2; echo "$bad" >&2; exit 1; }

zip="$out/BanjoVR-v$ver-SteamFrame-install.zip"
rm -f "$zip"
(cd "$work" && zip -qr -X "$zip" "$top")
(cd "$out" && shasum -a 256 "$(basename "$zip")" > SHA256SUMS)
echo "$zip"

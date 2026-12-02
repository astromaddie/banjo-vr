#!/usr/bin/env bash
# Applies the small launcher patches in third_party/dependency-patches to RecompFrontend and
# N64ModernRuntime. Every build needs them, flat or VR, so tools/docker/build-linux.sh,
# tools/vr/prepare-public-dependencies.sh and CMake configure all run this.
#
# Each patch is pinned to the public upstream commit the submodule is on and to its own
# SHA-256. A repeated run accepts a checkout that already has exactly that patch applied and
# refuses one with other local changes.
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
patches="$repo/third_party/dependency-patches"

# path, public base commit, patch file, patch SHA-256
deps=(
	"lib/RecompFrontend d0d90ba49f46f4896aaeda362056c21b1e342561 recompfrontend-rom-selection.patch 9c8ccf2928c196e8efbb75e24fab7093a86461db30c5c0bf4a044223435e143e"
	"lib/N64ModernRuntime ca568b6ad79b9029d14077f0c3ffa757727c5559 n64modernruntime-preserve-roms.patch 94751339028c7565787d1abd0d550a3bc820e447047feba8e33cd1ed24eef450"
)

sha256() {
	if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'
}

# Changed paths, ignoring nested submodules (the patches never touch them).
status_paths() {
	git -C "$1" status --porcelain --untracked-files=all --ignore-submodules=all | awk '{print $2}' | LC_ALL=C sort
}

for entry in "${deps[@]}"; do
	read -r path base patch_name want_sha <<< "$entry"
	dir="$repo/$path"
	patch="$patches/$patch_name"

	have_sha="$(sha256 "$patch")"
	[[ "$have_sha" == "$want_sha" ]] || {
		echo "unexpected SHA-256 for $patch: $have_sha" >&2
		exit 1
	}

	if [[ ! -e "$dir/.git" ]]; then
		git -C "$repo" submodule update --init --depth=1 -- "$path"
	fi

	head="$(git -C "$dir" rev-parse HEAD)"
	[[ "$head" == "$base" ]] || {
		echo "$path is at $head; $patch_name is for the public base $base" >&2
		echo "check out $base there (git submodule update), then retry" >&2
		exit 1
	}

	changed="$(status_paths "$dir")"
	patch_paths="$(git -C "$dir" apply --numstat "$patch" | awk '{print $3}' | LC_ALL=C sort)"
	if [[ -z "$changed" ]]; then
		git -C "$dir" apply --check "$patch"
		git -C "$dir" apply "$patch"
		echo "applied $patch_name to $path"
	elif [[ "$changed" == "$patch_paths" ]] && git -C "$dir" apply --reverse --check "$patch" >/dev/null 2>&1; then
		echo "$patch_name is already applied to $path"
	else
		echo "refusing to patch $path: it has local changes that aren't $patch_name" >&2
		printf '%s\n' "$changed" >&2
		echo "preserve or clean them, then retry" >&2
		exit 1
	fi
done

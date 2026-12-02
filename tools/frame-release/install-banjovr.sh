#!/usr/bin/env bash
# Installs BanjoVR (Banjo-Kazooie in VR) on a Valve Steam Frame as an ordinary Steam library
# entry.
#
#   ./install-banjovr.sh                          on the Frame itself (a terminal or SSH)
#   ./install-banjovr.sh --frame steamos@frame.local
#                                                 from a computer that can SSH to the Frame
#   ./install-banjovr.sh --uninstall              removes the library entry and the install folder
#                                                 (your ROM, saves and settings stay)
#
# Options (before or after --frame):
#   --dir PATH     install folder (default ~/Games/BanjoVR)
#   --title NAME   library title (default "BanjoVR")
#   --rom FILE     copy your own ROM to where the game looks for it, after checking it's the
#                  right dump (.z64, .v64 or .n64; with --frame a file on this computer is
#                  copied over, otherwise it's read on the Frame)
#   --data PATH    the game's data folder (ROM, saves, settings; default
#                  ~/.local/share/BanjoRecompiled), for a test install that mustn't share it
#
# The game needs your own Banjo-Kazooie US 1.0 (NTSC-U) ROM, SHA-1
# 1fe1632098865f639e22c11b9a81ee8f29c75d7a. No game data is in this download. It goes at
#   ~/.local/share/BanjoRecompiled/bk.n64.us.1.0.z64
# Saves, settings and mods live in that folder too, so updating or uninstalling keeps them.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
name="BanjoVR"
install_dir="$HOME/Games/BanjoVR"
steam_root="$HOME/.local/share/Steam"
default_data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/BanjoRecompiled"
data_dir="$default_data_dir"
rom_name="bk.n64.us.1.0.z64"
rom=""
uninstall=0
rom_sha1="1fe1632098865f639e22c11b9a81ee8f29c75d7a"

say() { printf '%s\n' "$*"; }
die() { printf 'install-banjovr: %s\n' "$*" >&2; exit 1; }

# ---- from a computer: run it on the Frame --------------------------------------
if [[ "${1:-}" == "--frame" ]]; then
	target="${2:-}"
	[[ -n "$target" ]] || die "--frame needs the headset's SSH address, like steamos@frame.local"
	shift 2
	tmp="/tmp/banjovr-install-$$"
	say "Copying the package to $target ..."
	ssh -n "$target" "mkdir -p $tmp"
	scp -q -r "$here"/. "$target:$tmp/"
	args=""
	while [[ $# -gt 0 ]]; do
		if [[ "$1" == "--rom" && -f "${2:-}" ]]; then
			# A ROM on this computer goes over with the package (the Frame-side check still runs).
			scp -q "$2" "$target:$tmp/rom-upload"
			args+=" --rom $tmp/rom-upload"
			shift 2
			continue
		fi
		args+=" $(printf '%q' "$1")"
		shift
	done
	status=0
	ssh -t "$target" "bash $tmp/install-banjovr.sh$args" || status=$?
	ssh -n "$target" "rm -rf $tmp"
	exit $status
fi

while [[ $# -gt 0 ]]; do
	case "$1" in
		--dir) install_dir="${2:?--dir needs a path}"; shift 2 ;;
		--title) name="${2:?--title needs a name}"; shift 2 ;;
		--rom) rom="${2:?--rom needs the ROM file}"; shift 2 ;;
		--data) data_dir="${2:?--data needs a path}"; shift 2 ;;
		--uninstall) uninstall=1; shift ;;
		*) die "unknown option $1" ;;
	esac
done
# a path typed as ~/x or $HOME/x reaches here unexpanded when sent over --frame
for v in install_dir rom data_dir; do
	p="${!v}"; p="${p/#\~/$HOME}"; p="${p/#\$HOME/$HOME}"; printf -v "$v" '%s' "$p"
done

[[ "$(uname -m)" == "aarch64" && -d "$steam_root" ]] \
	|| die "run this on the Steam Frame (or use --frame steamos@<headset> from a computer)"

game_running() { pgrep -f '[r]eaper SteamLaunch' >/dev/null 2>&1; }
helper="$install_dir/steam/steam_shortcut.py"
[[ -f "$helper" ]] || helper="$here/steam/steam_shortcut.py"

# ---- uninstall -----------------------------------------------------------------
if [[ $uninstall -eq 1 ]]; then
	game_running && die "a game is running; quit it first (Steam restarts to drop the entry)"
	appid="$(python3 "$helper" appid "$name" 2>/dev/null || true)"
	python3 "$helper" remove "$name"
	if [[ -n "$appid" ]]; then
		# SteamVR keeps its own copy of its settings and rewrites it while it runs: leave it then
		if ! pgrep -x vrserver >/dev/null 2>&1; then
			python3 - "$appid" <<'PY'
import json, os, sys
app = sys.argv[1]
path = os.path.expanduser("~/.config/openvr/config/steamvr.vrsettings")
try:
    data = json.loads(open(path).read())
    if data.pop("steam.app." + app, None) is not None:
        json.dump(data, open(path, "w"), indent=3)
except (OSError, ValueError):
    pass
PY
		fi
		for f in "$HOME"/.config/openvr/config/openxr/steam.app."$appid"_*_binding.json; do
			[[ -e "$f" ]] && rm -f "$f"
		done
	fi
	if [[ -f "$install_dir/start-banjovr.sh" ]]; then
		rm -rf "$install_dir"
		rmdir "$(dirname "$install_dir")" 2>/dev/null || true
	fi
	say "$name is gone from the library. Your ROM, saves and settings are still in $data_dir."
	exit 0
fi

[[ -x "$here/app/BanjoRecompiled" ]] || die "no app/BanjoRecompiled next to this script"
game_running && die "a game is running; quit it first (Steam restarts once during the install)"
command -v python3 >/dev/null || die "python3 is needed"

# ---- your ROM, checked before anything is changed ------------------------------
# Writes the big-endian .z64 the game loads to $2 when $1 is the right dump in any byte order.
check_rom() {
	python3 - "$1" "$2" "$rom_sha1" <<'PY'
import hashlib, sys
src, dest, want = sys.argv[1:4]
data = bytearray(open(src, "rb").read())
head = bytes(data[:4])
if head == b"\x37\x80\x40\x12":      # .v64
    data[0::2], data[1::2] = data[1::2], data[0::2]
elif head == b"\x40\x12\x37\x80" and len(data) % 4 == 0:    # .n64
    import array
    words = array.array("I", bytes(data))
    words.byteswap()
    data = bytearray(words.tobytes())
have = hashlib.sha1(data).hexdigest()
if have != want:
    sys.exit("that ROM isn't the Banjo-Kazooie US 1.0 (NTSC-U) dump (SHA-1 %s, want %s)" % (have, want))
if dest:
    tmp = dest + ".installing"
    with open(tmp, "wb") as f:
        f.write(data)
    import os
    os.replace(tmp, dest)
PY
}
if [[ -n "$rom" ]]; then
	[[ -f "$rom" ]] || die "no file at $rom"
	check_rom "$rom" "" || exit 1
fi

# ---- files ---------------------------------------------------------------------
say "Installing to $install_dir ..."
mkdir -p "$install_dir"
# One rolling backup of the previous version's program files; the ROM, saves and settings live
# in $data_dir and are never touched here.
if [[ -f "$install_dir/BanjoRecompiled" ]]; then
	rm -rf "$install_dir/previous"
	mkdir -p "$install_dir/previous"
	for item in BanjoRecompiled lib assets recompcontrollerdb.txt start-banjovr.sh BUILD-METADATA.json; do
		[[ -e "$install_dir/$item" ]] && mv "$install_dir/$item" "$install_dir/previous/$item"
	done
fi
rm -rf "$install_dir/steam" "$install_dir/THIRD-PARTY-NOTICES"
for item in BanjoRecompiled lib assets recompcontrollerdb.txt COPYING README-STEAM-FRAME.txt \
	THIRD-PARTY-NOTICES SOURCE-SUBMODULES.json BUILD-METADATA.json BUILD-INFO.txt; do
	[[ -e "$here/app/$item" ]] && cp -R "$here/app/$item" "$install_dir/$item"
done
# the launcher gets its own name: the devkit title runs a file called LAUNCH-STEAM-FRAME.sh, and
# Steam Input can tie an entry to that one by name and stop at a controller layout prompt
cp "$here/app/LAUNCH-STEAM-FRAME.sh" "$install_dir/start-banjovr.sh"
if [[ "$data_dir" != "$default_data_dir" ]]; then
	# the launcher takes APP_FOLDER_PATH as the data folder; set it right after the #! line
	line="export APP_FOLDER_PATH=$(printf '%q' "$data_dir")"
	python3 - "$install_dir/start-banjovr.sh" "$line" <<'PY'
import sys
path, line = sys.argv[1:3]
text = open(path).read().split("\n", 1)
open(path, "w").write(text[0] + "\n" + line + "\n" + text[1])
PY
fi
cp -R "$here/steam" "$install_dir/steam"
chmod +x "$install_dir/BanjoRecompiled" "$install_dir/start-banjovr.sh"

# ---- your ROM ------------------------------------------------------------------
mkdir -p "$data_dir"
if [[ -n "$rom" ]]; then
	say "Copying your ROM to $data_dir/$rom_name ..."
	# a link left by the launcher's single-file alias is replaced, not written through
	[[ -L "$data_dir/$rom_name" ]] && rm -f "$data_dir/$rom_name"
	check_rom "$rom" "$data_dir/$rom_name"
elif [[ -e "$data_dir/$rom_name" ]]; then
	say "Using the ROM already in $data_dir."
else
	say "Next: put your own Banjo-Kazooie US 1.0 (NTSC-U) ROM at"
	say "  $data_dir/$rom_name"
	say "(SHA-1 $rom_sha1), or run this again with --rom /path/to/the/rom.z64."
	say "If it's missing or wrong, Load ROM in the game's launcher tells you what it found."
fi

# ---- the library entry ---------------------------------------------------------
say "Adding $name to the Steam library (Steam restarts for a moment) ..."
python3 "$install_dir/steam/steam_shortcut.py" add "$name" "$install_dir/start-banjovr.sh" "$install_dir" \
	--vr --compat SteamLinuxRuntime_4-arm64 --refresh 120 --eye 2160

cat <<EOF

Done. Start "$name" from your Steam library; it opens in VR.
ROM: $data_dir/$rom_name
Saves and settings: $data_dir
Log of the last run: $install_dir/run-stdout.txt
EOF

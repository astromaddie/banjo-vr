#!/usr/bin/env bash
# The devkit title BanjoVR runs this (deploy.sh registers it). Steam starts it, which is
# also what gives the game its controllers; a binary started from SSH sees none. Logs go to
# run-stdout.txt beside this script.
#
# The ROM is not part of the package. The game keeps its own copy of the ROM, its saves
# (saves/), mods (mods/), settings and controller bindings in one folder, and this script points
# that folder at $XDG_DATA_HOME/BanjoRecompiled (default ~/.local/share/BanjoRecompiled) through
# APP_FOLDER_PATH. Without the variable the game would use ~/.config/BanjoRecompiled.
#
# Put the user's own US ROM in that folder as bk.n64.us.1.0.z64 (any other single .z64, .n64 or .v64
# there is linked to that name); it is checked against the game's hash. If it's missing or wrong,
# Load ROM in the launcher says what's wrong and where the right dump goes (RECOMP_STEAM_FRAME
# below); a .n64 or .v64 dump is converted to .z64 there.
set -euo pipefail

here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# The game finds assets/ and recompcontrollerdb.txt relative to its working directory.
cd "$here"

# The Frame runs gamescope with Xwayland on :0.
export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-x11}"
export DISPLAY="${DISPLAY:-:0}"

# Load ROM checks the stored ROM instead of opening a desktop file picker the Frame can't show.
export RECOMP_STEAM_FRAME=1

data="${XDG_DATA_HOME:-$HOME/.local/share}/BanjoRecompiled"
export APP_FOLDER_PATH="${APP_FOLDER_PATH:-$data}"
mkdir -p "$APP_FOLDER_PATH"

# -L as well: a link left pointing at a removed ROM isn't -e, and ln would fail on it.
rom="$APP_FOLDER_PATH/bk.n64.us.1.0.z64"
if [[ ! -e "$rom" && ! -L "$rom" ]]; then
	shopt -s nullglob nocaseglob
	roms=("$APP_FOLDER_PATH"/*.z64 "$APP_FOLDER_PATH"/*.n64 "$APP_FOLDER_PATH"/*.v64)
	shopt -u nullglob nocaseglob
	if ((${#roms[@]} == 1)); then
		ln -s "${roms[0]}" "$rom"
	fi
fi

# One-shot diagnostics for an unattended run (standard.md section 8): a Steam launch has fixed
# arguments, so they come from $APP_FOLDER_PATH/vr-diag, which is read and deleted here, so a
# normal launch never inherits them. Lines are BK_VR_<KEY>=<value>, RT64_VR_<NAME>=<value> or
# driver variables (TU_*, FD_*, MESA_*, VK_*, FDM_DEBUG, DISABLE_VULKAN_FDM_INJECTION_LAYER),
# all exported, or ARGS=<extra
# game arguments>, e.g. ARGS=--game bk to skip the launcher.
diag="$APP_FOLDER_PATH/vr-diag"
diag_lines=()
extra_args=()
if [[ -f "$diag" ]]; then
	while IFS= read -r line || [[ -n "$line" ]]; do
		case "$line" in
			BK_VR_*=* | RT64_VR_*=* | TU_*=* | FD_*=* | MESA_*=* | VK_*=* | FDM_DEBUG=* | DISABLE_VULKAN_FDM_INJECTION_LAYER=*) export "${line?}"; diag_lines+=("$line") ;;
			ARGS=*) read -r -a extra_args <<< "${line#ARGS=}"; diag_lines+=("$line") ;;
		esac
	done < "$diag"
	rm -f "$diag"
fi

log="${BK_LOG:-run-stdout.txt}"
{
	echo "[launch] $(date -Is) $here/BanjoRecompiled $*"
	echo "[launch] data dir $APP_FOLDER_PATH"
	[[ -e "$rom" ]] || echo "[launch] no bk.n64.us.1.0.z64 in $APP_FOLDER_PATH: Load ROM will say where it goes"
	if ((${#diag_lines[@]})); then
		echo "[vr] diag: ${diag_lines[*]}"
	else
		echo "[vr] diag: no vr-diag file"
	fi
} > "$log"

exec ./BanjoRecompiled "$@" ${extra_args[@]+"${extra_args[@]}"} >> "$log" 2>&1

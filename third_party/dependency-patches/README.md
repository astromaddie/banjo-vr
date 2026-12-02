# Launcher dependency patches

Two small patches every build applies on top of public upstream commits, so the submodules stay on those commits:

- `recompfrontend-rom-selection.patch` for [RecompFrontend](https://github.com/N64Recomp/RecompFrontend) at `d0d90ba49f46f4896aaeda362056c21b1e342561`: `GameOptionsMenu::set_rom_selection_override` lets the game replace the file picker behind Load ROM, and `set_start_game_check` lets it stop Start Game when the ROM has gone. Without them set, the launcher works as before.
- `n64modernruntime-preserve-roms.patch` for [N64ModernRuntime](https://github.com/N64Recomp/N64ModernRuntime) at `ca568b6ad79b9029d14077f0c3ffa757727c5559`: `recomp::set_preserve_invalid_stored_roms` keeps a stored ROM that fails its hash check instead of deleting it (off by default), a rescan with `check_all_stored_roms` drops a game whose ROM stopped matching, and a folder in the ROM's place is no longer read as a ROM.

`tools/prepare-dependency-patches.sh` checks both hashes and applies them. The build scripts and CMake run it. It refuses a checkout with other local changes.

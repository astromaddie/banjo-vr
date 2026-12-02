# Steam Frame build and install

This guide builds the standalone Steam Frame target: a Linux ARM64 package. The build host can be Linux, macOS, or Windows running a Linux shell under WSL2; it does not need to be ARM64. A Windows or desktop VR executable is a different target and is not the Frame package.

## Build host

The build host needs Bash, Git, Python 3, Perl's `shasum` command, and Docker with Buildx. The wrapper checks the ROM and the public VR dependency preparation script checks patch hashes with `shasum`. On Windows, use Docker Desktop with WSL2 integration, clone and build inside the Linux distribution's filesystem, and run these commands from Bash. See Microsoft's [install WSL](https://learn.microsoft.com/windows/wsl/install) instructions and Docker's [WSL2 integration](https://docs.docker.com/desktop/features/wsl/use-wsl/) and [multi-platform builds with emulation](https://docs.docker.com/build/building/multi-platform/) guides. `docker buildx inspect --bootstrap` should list `linux/arm64` under supported platforms. ARM64 emulation can make this compiler and game-code build slow.

On an ARM64 Linux Docker host, the default Docker platform is already the target. On x86-64 Linux, macOS, or WSL2, set `DOCKER_PLATFORM=linux/arm64`; the wrapper builds and loads the target image with Buildx, then runs the build inside that ARM64 image.

## Build on Frame Desktop

The script also supports building natively on the Frame's ARM64 Linux host if Docker and an ARM64-capable Buildx builder are already available in your writable home-directory environment. From that checkout, leave `DOCKER_PLATFORM` unset and run:

```sh
export BK_ROM="$HOME/game-data/owned-us-rom.z64"
BK_VR=1 JOBS=4 tools/docker/build-linux.sh all
```

This repository does not set up Docker or add packages to SteamOS; if Docker is unavailable, build on an external Linux, macOS, or WSL2 host instead.

## Build the Frame package

Clone the Frame branch with its submodules and set `BK_ROM` to your own supported US 1.0 `.z64` image. The script checks its SHA-1 before generating game code.

```sh
git clone --recurse-submodules --branch steam-frame https://github.com/astromaddie/banjo-vr.git
cd banjo-vr
export BK_ROM="$HOME/game-data/owned-us-rom.z64"
DOCKER_PLATFORM=linux/arm64 BK_VR=1 JOBS=4 tools/docker/build-linux.sh all
```

On an ARM64 Linux Docker host, omit `DOCKER_PLATFORM`. The output is `build-linux-aarch64-vr/package/BanjoRecompiled/`; it contains the ARM64 game, assets, runtime libraries and `LAUNCH-STEAM-FRAME.sh`, but not your ROM. Do not use `BUILDING.md`'s generic desktop output as a Frame package.

## Install on the Frame

The release zip is the easy route: `tools/frame-release/make-release.sh` wraps the package above with `install-banjovr.sh`, which adds an ordinary VR entry to the Steam library (no devkit upload needed). See the [README](../README.md#install) for its commands. To try your own build the same way, make the zip from your package:

```sh
tools/frame-release/make-release.sh build-linux-aarch64-vr/package/BanjoRecompiled out 0.1.1 /path/to/BanjoVR-0.1.0-linux-arm64.tar.gz
```

The last argument is the v0.1.0 download; the release keeps its component notices and its OFL launcher font.

## Game data

The game needs your own US 1.0 ROM, SHA-1 `1fe1632098865f639e22c11b9a81ee8f29c75d7a`, at `~/.local/share/BanjoRecompiled/bk.n64.us.1.0.z64`. The installer's `--rom` checks and copies it. By hand, in a Frame Desktop terminal:

```sh
sha1sum "$HOME/game-data/owned-us-rom.z64"
mkdir -p "$HOME/.local/share/BanjoRecompiled"
cp "$HOME/game-data/owned-us-rom.z64" "$HOME/.local/share/BanjoRecompiled/bk.n64.us.1.0.z64"
```

A single `.z64`, `.v64` or `.n64` in that folder is linked to the right name at launch, and a `.v64` or `.n64` dump is converted to `.z64` when you press Load ROM. The Frame has no desktop file picker, so the Frame build (`RECOMP_STEAM_FRAME`, on in the container build) doesn't open one: if the ROM is missing or wrong, Load ROM shows what it found, the expected dump and SHA-1, and the exact path to copy it to. A wrong file is left where it is. Saves, settings and mods stay in the same folder.

Start the game from the Steam library so Steam supplies SteamVR and controller input. `tools/steam_frame/deploy.sh` is still there for development: it syncs a package to the Frame and registers it as a devkit title.

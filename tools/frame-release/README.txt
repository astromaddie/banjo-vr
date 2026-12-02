BanjoVR for the Steam Frame
===========================

Banjo-Kazooie in VR on the Steam Frame, as a native Linux ARM64 program. It's Banjo:
Recompiled with an OpenXR output for the headset. Source:
https://github.com/astromaddie/banjo-vr

This is the full build, like upstream's own releases. There's no ROM in it. You need your own
Banjo-Kazooie US 1.0 (NTSC-U) dump, SHA-1 1fe1632098865f639e22c11b9a81ee8f29c75d7a.
A .z64, .v64 or .n64 dump all work.

Install, on the Frame (a terminal in Desktop Mode, or SSH):

    ./install-banjovr.sh --rom "/path/to/Banjo-Kazooie (USA).z64"

or from a computer that can SSH to the Frame (the ROM can be on that computer):

    ./install-banjovr.sh --frame steamos@<frame-name>.local --rom "/path/to/Banjo-Kazooie (USA).z64"

The ROM goes to ~/.local/share/BanjoRecompiled/bk.n64.us.1.0.z64. Without --rom, copy it
there yourself. If it's missing or the wrong dump, Load ROM in the game's launcher tells you
what it found and where the right one goes.

The installer adds "BanjoVR" to your Steam library as a normal VR entry, set to 120 Hz and
2160 per eye. Steam restarts once. Start it from the library. Saves, settings and mods stay
in ~/.local/share/BanjoRecompiled, so running a newer installer to update keeps them. The
previous version's program files are kept in the install folder's previous/ folder.

./install-banjovr.sh --uninstall removes the entry and the install folder (~/Games/BanjoVR).
Your ROM, saves and settings stay.

The log of the last run is run-stdout.txt in the install folder. Component notices and
licences are in THIRD-PARTY-NOTICES. The launcher's font in this package is Inter Variable
under the SIL Open Font License, renamed to the family the launcher asks for.

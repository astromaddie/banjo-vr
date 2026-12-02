#pragma once

// Steam Frame ROM handling for the launcher. The Frame has no desktop file picker, so Load ROM
// looks at the one place the game keeps its ROM and, when it isn't usable, says exactly what's
// wrong and where the right dump goes (main.cpp shows that in the launcher's own prompt).

#include <cstdint>
#include <filesystem>
#include <string>

namespace banjo::frame_rom {
    // The dump the game needs.
    struct RomSpec {
        std::string game_name;      // "Banjo-Kazooie"
        std::string dump_name;      // "US 1.0 (NTSC-U)"
        std::string internal_name;  // the name in the ROM header
        uint8_t region_code;        // header byte 0x3E ('E' for the US)
        uint8_t revision;           // header byte 0x3F
        uint64_t xxh3;              // what the runtime checks
        std::string sha1;           // what players can check
        uint64_t size;
    };

    enum class Status {
        Good,
        Missing,        // nothing there, or a link to nothing
        NotAFile,       // a folder or another special file
        Unreadable,     // there, but it can't be opened or read
        Wrong,          // readable, but not the dump (empty, other game, other version)
        ConvertFailed,  // the right dump in another byte order, and saving the converted copy failed
    };

    struct Probe {
        Status status = Status::Missing;
        std::filesystem::path path;
        uint64_t size = 0;
        std::string sha1;     // of the file as found (Wrong only)
        std::string detail;   // the likely cause, the system's error, or a note on a dangling link
        bool converted = false;  // a .v64/.n64 dump was rewritten as the big-endian .z64
        double milliseconds = 0.0;
    };

    // True in a RECOMP_STEAM_FRAME build, or with RECOMP_STEAM_FRAME=1 in the environment.
    bool enabled();

    // Checks the file at path against spec. A matching dump in another byte order is rewritten
    // in place (through a temporary file and a rename) as the big-endian file the runtime loads.
    Probe probe(const std::filesystem::path& path, const RomSpec& spec);

    struct PromptText {
        std::string header;
        std::string body;
    };
    PromptText prompt_text(const Probe& probe, const RomSpec& spec);

    const char* status_name(Status status);

    std::string sha1_hex(const uint8_t* data, size_t size);
}

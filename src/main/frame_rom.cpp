#include "frame_rom.h"

#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <system_error>
#include <vector>

#define XXH_INLINE_ALL
#include "xxHash/xxh3.h"

namespace banjo::frame_rom {

bool enabled() {
#ifdef RECOMP_STEAM_FRAME_BUILD
    return true;
#else
    const char* env = std::getenv("RECOMP_STEAM_FRAME");
    return env != nullptr && std::strcmp(env, "1") == 0;
#endif
}

const char* status_name(Status status) {
    switch (status) {
        case Status::Good: return "good";
        case Status::Missing: return "missing";
        case Status::NotAFile: return "not a file";
        case Status::Unreadable: return "unreadable";
        case Status::Wrong: return "wrong";
        case Status::ConvertFailed: return "convert failed";
    }
    return "?";
}

// SHA-1 (FIPS 180-4), only to show players a hash their own tools can check.
std::string sha1_hex(const uint8_t* data, size_t size) {
    uint32_t h[5] = { 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0 };
    auto rol = [](uint32_t x, int n) { return (x << n) | (x >> (32 - n)); };
    auto block = [&](const uint8_t* p) {
        uint32_t w[80];
        for (int i = 0; i < 16; i++) {
            w[i] = (uint32_t(p[i * 4]) << 24) | (uint32_t(p[i * 4 + 1]) << 16) | (uint32_t(p[i * 4 + 2]) << 8) | uint32_t(p[i * 4 + 3]);
        }
        for (int i = 16; i < 80; i++) {
            w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
        for (int i = 0; i < 80; i++) {
            uint32_t f, k;
            if (i < 20) { f = (b & c) | (~b & d); k = 0x5A827999; }
            else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
            else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
            else { f = b ^ c ^ d; k = 0xCA62C1D6; }
            uint32_t t = rol(a, 5) + f + e + k + w[i];
            e = d; d = c; c = rol(b, 30); b = a; a = t;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
    };

    size_t full = size / 64;
    for (size_t i = 0; i < full; i++) {
        block(data + i * 64);
    }
    uint8_t tail[128] = {};
    size_t rest = size - full * 64;
    if (rest) {
        std::memcpy(tail, data + full * 64, rest);
    }
    tail[rest] = 0x80;
    size_t tail_len = (rest + 1 + 8 <= 64) ? 64 : 128;
    uint64_t bits = uint64_t(size) * 8;
    for (int i = 0; i < 8; i++) {
        tail[tail_len - 1 - i] = uint8_t(bits >> (i * 8));
    }
    block(tail);
    if (tail_len == 128) {
        block(tail + 64);
    }

    char out[41];
    for (int i = 0; i < 5; i++) {
        std::snprintf(out + i * 8, 9, "%08x", h[i]);
    }
    return std::string(out, 40);
}

namespace {

enum class ByteOrder { BigEndian, Swapped2, Swapped4, NotARom };

ByteOrder byte_order(const std::vector<uint8_t>& data) {
    if (data.size() < 0x40) {
        return ByteOrder::NotARom;
    }
    const uint8_t* p = data.data();
    if (p[0] == 0x80 && p[1] == 0x37 && p[2] == 0x12 && p[3] == 0x40) return ByteOrder::BigEndian;
    if (p[0] == 0x37 && p[1] == 0x80 && p[2] == 0x40 && p[3] == 0x12) return ByteOrder::Swapped2;
    if (p[0] == 0x40 && p[1] == 0x12 && p[2] == 0x37 && p[3] == 0x80) return ByteOrder::Swapped4;
    return ByteOrder::NotARom;
}

// The same conversion the desktop import does (librecomp's select_rom).
void to_big_endian(std::vector<uint8_t>& data, ByteOrder order) {
    size_t index_xor = order == ByteOrder::Swapped2 ? 1 : 3;
    data.resize((data.size() + 3) & ~size_t(3));
    for (size_t pos = 0; pos < data.size(); pos += 4) {
        uint8_t t[4] = { data[pos], data[pos + 1], data[pos + 2], data[pos + 3] };
        for (size_t i = 0; i < 4; i++) {
            data[pos + (i ^ index_xor)] = t[i];
        }
    }
}

std::string header_name(const std::vector<uint8_t>& big_endian) {
    std::string name;
    for (size_t i = 0x20; i < 0x34 && i < big_endian.size(); i++) {
        char c = char(big_endian[i]);
        name += (c >= 0x20 && c < 0x7F) ? c : ' ';
    }
    while (!name.empty() && name.back() == ' ') {
        name.pop_back();
    }
    return name;
}

const char* region_name(uint8_t code) {
    switch (code) {
        case 'E': return "US";
        case 'J': return "Japanese";
        case 'P': case 'X': case 'Y': return "European";
        case 'U': return "Australian";
        case 'D': return "German";
        case 'F': return "French";
        default: return nullptr;
    }
}

// One short line on why the file isn't the dump, from its header.
std::string likely_cause(const std::vector<uint8_t>& big_endian, uint64_t size, const RomSpec& spec) {
    std::string name = header_name(big_endian);
    if (name == spec.internal_name) {
        uint8_t region_code = big_endian[0x3E];
        unsigned revision = big_endian[0x3F];
        if (region_code == spec.region_code && revision == spec.revision) {
            if (size != spec.size) {
                return "It's " + spec.game_name + ", but the wrong size, so it's probably a bad or cut-short dump.";
            }
            return "It's " + spec.game_name + ", but changed, probably a patched or bad dump.";
        }
        const char* region = region_name(region_code);
        std::string version = region ? std::string(region) + " version" : std::string("another version");
        return "It's " + spec.game_name + ", but the " + version + (revision ? " (revision " + std::to_string(revision) + ")" : std::string()) + ".";
    }
    if (name.empty()) {
        return "It's an N64 ROM, but not " + spec.game_name + ".";
    }
    return "It looks like another game: \"" + name + "\".";
}

std::string with_commas(uint64_t n) {
    std::string digits = std::to_string(n);
    std::string out;
    for (size_t i = 0; i < digits.size(); i++) {
        if (i != 0 && (digits.size() - i) % 3 == 0) {
            out += ',';
        }
        out += digits[i];
    }
    return out;
}

std::string size_text(uint64_t bytes) {
    if (bytes < 1024 * 1024) {
        return with_commas(bytes) + " bytes";
    }
    char mib[32];
    std::snprintf(mib, sizeof(mib), "%.1f MB", double(bytes) / (1024.0 * 1024.0));
    return std::string(mib) + " (" + with_commas(bytes) + " bytes)";
}

bool write_whole_file(const std::filesystem::path& path, const std::vector<uint8_t>& data, std::string& error) {
    std::filesystem::path temp = path;
    temp += ".converting";
    {
        std::ofstream out(temp, std::ios::binary | std::ios::trunc);
        if (!out) {
            error = std::strerror(errno);
            return false;
        }
        out.write(reinterpret_cast<const char*>(data.data()), std::streamsize(data.size()));
        out.flush();
        if (!out) {
            error = std::strerror(errno);
            out.close();
            std::error_code ec;
            std::filesystem::remove(temp, ec);
            return false;
        }
    }
    std::error_code ec;
    if (std::filesystem::file_size(temp, ec) != data.size() || ec) {
        error = ec ? ec.message() : std::string("the copy came out short");
        std::filesystem::remove(temp, ec);
        return false;
    }
    // Renaming replaces a link at the path, not the file it points to, so a player's own
    // .v64 that the launcher linked here is left as it was.
    std::filesystem::rename(temp, path, ec);
    if (ec) {
        error = ec.message();
        std::filesystem::remove(temp, ec);
        return false;
    }
    return true;
}

} // namespace

Probe probe(const std::filesystem::path& path, const RomSpec& spec) {
    auto start = std::chrono::steady_clock::now();
    Probe result;
    result.path = path;
    auto finish = [&](Status status) {
        result.status = status;
        result.milliseconds = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
        return result;
    };

    std::error_code ec;
    std::filesystem::file_status st = std::filesystem::status(path, ec);
    if (!std::filesystem::exists(st)) {
        if (ec && ec != std::errc::no_such_file_or_directory) {
            result.detail = ec.message();
            return finish(Status::Unreadable);
        }
        if (std::filesystem::is_symlink(std::filesystem::symlink_status(path, ec))) {
            result.detail = "It's a link to a file that isn't there.";
        }
        return finish(Status::Missing);
    }
    if (!std::filesystem::is_regular_file(st)) {
        result.detail = std::filesystem::is_directory(st) ? "It's a folder, not a file." : "It isn't a regular file.";
        return finish(Status::NotAFile);
    }

    std::ifstream in(path, std::ios::binary);
    if (!in) {
        result.detail = std::strerror(errno);
        return finish(Status::Unreadable);
    }
    uint64_t size = std::filesystem::file_size(path, ec);
    if (ec) {
        result.detail = ec.message();
        return finish(Status::Unreadable);
    }
    // Nothing near this size is the dump; don't read a huge file to say so.
    constexpr uint64_t max_read = 128ull * 1024 * 1024;
    result.size = size;
    std::vector<uint8_t> data(size_t(std::min(size, max_read)));
    if (!data.empty()) {
        in.read(reinterpret_cast<char*>(data.data()), std::streamsize(data.size()));
        if (!in) {
            result.detail = std::strerror(errno);
            return finish(Status::Unreadable);
        }
    }

    if (size == spec.size && XXH3_64bits(data.data(), data.size()) == spec.xxh3) {
        return finish(Status::Good);
    }

    if (size == 0) {
        result.detail = "The file is empty.";
        return finish(Status::Wrong);
    }

    ByteOrder order = byte_order(data);
    if (order == ByteOrder::Swapped2 || order == ByteOrder::Swapped4) {
        std::vector<uint8_t> converted = data;
        to_big_endian(converted, order);
        if (converted.size() == spec.size && XXH3_64bits(converted.data(), converted.size()) == spec.xxh3) {
            std::string error;
            if (!write_whole_file(path, converted, error)) {
                result.detail = error;
                return finish(Status::ConvertFailed);
            }
            result.converted = true;
            return finish(Status::Good);
        }
    }

    if (size <= max_read) {
        result.sha1 = sha1_hex(data.data(), data.size());
    }
    if (order == ByteOrder::NotARom) {
        result.detail = "It isn't an N64 ROM.";
    }
    else {
        std::vector<uint8_t> big_endian = data;
        if (order != ByteOrder::BigEndian) {
            to_big_endian(big_endian, order);
        }
        result.detail = likely_cause(big_endian, size, spec);
    }
    return finish(Status::Wrong);
}

PromptText prompt_text(const Probe& probe, const RomSpec& spec) {
    std::string folder = probe.path.parent_path().string();
    std::string file = probe.path.filename().string();
    std::string dump = spec.game_name + " " + spec.dump_name;
    std::string needs = spec.game_name + " needs your own " + spec.dump_name + " dump. Its SHA-1 is:\n" + spec.sha1;
    std::string again = "Then press Load ROM again.";

    PromptText text;
    switch (probe.status) {
        case Status::Good:
            break;
        case Status::Missing:
            text.header = "ROM Not Found";
            text.body = needs + "\n\nCopy it into this folder:\n" + folder + "\nand name it " + file +
                ". A .v64 or .n64 dump works too." +
                (probe.detail.empty() ? std::string() : "\n\nThe " + file + " there now is a link to a file that isn't there.") +
                "\n\n" + again;
            break;
        case Status::NotAFile:
        case Status::Unreadable:
            text.header = "Can't Read the ROM";
            text.body = "There's a " + file + " in\n" + folder + "\nbut it can't be read. " + probe.detail +
                "\n\n" + needs + "\n\nPut the dump there as a normal file. " + again;
            break;
        case Status::ConvertFailed:
            text.header = "Can't Read the ROM";
            text.body = file + " in\n" + folder + "\nis the right dump in .v64 or .n64 byte order, but saving the converted copy failed: " +
                probe.detail + "\n\nCheck the folder can be written to, or convert the dump to .z64 yourself. " + again;
            break;
        case Status::Wrong:
            text.header = "Wrong ROM";
            text.body = file + " in\n" + folder + "\nisn't the right dump. " + probe.detail +
                "\n\nFound: " + size_text(probe.size) +
                (probe.sha1.empty() ? std::string() : "\nSHA-1 " + probe.sha1) +
                "\nNeeded: " + dump + ", " + size_text(spec.size) +
                "\nSHA-1 " + spec.sha1 +
                "\n\nReplace the file with your own dump of that version. " + again;
            break;
    }
    return text;
}

} // namespace banjo::frame_rom

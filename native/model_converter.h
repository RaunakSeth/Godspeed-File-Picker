#pragma once

#include <cstdio>
#include <string>

#ifdef __APPLE__
#include <assimp/cfileio.h>
#include <assimp/cexport.h>
#include <assimp/cimport.h>
#endif

namespace godspeed {
#ifdef __APPLE__
using ::aiScene;
using ImportFile = aiFile;
using ImportIO = aiFileIO;
using SeekResult = aiReturn;
using SeekOrigin = aiOrigin;
#else
using SeekResult = int;
using SeekOrigin = int;
struct aiScene;
struct ImportFile;
struct ImportIO;

// C ABI exposed by Assimp's cfileio.h. The application loads the recovered
// binary dynamically so its C++ ABI and implementation remain independent.
struct ImportFile {
    size_t (*read)(ImportFile*, char*, size_t, size_t);
    size_t (*write)(ImportFile*, const char*, size_t, size_t);
    size_t (*tell)(ImportFile*);
    size_t (*size)(ImportFile*);
    SeekResult (*seek)(ImportFile*, size_t, SeekOrigin);
    void (*flush)(ImportFile*);
    char* UserData;
};

struct ImportIO {
    ImportFile* (*open)(ImportIO*, const char*, const char*);
    void (*close)(ImportIO*, ImportFile*);
    char* UserData;
};

#endif

using Error = const char* (*)();
#ifdef __APPLE__
using Import = decltype(&aiImportFileEx);
using Export = decltype(&aiExportScene);
using Release = decltype(&aiReleaseImport);
#else
using Import = const aiScene* (*)(const char*, unsigned, ImportIO*);
using Export = int (*)(const aiScene*, const char*, const char*, unsigned);
using Release = void (*)(const aiScene*);
#endif

inline FILE* stream(ImportFile* file) {
    return reinterpret_cast<FILE*>(file->UserData);
}

inline ImportFile* openFile(ImportIO* io, const char* name, const char* mode) {
    if (mode[0] != 'r' || std::string(mode).find('+') != std::string::npos) return nullptr;
    // Flutter stages each user-selected file under its display name in this directory.
    // Ignore the original parent path in references, including paths authored on Windows.
    const std::string requested(name);
    const auto basename = requested.substr(requested.find_last_of("/\\") + 1);
    if (basename.empty() || basename == "." || basename == "..") return nullptr;
    const auto path = std::string(io->UserData) + "/" + basename;
    auto* input = std::fopen(path.c_str(), "rb");
    if (!input) return nullptr;
    return new ImportFile{
        [](ImportFile* f, char* data, size_t size, size_t count) {
            return std::fread(data, size, count, stream(f));
        },
        [](ImportFile*, const char*, size_t, size_t) -> size_t { return 0; },
        [](ImportFile* f) { return static_cast<size_t>(ftello(stream(f))); },
        [](ImportFile* f) -> size_t {
            auto* input = stream(f);
            const auto position = ftello(input);
            if (fseeko(input, 0, SEEK_END) != 0) return 0;
            const auto size = ftello(input);
            fseeko(input, position, SEEK_SET);
            return size < 0 ? 0 : static_cast<size_t>(size);
        },
        [](ImportFile* f, size_t offset, SeekOrigin origin) {
            return static_cast<SeekResult>(fseeko(stream(f), static_cast<off_t>(offset), origin) == 0 ? 0 : -1);
        },
        [](ImportFile*) {},
        reinterpret_cast<char*>(input)
    };
}

inline void closeFile(ImportIO*, ImportFile* file) {
    std::fclose(stream(file));
    delete file;
}


inline std::string convert(const std::string& source, const std::string& dest,
                           Import load, Export save, Release release, Error error) {
    auto directory = source.substr(0, source.find_last_of('/'));
    ImportIO io{openFile, closeFile, directory.data()};
    constexpr unsigned flags = 0x8 | 0x2 | 0x40 | 0x400 | 0x10000000;
    const aiScene* scene = load(source.c_str(), flags, &io);
    if (!scene) {
        const char* detail = error ? error() : nullptr;
        return detail && *detail
            ? std::string("Assimp could not import this model: ") + detail
            : "Assimp could not import this model";
    }
    const int status = save(scene, "glb2", dest.c_str(), 0);
    release(scene);
    return status == 0 ? "" : "Assimp GLB export failed";
}
}

#include <jni.h>
#include <dlfcn.h>

#include <cstdio>
#include <string>

namespace {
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
    int (*seek)(ImportFile*, size_t, int);
    void (*flush)(ImportFile*);
    char* data;
};

struct ImportIO {
    ImportFile* (*open)(ImportIO*, const char*, const char*);
    void (*close)(ImportIO*, ImportFile*);
    char* data;
};

using Import = const aiScene* (*)(const char*, unsigned, ImportIO*);
using Export = int (*)(const aiScene*, const char*, const char*, unsigned);
using Release = void (*)(const aiScene*);

FILE* stream(ImportFile* file) {
    return reinterpret_cast<FILE*>(file->data);
}

ImportFile* openFile(ImportIO* io, const char* name, const char* mode) {
    if (mode[0] != 'r' || std::string(mode).find('+') != std::string::npos) return nullptr;
    // Flutter stages each user-selected file under its display name in this directory.
    // Ignore the original parent path in references, including paths authored on Windows.
    const std::string requested(name);
    const auto basename = requested.substr(requested.find_last_of("/\\") + 1);
    if (basename.empty() || basename == "." || basename == "..") return nullptr;
    const auto path = std::string(io->data) + "/" + basename;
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
        [](ImportFile* f, size_t offset, int origin) {
            return fseeko(stream(f), static_cast<off_t>(offset), origin) == 0 ? 0 : -1;
        },
        [](ImportFile*) {},
        reinterpret_cast<char*>(input)
    };
}

void closeFile(ImportIO*, ImportFile* file) {
    std::fclose(stream(file));
    delete file;
}

std::string utf8(JNIEnv* env, jbyteArray arr) {
    const auto length = env->GetArrayLength(arr);
    std::string result(static_cast<size_t>(length), '\0');
    if (length) env->GetByteArrayRegion(arr, 0, length, reinterpret_cast<jbyte*>(result.data()));
    return result;
}
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_example_manas3dmodelapp_BlenderNative_convert(JNIEnv* env, jobject,
                                                      jbyteArray input, jbyteArray output) {
    void* library = dlopen("libassimp.so", RTLD_NOW | RTLD_LOCAL);
    if (!library) return env->NewStringUTF("Assimp library could not be loaded");
    const auto load = reinterpret_cast<Import>(dlsym(library, "aiImportFileEx"));
    const auto save = reinterpret_cast<Export>(dlsym(library, "aiExportScene"));
    const auto release = reinterpret_cast<Release>(dlsym(library, "aiReleaseImport"));
    if (!load || !save || !release) {
        dlclose(library);
        return env->NewStringUTF("Assimp conversion API unavailable");
    }
    const auto source = utf8(env, input);
    const auto dest = utf8(env, output);
    auto directory = source.substr(0, source.find_last_of('/'));
    ImportIO io{openFile, closeFile, directory.data()};
    constexpr unsigned flags = 0x8 | 0x2 | 0x40 | 0x400 | 0x10000000;
    const aiScene* scene = load(source.c_str(), flags, &io);
    if (!scene) {
        dlclose(library);
        return env->NewStringUTF("Assimp could not import this model");
    }
    const int status = save(scene, "glb2", dest.c_str(), 0);
    release(scene);
    dlclose(library);
    return status == 0 ? nullptr : env->NewStringUTF("Assimp GLB export failed");
}

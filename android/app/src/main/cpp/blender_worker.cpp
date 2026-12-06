#include <jni.h>
#include <dlfcn.h>
#include <string>

namespace {
struct aiScene;
using Import = const aiScene* (*)(const char*, unsigned);
using Export = int (*)(const aiScene*, const char*, const char*, unsigned);
using Release = void (*)(const aiScene*);

std::string utf8(JNIEnv* env, jbyteArray arr) {
    auto length = env->GetArrayLength(arr);
    std::string result(static_cast<size_t>(length), '\0');
    if (length) env->GetByteArrayRegion(arr, 0, length, reinterpret_cast<jbyte*>(&result[0]));
    return result;
}
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_example_manas3dmodelapp_BlenderNative_convert(JNIEnv* env, jobject,
                                                      jbyteArray input, jbyteArray output) {
    // The recovered Assimp binary is loaded unchanged in a separate process.
    void* library = dlopen("libassimp.so", RTLD_NOW | RTLD_LOCAL);
    if (!library) return env->NewStringUTF("Assimp library could not be loaded");
    auto load = reinterpret_cast<Import>(dlsym(library, "aiImportFile"));
    auto save = reinterpret_cast<Export>(dlsym(library, "aiExportScene"));
    auto release = reinterpret_cast<Release>(dlsym(library, "aiReleaseImport"));
    if (!load || !save || !release) {
        dlclose(library);
        return env->NewStringUTF("Assimp conversion API unavailable");
    }
    const auto source = utf8(env, input);
    const auto dest = utf8(env, output);
    // Triangulate, join vertices, generate smooth normals, validate.
    const aiScene* scene = load(source.c_str(), 0x8 | 0x2 | 0x40 | 0x400);
    if (!scene) {
        dlclose(library);
        return env->NewStringUTF("Assimp could not import this Blender file");
    }
    const int status = save(scene, "glb2", dest.c_str(), 0x800000);
    release(scene);
    dlclose(library);
    return status == 0 ? nullptr : env->NewStringUTF("Assimp GLB export failed");
}

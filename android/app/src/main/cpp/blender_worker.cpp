#include <jni.h>
#include <dlfcn.h>

#include <cstdio>
#include <string>

#include "../../../../../native/model_converter.h"

namespace {
using namespace godspeed;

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
    const auto error = reinterpret_cast<Error>(dlsym(library, "aiGetErrorString"));
    const auto message = convert(utf8(env, input), utf8(env, output), load, save, release, error);
    dlclose(library);
    return message.empty() ? nullptr : env->NewStringUTF(message.c_str());
}

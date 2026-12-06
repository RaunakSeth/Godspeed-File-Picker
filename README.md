# Godspeed File Picker

A recovered Flutter Android project for local 3D model selection, conversion and viewing. The app imports model files, converts non-GLB/glTF files to GLB using Assimp in a background isolate, saves model paths locally and supports interactive previews and fullscreen AR-enabled O3D viewing.

## Recovery fidelity

Recovered from the supplied debug APK (version 1.0.0+1, application ID `com.example.manas3dmodelapp`). The Dart kernel embedded the actual source text, so all three app Dart files and all 21 Dart files from the custom Assimp package are exact extracted bytes, not decompiler approximations.

The Assimp package was based on [RaunakSeth/assimp.dart at 8d960a620f51b6fe144296823117bd79bffcd715](https://github.com/RaunakSeth/assimp.dart/tree/8d960a620f51b6fe144296823117bd79bffcd715). Compared after CRLF normalization, 19 library files match its Git blobs; two contain changes recovered from the APK:
- `lib/src/assimp.dart`: importFile, importFileWithProperties, applyPostProcessing.
- `lib/src/export.dart`: export result logging and enum-index success check.

The local path dependency deliberately preserves these uncommitted changes instead of fetching the older Git version. See `recovery/assimp-changes.diff` and `recovery/checksums.json`. Upstream licensing is preserved in the vendored package.

The original compiled ARM64 `libassimp.so` and app launcher icons were extracted verbatim. Native Assimp C/C++ source and original CMake/build options cannot be reconstructed exactly from the shared object. The pinned fork also contains a larger native library, but it is not byte-identical to the APK's packed binary.

Android project and root pubspec files were reconstructed, not extracted. Dependency versions come from the kernel source URIs, where available. The original Dart runtime reports 3.8.1; Flutter 3.32.x with that Dart version is a sensible starting point. Compile/target SDK 35, minimum SDK 21 and AGP 8.7.3 were read from the APK. Kotlin and Gradle wrapper versions were inferred. The original lockfile, Android signing keys, git history and non-packaged files were not recovered. Debug builds are ARM64 only because that is the only available custom Assimp ABI.

## Build on a development machine

Install Flutter, JDK 17 and Android SDK 35. Ensure Flutter and Python 3 are on PATH.

```sh
python tools/bootstrap_android.py
flutter pub get
flutter build apk --debug --target-platform android-arm64
```

Alternatively, open the root in Android Studio after bootstrapping and run on an ARM64 Android device. Generated Gradle wrapper files and local.properties can be created by the development tools. No original signing key is included, so an APK signed with a different key cannot replace an existing installed APK signed with the original key without uninstalling it first.

The recovered project has been checked against the APK source and artifact hashes; it has not yet been compiled or run in a Flutter/Android SDK environment. Original behavior and code have been preserved rather than refactored.

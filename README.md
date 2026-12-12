# Godspeed File Picker

Godspeed File Picker imports, inspects, and plays local 3D models on Android. The library supports search, renaming, re-importing, sharing, exporting, and removing assets.

## Import and view a model

1. Tap **Import model**. Select the model and any companion files together. For example, select an OBJ with its MTL and textures, or a glTF with its buffers and textures. Companion names must be unique within the selection. If Android identifies the model MIME type, you can also use **Open with** or **Share** from another app.
2. Tap the model in the library. Use touch gestures to orbit, pan, and zoom. The top toolbar resets the camera, adjusts lighting, toggles wireframe, and displays geometry counts and model bounds.
3. When a model contains animations, select a clip and use the play button and timeline. The viewer shows the selected clip’s elapsed time and duration.
4. Use the asset menu to export a copy through Android’s document picker or share it through the Android Sharesheet.

The import engine copies self-contained GLB files as-is, embeds selected resources in glTF files, and routes other files through the recovered Assimp binary. OBJ, STL, PLY, DAE, 3DS, FBX, and legacy BLEND are covered by the host compatibility harness. The exact material and animation features that survive conversion depend on the source format and importer. If a Blender file cannot be converted, export it as glTF Binary (.glb) from Blender.

Converted files are reused when the selected files and their contents match. Removing one library entry only deletes its saved payload when no other entry references it.

## Build and verify

Use Flutter 3.32.2 and JDK 17. Install Android SDK Platforms 34 and 35, Build Tools 34.0.0 and 35.0.0, NDK 27.0.12077973, and CMake 3.22.1 with the Android SDK manager. The repository includes the Gradle wrapper.

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub lib test
flutter test --no-pub
flutter build apk --release --target-platform android-arm64 --no-pub
python3 tools/verify_release.py build/app/outputs/flutter-apk/app-release.apk
```

The release uses the Phase 0 safe-import package ID `com.example.manas3dmodelapp.blendfix`. An upgrade over an existing installation requires the key used to sign that installation. Omit `android/key.properties` for an unsigned verification build. To sign with your release keystore, create that local file with `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`. Use an absolute keystore path or a path relative to `android/`. Keep the keystore and properties outside source control.

For a side-by-side test installation, build in release mode with the Gradle property `godspeedTestInstall` set to `true`. In a POSIX shell, run `ORG_GRADLE_PROJECT_godspeedTestInstall=true flutter build apk --release --target-platform android-arm64 --no-pub`. The test package uses the `.test` suffix and must be signed with a test key.

The packaged, recovered Assimp library is ARM64 and has 4 KB ELF segment alignment. A 16 KB-compatible Assimp build needs to be produced and verified before distributing to Android devices or stores that require 16 KB alignment.

## iOS build

On macOS with Flutter, Xcode, CocoaPods, and CMake, run `tools/build_ios_assimp.sh iphoneos` followed by `flutter build ios --release --no-codesign`. The iOS app uses bundle ID `com.raunakseth.godspeedfilepicker` and targets iOS 15 or later. To build for the simulator, run `tools/build_ios_assimp.sh iphonesimulator` and `flutter build ios --simulator --debug`.

iOS supports importing models from Files, local Assimp conversion, model inspection and animation, and sharing and exporting. Native conversion runs on a background queue on iOS. The GitHub Actions device artifact requires Apple signing before it can be installed on an iPhone. To distribute through TestFlight, select your Apple team for the Runner target in `ios/Runner.xcworkspace`, register the bundle ID in App Store Connect, and archive and upload the signed app with Xcode.

Converted models open when texture files are absent. The import confirmation lists missing texture files. Select the matching images alongside the model and re-import to restore those materials.

## Regression checks and benchmarks

- The Flutter suite covers saved-library compatibility, glTF dependency embedding, cache reuse and invalidation, GLB structure validation, and conversion failure cleanup.
- The browser harness generates an animated GLB with two clips and a static GLB. It uses O3D’s actual bundled renderer to exercise loading, clip switching, playback, pause, seeking, wireframe, lighting, and camera reset. It reports the median model load time across five Chromium runs. Install Playwright for Python and provide Chromium via `--chrome` or install the Playwright Chromium browser.
- The host native harness compiles the same JNI conversion source used in the app and exercises it with the host Assimp library. It checks geometry, normals, and an OBJ with an embedded texture and a material color. It reports the median conversion time for each input across five runs. Provide Blender to generate an FBX fixture and a compatible legacy BLEND file to test that importer.

```sh
python3 tools/test_viewer.py /path/to/o3d-3.1.3/assets/model-viewer.min.js
python3 tools/test_native_import.py --assimp /path/to/libassimp.so \
  --blender blender --blend-fixture /path/to/legacy.blend
```

For Android release verification, use an ARM64 device and the release-signed APK. Check cold and warm imports, invalid-file recovery, Open with, inbound and outbound sharing, export cancellation, and playback in Android WebView. Compare cold and cached import durations using the debug `Godspeed import` log line with the same source files. Desktop measurements vary by Chromium, WebGL driver, and host Assimp version.

## Recovery fidelity

The initial recovery commit used the supplied debug APK (version 1.0.0+1, application ID `com.example.manas3dmodelapp`). Its Dart kernel included the original source text for all three app Dart files and all 21 Dart files from the custom Assimp package.

The Assimp package was based on [RaunakSeth/assimp.dart at 8d960a620f51b6fe144296823117bd79bffcd715](https://github.com/RaunakSeth/assimp.dart/tree/8d960a620f51b6fe144296823117bd79bffcd715). Compared after CRLF normalization, 19 library files match its Git blobs; two contain changes recovered from the APK:
- `lib/src/assimp.dart`: importFile, importFileWithProperties, applyPostProcessing.
- `lib/src/export.dart`: export result logging and enum-index success check.

The local path dependency deliberately preserves these uncommitted changes instead of fetching the older Git version. See `recovery/assimp-changes.diff` and `recovery/checksums.json`. Upstream licensing is preserved in the vendored package.

The original compiled ARM64 `libassimp.so` and app launcher icons were extracted verbatim. Native Assimp C/C++ source and original CMake/build options cannot be reconstructed exactly from the shared object. The pinned fork also contains a larger native library, but it is not byte-identical to the APK's packed binary.

The Android project and root pubspec were reconstructed. Dependency versions come from the kernel source URIs, where available. The original Dart runtime reports 3.8.1; Flutter 3.32.x with that Dart version is a sensible starting point. Compile/target SDK 35, minimum SDK 21 and AGP 8.7.3 were read from the APK. Kotlin and Gradle wrapper versions were inferred. The original lockfile, Android signing keys, git history and non-packaged files were not recovered. Builds are ARM64 only because that is the only available custom Assimp ABI.

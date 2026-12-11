"""Exercise the Android JNI conversion source against a host Assimp library."""
import argparse
import json
import os
from pathlib import Path
import shutil
import statistics
import struct
import subprocess
import tempfile
import time

from model_fixtures import native_models

ROOT = Path(__file__).resolve().parents[1]


def run(library, blender, blend_fixture):
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        source = work / "sources"
        source.mkdir()
        native_models(source)
        if blend_fixture:
            shutil.copyfile(blend_fixture, source / "cube.blend")
        if blender:
            subprocess.run([
                blender, "--background", "--factory-startup", "--threads", "2", "--python-exit-code", "1",
                "--python-expr", "import bpy; bpy.ops.export_scene.fbx(filepath="
                + repr(str(source / "cube.fbx")) + ")",
            ], check=True, stdout=subprocess.DEVNULL)
        javac = shutil.which("javac")
        if not javac:
            raise RuntimeError("A JDK with javac must be on PATH.")
        java = Path(javac).resolve().parents[1]
        subprocess.run([
            "c++", "-std=c++17", "-Wall", "-Wextra", "-Werror", "-shared", "-fPIC",
            "-I" + str(java / "include"), "-I" + str(java / "include/linux"),
            str(ROOT / "android/app/src/main/cpp/blender_worker.cpp"), "-ldl",
            "-o", str(work / "libgodspeed_blend.so"),
        ], check=True)
        (work / "libassimp.so").symlink_to(library)
        harness = work / "BlenderNative.java"
        harness.write_text("""package com.example.manas3dmodelapp;
import java.nio.charset.StandardCharsets;
public class BlenderNative {
    static { System.loadLibrary("godspeed_blend"); }
    native String convert(byte[] source, byte[] destination);
    public static void main(String[] args) {
        BlenderNative worker = new BlenderNative();
        for (int i = 0; i < args.length; i += 2) {
            long start = System.nanoTime();
            String error = worker.convert(args[i].getBytes(StandardCharsets.UTF_8),
                                          args[i + 1].getBytes(StandardCharsets.UTF_8));
            if (error != null) throw new IllegalStateException(args[i] + ": " + error);
            System.out.println((System.nanoTime() - start) / 1_000_000.0);
        }
    }
}""")
        subprocess.run([str(java / "bin/javac"), "-d", str(work), str(harness)], check=True)
        formats = [source / "painted.obj", *sorted(source.glob("triangle.*"))]
        if blender:
            formats.append(source / "cube.fbx")
        if blend_fixture:
            formats.append(source / "cube.blend")
        targets = [work / (model.suffix[1:] + ".glb") for model in formats]
        pairs = [str(path) for pair in zip(formats, targets) for path in pair]
        timings = subprocess.check_output([
            str(java / "bin/java"), "-cp", str(work), "com.example.manas3dmodelapp.BlenderNative",
            *(pairs * 5),
        ], env={**os.environ, "LD_LIBRARY_PATH": str(work)}, text=True)
        times = [float(line) for line in timings.splitlines()]
        for i, (source_file, result) in enumerate(zip(formats, targets)):
            raw = result.read_bytes()
            magic, version, size, json_size, kind = struct.unpack_from("<4sIII4s", raw)
            assert (magic, version, size, kind) == (b"glTF", 2, len(raw), b"JSON")
            model = json.loads(raw[20:20 + json_size])
            assert model["meshes"], source_file
            assert "NORMAL" in model["meshes"][0]["primitives"][0]["attributes"], source_file
            if source_file.suffix == ".obj":
                assert model.get("textures"), "OBJ texture was lost"
                assert model["images"][0].get("bufferView") is not None, "Texture was not embedded"
                assert any(material["pbrMetallicRoughness"].get("baseColorFactor", [])[:3]
                           == [0.25, 0.5, 0.75] for material in model["materials"])
            print(f"{source_file.suffix}: median {statistics.median(times[i::len(formats)]):.2f} ms")
        invalid = subprocess.run([
            str(java / "bin/java"), "-cp", str(work), "com.example.manas3dmodelapp.BlenderNative",
            str(source / "missing.obj"), str(work / "invalid.glb"),
        ], env={**os.environ, "LD_LIBRARY_PATH": str(work)}, capture_output=True, text=True)
        assert invalid.returncode != 0 and "Assimp could not import" in invalid.stderr
        assert not (work / "invalid.glb").exists()


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--assimp", type=Path, required=True, help="Path to a host libassimp.so")
    cli.add_argument("--blender", help="Optional Blender executable to generate an FBX fixture")
    cli.add_argument("--blend-fixture", type=Path, help="Optional BLEND fixture supported by host Assimp")
    args = cli.parse_args()
    run(args.assimp.resolve(strict=True), args.blender, args.blend_fixture)

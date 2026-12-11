"""Generate small original models for the compatibility and viewer tests."""
import json
import struct
import zlib


def animated_glb(path, animated=True):
    # Triangle positions and two translations of different lengths.
    vectors = struct.pack("<25f", 0, 0, 0, 1, 0, 0, 0, 1, 0,
                          0, 1, 0, 0, 0, 0.5, 0, 0,
                          0, 2, 0, 0, 0, 0, 0.5, 0)
    model = {
        "asset": {"version": "2.0"},
        "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {"baseColorFactor": [0.2, 0.7, 0.4, 1],
                                                "metallicFactor": 0}}],
        "buffers": [{"byteLength": len(vectors)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": start, "byteLength": length}
            for start, length in [(0, 36), (36, 8), (44, 24), (68, 8), (76, 24)]
        ],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3",
             "min": [0, 0, 0], "max": [1, 1, 0]},
            {"bufferView": 1, "componentType": 5126, "count": 2, "type": "SCALAR",
             "min": [0], "max": [1]},
            {"bufferView": 2, "componentType": 5126, "count": 2, "type": "VEC3"},
            {"bufferView": 3, "componentType": 5126, "count": 2, "type": "SCALAR",
             "min": [0], "max": [2]},
            {"bufferView": 4, "componentType": 5126, "count": 2, "type": "VEC3"},
        ],
    }
    if animated:
        model["animations"] = [
            {"name": name, "samplers": [{"input": index, "output": index + 1}],
             "channels": [{"sampler": 0, "target": {"node": 0, "path": "translation"}}]}
            for name, index in [("Slide", 1), ("Lift", 3)]
        ]
    payload = json.dumps(model, separators=(",", ":")).encode()
    payload += b" " * (-len(payload) % 4)
    body = struct.pack("<I4s", len(payload), b"JSON") + payload
    body += struct.pack("<I4s", len(vectors), b"BIN\0") + vectors
    path.write_bytes(struct.pack("<4sII", b"glTF", 2, 12 + len(body)) + body)


def native_models(folder):
    (folder / "painted.obj").write_text(
        "mtllib materials/painted.mtl\no Triangle\n"
        "v 0 0 0\nv 1 0 0\nv 0 1 0\n"
        "vt 0 0\nvt 1 0\nvt 0 1\nusemtl Green\nf 1/1 2/2 3/3\n"
    )
    (folder / "painted.mtl").write_text("newmtl Green\nKd 0.25 0.5 0.75\nmap_Kd swatch.png\n")

    def png_chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data)))

    (folder / "swatch.png").write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
        + png_chunk(b"IDAT", zlib.compress(b"\x00\x40\x80\xc0"))
        + png_chunk(b"IEND", b"")
    )
    (folder / "triangle.stl").write_text(
        "solid triangle\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\n"
        "vertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid triangle\n"
    )
    (folder / "triangle.ply").write_text(
        "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\n"
        "property float y\nproperty float z\nelement face 1\n"
        "property list uchar int vertex_indices\nend_header\n"
        "0 0 0\n1 0 0\n0 1 0\n3 0 1 2\n"
    )
    (folder / "triangle.dae").write_text("""<?xml version="1.0"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><up_axis>Y_UP</up_axis></asset>
<library_geometries><geometry id="triangle"><mesh>
<source id="positions"><float_array id="coords" count="9">0 0 0 1 0 0 0 1 0</float_array>
<technique_common><accessor source="#coords" count="3" stride="3">
<param name="X" type="float"/><param name="Y" type="float"/><param name="Z" type="float"/>
</accessor></technique_common></source>
<vertices id="vertices"><input semantic="POSITION" source="#positions"/></vertices>
<triangles count="1"><input semantic="VERTEX" source="#vertices" offset="0"/><p>0 1 2</p></triangles>
</mesh></geometry></library_geometries>
<library_visual_scenes><visual_scene id="scene"><node id="node"><instance_geometry url="#triangle"/>
</node></visual_scene></library_visual_scenes>
<scene><instance_visual_scene url="#scene"/></scene></COLLADA>
""")

    def chunk(kind, data):
        return struct.pack("<HI", kind, len(data) + 6) + data

    points = chunk(0x4110, struct.pack("<H9f", 3, 0, 0, 0, 1, 0, 0, 0, 1, 0))
    faces = chunk(0x4120, struct.pack("<5H", 1, 0, 1, 2, 0))
    mesh = chunk(0x4100, points + faces)
    (folder / "triangle.3ds").write_bytes(chunk(0x4D4D, chunk(0x3D3D, chunk(0x4000, b"Triangle\0" + mesh))))

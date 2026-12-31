"""Rebuild the bundled mesh data with Blender 5.2. See native/ASSETS.md."""
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys

import bpy


src, target = map(lambda p: Path(p).resolve(), sys.argv[sys.argv.index("--") + 1:])
target.mkdir(exist_ok=True, parents=True)


def read_model(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(path))
    return sorted((o for o in bpy.data.objects if o.type == "MESH"), key=lambda o: o.name)


def triangles(obj, budget):
    # Reduce dense scans and hidden engine parts offline, keeping all UV sets.
    original = obj.data
    if len(original.polygons) > budget:
        mod = obj.modifiers.new("triangle budget", "DECIMATE")
        mod.ratio = budget / len(original.polygons)
        obj = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    mesh = obj.data
    mesh.calc_loop_triangles()
    m = obj.matrix_world
    normal = m.to_3x3().inverted().transposed()
    normals = mesh.corner_normals
    uv = mesh.uv_layers.active
    coords = [m @ v.co for v in mesh.vertices]
    for tri in mesh.loop_triangles:
        corners = []
        for i in tri.loops:
            pt = coords[mesh.loops[i].vertex_index]
            n = (normal @ normals[i].vector).normalized()
            u, v = uv.data[i].uv if uv else (0, 0)
            corners.append((pt, n, u, 1.0-v))
        yield corners


class Mesh:
    def __init__(self):
        self.data = bytearray()
        self.count = 0

    def add(self, slot, corners, convert):
        self.data.extend(struct.pack("<I", slot))
        for p, n, u, v in corners:
            self.data.extend(struct.pack("<8f", *convert(p), *convert(n), u, v))
        self.count += 1

    def write(self, name):
        print("EXPORTED", name, self.count, "triangles", flush=True)
        assert self.count
        (target / (name + ".tlm")).write_bytes(struct.pack("<4sI", b"TLM1", self.count) + self.data)


def harbor(name, slot, budget):
    mesh = Mesh()
    for obj in read_model(src / (name + ".gltf")):
        for tri in triangles(obj, budget):
            mesh.add(slot, tri, lambda p: (p.x, p.z, -p.y))
    mesh.write(name)
    for channel in ("diff", "nor_gl", "arm"):
        filename = f"{name}_{channel}_2k.jpg"
        shutil.copyfile(src / "textures" / filename, target / filename)


def otter():
    path = src / "otter.glb"
    glb = path.read_bytes()
    length, = struct.unpack_from("<I", glb, 12)
    gltf = json.loads(glb[20:20+length])
    assert gltf["asset"]["extras"]["license"].startswith("CC-BY-4.0")
    for index, label in [(0, "paint"), (8, "engine"), (12, "interior"), (18, "seats"), (16, "panel")]:
        image = gltf["images"][gltf["textures"][index]["source"]]
        view = gltf["bufferViews"][image["bufferView"]]
        start = length + 28 + view.get("byteOffset", 0)
        output = target / f"otter_{label}.png"
        data = glb[start:start+view["byteLength"]]
        if data[25] == 3:  # MTKTextureLoader rejects palette-indexed PNG
            subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", "pipe:0",
                            "-pix_fmt", "rgb24", str(output)], input=data, check=True)
        else:
            output.write_bytes(data)
    mesh = Mesh()
    for obj in read_model(path):
        # The source merges the blades and airframe into a single material.
        # Split the blades at the propeller plane for independent rotation.
        mat = obj.material_slots[0].name
        if mat in ("DefaultWhite", "DefaultWhite_texture.png"):
            slot = 13
        elif mat == "DefaultWhite_engine.png":
            slot = 15
        elif mat == "DefaultWhite_interior.png":
            slot = 16
        elif mat == "DefaultWhite_seats.png":
            slot = 17
        elif mat == "DefaultWhite_panel.png":
            slot = 18
        elif mat == "transparentExt":
            slot = 19
        elif mat in ("rougetransp", "verttransp"):
            slot = 20 if mat == "rougetransp" else 21
        else:
            # Instrument needles and dial faces are invisible from the pier.
            continue
        budget = {15: 6200, 17: 540, 18: 1200}.get(slot, 50000)
        for tri in triangles(obj, budget):
            blade = mat == "DefaultWhite_texture.png" and max(c[0].x for c in tri) < -5.94
            mesh.add(14 if blade else slot, tri, lambda p: (-p.x, p.z, p.y))
    mesh.write("otter")


otter()
harbor("wooden_crate_02", 12, 6000)
harbor("coast_rocks_05", 10, 21500)
harbor("coastal_cliff_02", 11, 33500)

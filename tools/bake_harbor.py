"""Rebuild the bundled mesh data with Blender 5.2. See native/ASSETS.md."""
from pathlib import Path
import shutil
import struct
import sys

import bpy


src, target = map(lambda p: Path(p).resolve(), sys.argv[sys.argv.index("--") + 1:])
target.mkdir(exist_ok=True, parents=True)


def read_model(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(path))
    return sorted((o for o in bpy.data.objects if o.type == "MESH"), key=lambda o: o.name)


def triangles(obj, budget):
    # Reduce dense shoreline scans offline, keeping all UV sets.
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


harbor("coast_rocks_05", 10, 21500)
harbor("coastal_cliff_02", 11, 33500)

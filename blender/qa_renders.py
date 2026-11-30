from __future__ import annotations

from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

from blender.kinematics import ArmGeometrySpec
from blender.macbook_pencil import WorkstationSpec, new_mesh_obj
from blender.materials import assign_material


def _set_active_nla_clip(rig_nodes: dict[str, bpy.types.Object], clip_name: str) -> None:
    for role, node in rig_nodes.items():
        if role == "Base" or node.animation_data is None:
            continue
        for track in node.animation_data.nla_tracks:
            track.mute = track.name != clip_name


def render_qa_shots(
    qa_dir: Path,
    ws: WorkstationSpec,
    arm_spec: ArmGeometrySpec,
    mats: dict[str, bpy.types.Material],
    links: dict[str, bpy.types.Object],
    pencil: bpy.types.Object,
    props: dict[str, bpy.types.Object],
    rig_r: dict[str, bpy.types.Object],
) -> None:
    _ = (ws, arm_spec)
    qa_dir.mkdir(parents=True, exist_ok=True)
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = 1440
    scene.render.resolution_y = 960
    scene.render.film_transparent = False

    hidden_templates = list(links.values()) + [pencil] + list(props.values())
    for obj in hidden_templates:
        obj.hide_render = True

    world = bpy.data.worlds.get("World") or bpy.data.worlds.new("World")
    scene.world = world
    if world.node_tree:
        bg = world.node_tree.nodes.get("Background")
        if bg:
            bg.inputs[0].default_value = (0.010, 0.014, 0.022, 1.0)
            bg.inputs[1].default_value = 0.85

    preview_col = bpy.data.collections.new("PreviewQA")
    scene.collection.children.link(preview_col)

    bm_fl = bmesh.new()
    bmesh.ops.create_grid(bm_fl, x_segments=1, y_segments=1, size=14.0)
    fl_obj = new_mesh_obj("QAFloor", bm_fl, preview_col)
    assign_material(fl_obj, mats["FactoryWallPanel"])

    def spawn_copy(src: bpy.types.Object, parent: bpy.types.Object | None, loc: tuple[float, float, float] = (0.0, 0.0, 0.0)) -> bpy.types.Object:
        cp = src.copy()
        cp.hide_render = False
        preview_col.objects.link(cp)
        if parent is not None:
            cp.parent = parent
        cp.location = loc
        return cp

    spawn_copy(links["ArmLink0_Base"], rig_r["Base"])
    spawn_copy(links["ArmLink1_Turret"], rig_r["Turret"])
    spawn_copy(links["ArmLink2_Upper"], rig_r["Upper"])
    spawn_copy(links["ArmLink3_Forearm"], rig_r["Forearm"])
    w_cp = spawn_copy(links["ArmLink4_WristChuck"], rig_r["Wrist"])
    spawn_copy(pencil, w_cp)

    spawn_copy(props["ScannerGate"], None, (-3.25, -0.35, 0.0))
    spawn_copy(props["ConveyorMacClosed"], None, (-3.99, -0.95, 0.68))
    spawn_copy(props["ConveyorMacOpen"], None, (-2.51, 0.25, 0.68))
    spawn_copy(props["TelemetryRack"], None, (3.85, 1.45, 0.0))
    spawn_copy(props["CorridorGantryBay"], None, (-2.40, 0.0, 0.0))

    def add_area(name: str, loc: tuple[float, float, float], energy: float, color: tuple[float, float, float], size: float, target: Vector) -> None:
        ldata = bpy.data.lights.new(name, type="AREA")
        ldata.energy = energy
        ldata.color = color
        ldata.size = size
        lobj = bpy.data.objects.new(name, ldata)
        preview_col.objects.link(lobj)
        lobj.location = loc
        lobj.rotation_mode = "QUATERNION"
        lobj.rotation_quaternion = (target - Vector(loc)).normalized().to_track_quat("-Z", "Y")

    center = Vector((0.35, 0.15, 2.2))
    add_area("KeyLight", (-3.2, -5.4, 5.8), 520.0, (1.0, 0.97, 0.94), 4.5, center)
    add_area("RimLight", (4.5, 4.2, 5.4), 420.0, (0.78, 0.90, 1.0), 4.0, center)
    add_area("FillLight", (0.2, -6.2, 2.8), 260.0, (0.88, 0.94, 1.0), 4.8, center)

    cam_data = bpy.data.cameras.new("QACam")
    cam_data.lens = 38.0
    cam_obj = bpy.data.objects.new("QACam", cam_data)
    preview_col.objects.link(cam_obj)
    cam_obj.rotation_mode = "QUATERNION"
    scene.camera = cam_obj

    nla_shots = [
        ("01-megafactory-full-cell.png", "R_SteerScreen", 96, (-3.6, -8.8, 3.45), Vector((0.05, 0.20, 2.25))),
        ("02-macro-right-option-tap.png", "R_SteerTrackpad", 18, (-1.15, -2.35, 2.82), Vector((0.36, -0.06, 2.02))),
        ("03-arm-profile-plinth-to-elbow.png", "R_SketchLasso", 40, (5.35, -5.05, 3.05), Vector((1.45, 0.25, 2.25))),
        ("04-trackpad-glide-pose.png", "R_SteerTrackpad", 86, (-1.45, -2.75, 2.95), Vector((0.22, -0.18, 2.08))),
        ("05-conveyor-macs-and-scanner-gate.png", "R_SteerScreen", 50, (-3.25, -4.65, 2.55), Vector((-3.25, -0.25, 1.45))),
    ]
    for fname, clip_name, frame_num, cam_loc, look_at in nla_shots:
        _set_active_nla_clip(rig_r, clip_name)
        scene.frame_set(frame_num)
        cam_obj.location = cam_loc
        cam_obj.rotation_quaternion = (look_at - Vector(cam_loc)).normalized().to_track_quat("-Z", "Y")
        scene.render.filepath = str(qa_dir / fname)
        bpy.ops.render.render(write_still=True)

    for role, node in rig_r.items():
        if role != "Base" and node.animation_data is not None:
            for track in node.animation_data.nla_tracks:
                track.mute = False
    scene.frame_set(0)

    for obj in list(preview_col.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    bpy.data.collections.remove(preview_col)
    for obj in hidden_templates:
        obj.hide_render = False

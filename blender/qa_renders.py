from __future__ import annotations

from pathlib import Path
import bpy
from mathutils import Vector

from kinematics import ArmGeometrySpec
from macbook_pencil import WorkstationSpec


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
    links: dict[str, bpy.types.Object],
    pencil: bpy.types.Object,
    arch: bpy.types.Object,
    rig_r: dict[str, bpy.types.Object],
    base_r: Vector,
) -> None:
    _ = (ws, arm_spec, base_r)
    qa_dir.mkdir(parents=True, exist_ok=True)
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = 1440
    scene.render.resolution_y = 960
    scene.render.film_transparent = False

    hidden_templates = list(links.values()) + [pencil, arch]
    for obj in hidden_templates:
        obj.hide_render = True

    world = bpy.data.worlds.get("World") or bpy.data.worlds.new("World")
    scene.world = world
    if world.node_tree:
        bg = world.node_tree.nodes.get("Background")
        if bg:
            bg.inputs[0].default_value = (0.012, 0.016, 0.024, 1.0)
            bg.inputs[1].default_value = 0.8

    preview_col = bpy.data.collections.new("PreviewQA")
    scene.collection.children.link(preview_col)

    def spawn_copy(src: bpy.types.Object, parent: bpy.types.Object) -> bpy.types.Object:
        cp = src.copy()
        cp.hide_render = False
        preview_col.objects.link(cp)
        cp.parent = parent
        cp.location = (0.0, 0.0, 0.0)
        return cp

    spawn_copy(links["ArmLink0_Base"], rig_r["Base"])
    spawn_copy(links["ArmLink1_Turret"], rig_r["Turret"])
    spawn_copy(links["ArmLink2_Upper"], rig_r["Upper"])
    spawn_copy(links["ArmLink3_Forearm"], rig_r["Forearm"])
    w_cp = spawn_copy(links["ArmLink4_WristChuck"], rig_r["Wrist"])
    p_cp = pencil.copy()
    p_cp.hide_render = False
    preview_col.objects.link(p_cp)
    p_cp.parent = w_cp
    p_cp.location = (0.0, 0.0, 0.0)

    def add_area(
        name: str, loc: tuple[float, float, float], energy: float, color: tuple[float, float, float], size: float, target: Vector
    ) -> None:
        ldata = bpy.data.lights.new(name, type="AREA")
        ldata.energy = energy
        ldata.color = color
        ldata.size = size
        lobj = bpy.data.objects.new(name, ldata)
        preview_col.objects.link(lobj)
        lobj.location = loc
        lobj.rotation_mode = "QUATERNION"
        lobj.rotation_quaternion = (target - Vector(loc)).normalized().to_track_quat("-Z", "Y")

    center = Vector((0.35, 0.15, 0.65))
    add_area("KeyLight", (-1.8, -2.6, 2.8), 165.0, (1.0, 0.97, 0.94), 2.5, center)
    add_area("RimLight", (2.5, 2.2, 2.6), 145.0, (0.78, 0.90, 1.0), 2.3, center)
    add_area("FillLight", (0.2, -3.2, 1.4), 70.0, (0.88, 0.94, 1.0), 2.8, center)

    cam_data = bpy.data.cameras.new("QACam")
    cam_data.lens = 42.0
    cam_obj = bpy.data.objects.new("QACam", cam_data)
    preview_col.objects.link(cam_obj)
    cam_obj.rotation_mode = "QUATERNION"
    scene.camera = cam_obj

    nla_shots = [
        ("01-hero-screen-touch.png", "R_SteerScreen", 96, (-1.65, -2.75, 1.48), Vector((0.38, 0.18, 0.68))),
        ("02-macro-right-option-tap.png", "R_SteerTrackpad", 18, (-0.95, -1.92, 1.04), Vector((0.36, -0.06, 0.24))),
        ("03-arm-profile-joints.png", "R_SketchLasso", 40, (2.95, -2.65, 1.72), Vector((0.55, 0.22, 0.88))),
        ("04-trackpad-glide-pose.png", "R_SteerTrackpad", 86, (-1.35, -2.35, 1.24), Vector((0.22, -0.18, 0.34))),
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

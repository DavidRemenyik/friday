from __future__ import annotations

import json
import math
import sys
from pathlib import Path
from typing import Literal

import bpy
from mathutils import Euler, Quaternion, Vector

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from blender.factory_props import (
    build_conveyor_mac_closed,
    build_conveyor_mac_open,
    build_corridor_gantry_bay,
    build_scanner_gate,
    build_telemetry_rack,
)
from blender.kinematics import ArmGeometrySpec, solve_6dof_stylus_pose
from blender.macbook_pencil import (
    WorkstationSpec,
    build_apple_pencil,
    build_macbook_air,
    build_station_desk,
)
from blender.materials import build_studio_palette
from blender.qa_renders import render_qa_shots
from blender.robot_arm import build_robot_arm_links
from blender.trajectories import Waypoint, clip_definitions, sample_clip_trajectory

FPS = 30
LOOP_FRAMES = 180
LOOP_SECONDS = LOOP_FRAMES / FPS


def create_arm_proxy_hierarchy(
    prefix: str,
    base_pos: Vector,
    arm_spec: ArmGeometrySpec,
    col: bpy.types.Collection,
) -> dict[str, bpy.types.Object]:
    nodes: dict[str, bpy.types.Object] = {}
    for key in ("Base", "Turret", "Upper", "Forearm", "Wrist"):
        empty = bpy.data.objects.new(f"{prefix}_{key}", None)
        empty.empty_display_size = 0.10
        empty.rotation_mode = "QUATERNION"
        col.objects.link(empty)
        nodes[key] = empty

    nodes["Base"].location = base_pos
    nodes["Turret"].parent = nodes["Base"]
    nodes["Turret"].location = Vector((0.0, 0.0, arm_spec.turret_z))
    nodes["Upper"].parent = nodes["Turret"]
    nodes["Upper"].location = Vector((0.0, 0.0, arm_spec.shoulder_z - arm_spec.turret_z))
    nodes["Forearm"].parent = nodes["Upper"]
    nodes["Forearm"].location = Vector((0.0, 0.0, arm_spec.upper_len))
    nodes["Wrist"].parent = nodes["Forearm"]
    nodes["Wrist"].location = Vector((0.0, 0.0, arm_spec.forearm_len))
    return nodes


def bake_rig_clip(
    rig_nodes: dict[str, bpy.types.Object],
    clip_name: str,
    side: Literal[-1, 1],
    base_pos: Vector,
    ws: WorkstationSpec,
    arm_spec: ArmGeometrySpec,
    waypoints: list[Waypoint],
) -> tuple[float, float, list[dict[str, float | str]]]:
    actions: dict[str, bpy.types.Action] = {}
    for role, node in rig_nodes.items():
        if role == "Base":
            continue
        act = bpy.data.actions.new(name=f"{clip_name}_{role}")
        node.animation_data_create()
        node.animation_data.action = act
        actions[role] = act

    prev_quats: dict[str, Quaternion] = {}
    first_quats: dict[str, Quaternion] = {}
    max_nib_err = 0.0
    seam_delta = 0.0
    samples_meta: list[dict[str, float | str]] = []
    shoulder_pos = base_pos + Vector((0.0, 0.0, arm_spec.shoulder_z))

    for f in range(LOOP_FRAMES + 1):
        t_norm = (f % LOOP_FRAMES) / LOOP_FRAMES
        nib_target, pen_dir, active_wp = sample_clip_trajectory(ws, side, waypoints, t_norm)
        solved = solve_6dof_stylus_pose(arm_spec, base_pos, nib_target, pen_dir)

        q_turret = Euler((0.0, 0.0, solved.q1_yaw), "XYZ").to_quaternion()
        q_upper = Euler((0.0, solved.q2_shoulder, 0.0), "XYZ").to_quaternion()
        q_fore = Euler((0.0, solved.q3_elbow, 0.0), "XYZ").to_quaternion()
        q_chain = q_turret @ q_upper @ q_fore
        q_wrist_local = q_chain.inverted() @ solved.wrist_world_quat

        local_map = {
            "Turret": q_turret,
            "Upper": q_upper,
            "Forearm": q_fore,
            "Wrist": q_wrist_local,
        }
        for role, q in local_map.items():
            q_clean = q.copy()
            if role in prev_quats and prev_quats[role].dot(q_clean) < 0.0:
                q_clean.negate()
            prev_quats[role] = q_clean
            if f == 0:
                first_quats[role] = q_clean.copy()
            elif f == LOOP_FRAMES:
                seam_delta = max(seam_delta, 1.0 - abs(first_quats[role].dot(q_clean)))
            node = rig_nodes[role]
            node.rotation_quaternion = q_clean
            node.keyframe_insert(data_path="rotation_quaternion", frame=f)

        nib_actual = solved.wrist_world_pos + (solved.wrist_world_quat @ Vector((0.0, 0.0, -ws.pen_grip_from_nib)))
        wrist_req = nib_target + pen_dir.normalized() * ws.pen_grip_from_nib
        if (wrist_req - shoulder_pos).length <= (arm_spec.upper_len + arm_spec.forearm_len - 0.05):
            max_nib_err = max(max_nib_err, (nib_actual - nib_target).length)

        if f < LOOP_FRAMES and f % 3 == 0:
            s_norm = ws.screen_normal()
            rel_scr = nib_actual - Vector((0.0, ws.hinge_y, ws.hinge_z))
            tilt = math.radians(ws.lid_tilt_deg)
            v_axis = Vector((0.0, math.sin(tilt), math.cos(tilt)))
            scr_u = nib_actual.x / ws.screen_w + 0.5
            scr_v = (rel_scr.dot(v_axis) - ws.screen_v0) / ws.screen_h
            scr_dist = rel_scr.dot(s_norm) - 0.005
            pad_u = nib_actual.x / ws.trackpad_w + 0.5
            pad_v = (nib_actual.y - ws.trackpad_y) / ws.trackpad_d + 0.5
            pad_dist = nib_actual.z - (ws.desk_z + ws.body_h + 0.004)
            samples_meta.append({
                "t": round(t_norm, 4),
                "kind": active_wp.kind,
                "su": round(scr_u, 4),
                "sv": round(scr_v, 4),
                "sd": round(scr_dist, 4),
                "pu": round(pad_u, 4),
                "pv": round(pad_v, 4),
                "pd": round(pad_dist, 4),
            })

    for role, node in rig_nodes.items():
        if role == "Base" or node.animation_data is None:
            continue
        act = actions[role]
        track = node.animation_data.nla_tracks.new()
        track.name = clip_name
        strip = track.strips.new(clip_name, 0, act)
        strip.name = clip_name
        node.animation_data.action = None

    return max_nib_err, seam_delta, samples_meta


def main() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = FPS
    scene.frame_start = 0
    scene.frame_end = LOOP_FRAMES

    export_col = bpy.data.collections.new("FridayCorridorAssets")
    scene.collection.children.link(export_col)

    mats = build_studio_palette()
    ws = WorkstationSpec()
    arm_spec = ArmGeometrySpec(pen_grip_from_nib=ws.pen_grip_from_nib)

    build_station_desk(ws, mats, export_col)
    build_macbook_air(ws, mats, export_col)
    pencil = build_apple_pencil(ws, mats, export_col)
    links = build_robot_arm_links(arm_spec, mats, export_col)
    props = {
        "ConveyorMacClosed": build_conveyor_mac_closed(mats, export_col),
        "ConveyorMacOpen": build_conveyor_mac_open(mats, export_col),
        "ScannerGate": build_scanner_gate(mats, export_col),
        "TelemetryRack": build_telemetry_rack(mats, export_col),
        "CorridorGantryBay": build_corridor_gantry_bay(mats, export_col),
    }

    base_r = Vector((1.95, 0.78, 0.0))
    base_l = Vector((-1.95, 0.78, 0.0))
    rig_r = create_arm_proxy_hierarchy("RigR", base_r, arm_spec, export_col)
    rig_l = create_arm_proxy_hierarchy("RigL", base_l, arm_spec, export_col)

    clips = clip_definitions()
    meta_clips: dict[str, list[dict[str, float | str]]] = {}
    max_err_all = 0.0
    max_seam_all = 0.0
    for cname, wps in clips.items():
        err_r, seam_r, samples_r = bake_rig_clip(rig_r, f"R_{cname}", 1, base_r, ws, arm_spec, wps)
        err_l, seam_l, samples_l = bake_rig_clip(rig_l, f"L_{cname}", -1, base_l, ws, arm_spec, wps)
        max_err_all = max(max_err_all, err_r, err_l)
        max_seam_all = max(max_seam_all, seam_r, seam_l)
        meta_clips[f"R_{cname}"] = samples_r
        meta_clips[f"L_{cname}"] = samples_l

    qa_env = Path(sys.argv[-1]) if sys.argv[-1].endswith("blender-qa") else (REPO_ROOT / ".build" / "blender-qa")
    render_qa_shots(qa_env, ws, arm_spec, mats, links, pencil, props, rig_r)

    out_dir = REPO_ROOT / "site-v2" / "models"
    out_dir.mkdir(parents=True, exist_ok=True)
    glb_path = out_dir / "friday-corridor.glb"
    meta_path = out_dir / "friday-corridor-meta.json"

    bpy.ops.export_scene.gltf(
        filepath=str(glb_path),
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_nla_strips=True,
        export_bake_animation=False,
        export_optimize_animation_size=True,
        export_optimize_animation_keep_anim_object=True,
    )

    meta_payload = {
        "fps": FPS,
        "loopSeconds": LOOP_SECONDS,
        "maxNibError": round(max_err_all, 6),
        "maxSeamDelta": round(max_seam_all, 8),
        "deskZ": ws.desk_z,
        "armBaseR": [base_r.x, base_r.z, -base_r.y],
        "armBaseL": [base_l.x, base_l.z, -base_l.y],
        "penGripFromNib": ws.pen_grip_from_nib,
        "clips": meta_clips,
    }
    meta_path.write_text(json.dumps(meta_payload, separators=(",", ":")), encoding="utf-8")
    print(f"EXPORT_OK glb={glb_path.stat().st_size}B max_nib_err={max_err_all:.6f} seam={max_seam_all:.8f}")


if __name__ == "__main__":
    main()

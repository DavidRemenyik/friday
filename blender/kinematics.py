from __future__ import annotations

import math
from dataclasses import dataclass

from mathutils import Matrix, Quaternion, Vector


@dataclass(frozen=True, slots=True)
class ArmGeometrySpec:
    turret_z: float = 1.16
    shoulder_z: float = 2.38
    upper_len: float = 2.38
    forearm_len: float = 2.18
    pen_grip_from_nib: float = 0.76


@dataclass(frozen=True, slots=True)
class SolvedArmPose:
    q1_yaw: float
    q2_shoulder: float
    q3_elbow: float
    wrist_world_pos: Vector
    wrist_world_quat: Quaternion


def solve_6dof_stylus_pose(
    spec: ArmGeometrySpec,
    base_pos: Vector,
    nib_pos: Vector,
    pen_dir: Vector,
) -> SolvedArmPose:
    pen_unit = pen_dir.normalized()
    wrist_pos = nib_pos + pen_unit * spec.pen_grip_from_nib
    shoulder_pos = base_pos + Vector((0.0, 0.0, spec.shoulder_z))
    rel = wrist_pos - shoulder_pos

    horiz = math.hypot(rel.x, rel.y)
    q1 = math.atan2(rel.y, rel.x) if horiz > 1e-6 else 0.0

    l1 = spec.upper_len
    l2 = spec.forearm_len
    dist_raw = math.hypot(horiz, rel.z)
    dist = max(abs(l1 - l2) + 0.04, min(l1 + l2 - 0.04, dist_raw))

    phi = math.atan2(horiz, rel.z)
    cos_alpha = max(-1.0, min(1.0, (l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist)))
    alpha = math.acos(cos_alpha)
    q2 = phi - alpha

    scale = dist / dist_raw if dist_raw > 1e-6 else 1.0
    target_r = horiz * scale
    target_z = rel.z * scale
    dr = target_r - l1 * math.sin(q2)
    dz = target_z - l1 * math.cos(q2)
    theta_fore = math.atan2(dr, dz)
    q3 = theta_fore - q2

    actual_r = l1 * math.sin(q2) + l2 * math.sin(theta_fore)
    actual_z = l1 * math.cos(q2) + l2 * math.cos(theta_fore)
    actual_wrist = shoulder_pos + Vector((math.cos(q1) * actual_r, math.sin(q1) * actual_r, actual_z))

    y_turret = Vector((-math.sin(q1), math.cos(q1), 0.0))
    z_wrist = pen_unit
    x_cand = y_turret.cross(z_wrist)
    if x_cand.length < 1e-4:
        x_cand = Vector((0.0, 0.0, 1.0)).cross(z_wrist)
    x_wrist = x_cand.normalized()
    y_wrist = z_wrist.cross(x_wrist).normalized()
    rot_mat = Matrix((
        (x_wrist.x, y_wrist.x, z_wrist.x),
        (x_wrist.y, y_wrist.y, z_wrist.y),
        (x_wrist.z, y_wrist.z, z_wrist.z),
    ))
    return SolvedArmPose(
        q1_yaw=q1,
        q2_shoulder=q2,
        q3_elbow=q3,
        wrist_world_pos=actual_wrist,
        wrist_world_quat=rot_mat.to_quaternion(),
    )

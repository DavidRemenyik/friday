from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Literal

from mathutils import Vector

from blender.macbook_pencil import WorkstationSpec


@dataclass(frozen=True, slots=True)
class Waypoint:
    t: float
    kind: Literal["screen", "trackpad", "key_opt", "key_ret", "hover"]
    u: float
    v: float
    lift: float


def smooth01(x: float) -> float:
    c = max(0.0, min(1.0, x))
    return c * c * (3.0 - 2.0 * c)


def waypoint_to_3d(
    ws: WorkstationSpec,
    side: Literal[-1, 1],
    wp: Waypoint,
) -> tuple[Vector, Vector]:
    s_norm = ws.screen_normal()
    if wp.kind == "screen":
        pos = ws.screen_point(wp.u, wp.v, lift=wp.lift)
        pen_dir = (s_norm * 0.72 + Vector((side * 0.44, -0.10, 0.54))).normalized()
        return pos, pen_dir
    if wp.kind == "trackpad":
        pos = ws.trackpad_point(wp.u, wp.v, lift=wp.lift)
        pen_dir = Vector((side * 0.46, -0.32, 0.83)).normalized()
        return pos, pen_dir
    if wp.kind == "key_opt":
        pos = Vector((ws.right_opt_x, ws.right_opt_y, ws.key_top_z + wp.lift))
        pen_dir = Vector((side * 0.46, -0.30, 0.84)).normalized()
        return pos, pen_dir
    if wp.kind == "key_ret":
        pos = Vector((ws.return_key_x, ws.return_key_y, ws.key_top_z + wp.lift))
        pen_dir = Vector((side * 0.45, -0.28, 0.85)).normalized()
        return pos, pen_dir
    pos = ws.screen_point(wp.u, wp.v, lift=0.26 + wp.lift)
    pen_dir = (s_norm * 0.64 + Vector((side * 0.44, -0.16, 0.62))).normalized()
    return pos, pen_dir


def sample_clip_trajectory(
    ws: WorkstationSpec,
    side: Literal[-1, 1],
    waypoints: list[Waypoint],
    t_norm: float,
) -> tuple[Vector, Vector, Waypoint]:
    t = t_norm % 1.0
    n = len(waypoints)
    idx_a = n - 1
    for i in range(n):
        if waypoints[i].t <= t:
            idx_a = i
    idx_b = (idx_a + 1) % n
    wp_a, wp_b = waypoints[idx_a], waypoints[idx_b]
    t_a = wp_a.t
    t_b = wp_b.t if idx_b > idx_a else wp_b.t + 1.0
    t_cur = t if t >= t_a else t + 1.0
    alpha = smooth01((t_cur - t_a) / max(1e-5, t_b - t_a))

    pos_a, dir_a = waypoint_to_3d(ws, side, wp_a)
    pos_b, dir_b = waypoint_to_3d(ws, side, wp_b)
    pos = pos_a.lerp(pos_b, alpha)

    hop_dist = (pos_b - pos_a).length
    surface_switch = wp_a.kind != wp_b.kind
    arc_amp = (0.28 if surface_switch else 0.0) + min(
        0.16, hop_dist * 0.14 if (wp_a.lift > 0.02 or wp_b.lift > 0.02) else 0.0
    )
    if arc_amp > 0.0:
        arc_dir = (ws.screen_normal() * 0.55 + Vector((0.0, -0.28, 0.80))).normalized()
        pos = pos + arc_dir * (math.sin(math.pi * alpha) * arc_amp)

    return pos, dir_a.lerp(dir_b, alpha).normalized(), wp_b if alpha > 0.5 else wp_a


def clip_definitions() -> dict[str, list[Waypoint]]:
    return {
        "SteerScreen": [
            Waypoint(0.00, "hover", 0.28, 0.68, 0.04),
            Waypoint(0.10, "screen", 0.26, 0.68, 0.00),
            Waypoint(0.18, "screen", 0.26, 0.68, 0.10),
            Waypoint(0.30, "screen", 0.34, 0.48, 0.00),
            Waypoint(0.56, "screen", 0.72, 0.52, 0.00),
            Waypoint(0.66, "screen", 0.72, 0.52, 0.12),
            Waypoint(0.78, "screen", 0.52, 0.84, 0.00),
            Waypoint(0.86, "screen", 0.52, 0.84, 0.09),
        ],
        "SteerTrackpad": [
            Waypoint(0.00, "key_opt", 0.50, 0.50, 0.26),
            Waypoint(0.07, "key_opt", 0.50, 0.50, -0.003),
            Waypoint(0.20, "key_opt", 0.50, 0.50, -0.003),
            Waypoint(0.28, "key_opt", 0.50, 0.50, 0.24),
            Waypoint(0.38, "trackpad", 0.20, 0.18, 0.00),
            Waypoint(0.56, "trackpad", 0.80, 0.22, 0.00),
            Waypoint(0.72, "trackpad", 0.48, 0.15, -0.002),
            Waypoint(0.86, "screen", 0.72, 0.42, 0.00),
        ],
        "SketchLasso": [
            Waypoint(0.00, "hover", 0.50, 0.56, 0.04),
            Waypoint(0.10, "screen", 0.50, 0.70, 0.00),
            Waypoint(0.22, "screen", 0.66, 0.56, 0.00),
            Waypoint(0.34, "screen", 0.50, 0.40, 0.00),
            Waypoint(0.46, "screen", 0.34, 0.56, 0.00),
            Waypoint(0.56, "screen", 0.50, 0.70, 0.00),
            Waypoint(0.68, "key_ret", 0.50, 0.50, -0.003),
            Waypoint(0.84, "screen", 0.76, 0.72, 0.00),
        ],
    }

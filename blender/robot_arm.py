from __future__ import annotations

import math

import bmesh
import bpy
from kinematics import ArmGeometrySpec
from macbook_pencil import join_into, new_mesh_obj, rounded_rect_prism
from materials import assign_material, polish_mesh
from mathutils import Matrix, Vector


def lofted_capsule_beam(
    name: str,
    z0: float,
    z1: float,
    radii_profile: list[tuple[float, float, float]],
    dome_bot: float,
    dome_top: float,
    col: bpy.types.Collection,
    ring_segs: int = 40,
) -> bpy.types.Object:
    bm = bmesh.new()
    rings: list[list[bmesh.types.BMVert]] = []
    _, rx0, ry0 = radii_profile[0]
    _, rx1, ry1 = radii_profile[-1]

    for d_idx in range(4, 0, -1):
        ang_d = (math.pi * 0.5) * (d_idx / 5.0)
        sc, zc = math.cos(ang_d), z0 - math.sin(ang_d) * dome_bot
        rings.append([bm.verts.new((math.cos(2.0 * math.pi * s / ring_segs) * rx0 * sc, math.sin(2.0 * math.pi * s / ring_segs) * ry0 * sc, zc)) for s in range(ring_segs)])

    for frac, rx, ry in radii_profile:
        z = z0 + (z1 - z0) * frac
        rings.append([bm.verts.new((math.cos(2.0 * math.pi * s / ring_segs) * rx, math.sin(2.0 * math.pi * s / ring_segs) * ry, z)) for s in range(ring_segs)])

    for d_idx in range(1, 5):
        ang_d = (math.pi * 0.5) * (d_idx / 5.0)
        sc, zc = math.cos(ang_d), z1 + math.sin(ang_d) * dome_top
        rings.append([bm.verts.new((math.cos(2.0 * math.pi * s / ring_segs) * rx1 * sc, math.sin(2.0 * math.pi * s / ring_segs) * ry1 * sc, zc)) for s in range(ring_segs)])

    for r_idx in range(len(rings) - 1):
        r_a, r_b = rings[r_idx], rings[r_idx + 1]
        for s in range(ring_segs):
            sn = (s + 1) % ring_segs
            bm.faces.new((r_a[s], r_a[sn], r_b[sn], r_b[s]))

    pole_bot = bm.verts.new((0.0, 0.0, z0 - dome_bot))
    pole_top = bm.verts.new((0.0, 0.0, z1 + dome_top))
    for s in range(ring_segs):
        sn = (s + 1) % ring_segs
        bm.faces.new((rings[0][sn], rings[0][s], pole_bot))
        bm.faces.new((rings[-1][s], rings[-1][sn], pole_top))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    obj = new_mesh_obj(name, bm, col)
    polish_mesh(obj, smooth_angle_deg=65.0)
    return obj


def cyl_along(
    name: str, r1: float, r2: float, depth: float, axis: str, center: tuple[float, float, float], col: bpy.types.Collection, segs: int = 36
) -> bpy.types.Object:
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs, radius1=r1, radius2=r2, depth=depth)
    if axis == "X":
        bmesh.ops.rotate(bm, verts=bm.verts, matrix=Matrix.Rotation(math.pi * 0.5, 3, "Y"))
    elif axis == "Y":
        bmesh.ops.rotate(bm, verts=bm.verts, matrix=Matrix.Rotation(math.pi * 0.5, 3, "X"))
    bmesh.ops.translate(bm, verts=bm.verts, vec=center)
    obj = new_mesh_obj(name, bm, col)
    polish_mesh(obj, bevel_width=0.006, bevel_segments=3, smooth_angle_deg=48.0)
    return obj


def smooth_bezier_pts(p0: Vector, p1: Vector, p2: Vector, p3: Vector, count: int = 24) -> list[Vector]:
    return [
        (p0 * ((1.0 - i / (count - 1)) ** 3))
        + (p1 * (3.0 * ((1.0 - i / (count - 1)) ** 2) * (i / (count - 1))))
        + (p2 * (3.0 * (1.0 - i / (count - 1)) * ((i / (count - 1)) ** 2)))
        + (p3 * ((i / (count - 1)) ** 3))
        for i in range(count)
    ]


def conduit_tube(name: str, pts: list[Vector], radius: float, col: bpy.types.Collection, ring_segs: int = 18) -> bpy.types.Object:
    bm = bmesh.new()
    rings: list[list[bmesh.types.BMVert]] = []
    for idx, p in enumerate(pts):
        tang = (pts[1] - pts[0] if idx == 0 else pts[-1] - pts[-2] if idx == len(pts) - 1 else pts[idx + 1] - pts[idx - 1]).normalized()
        ref = Vector((0.0, 1.0, 0.0)) if abs(tang.y) < 0.9 else Vector((1.0, 0.0, 0.0))
        u_ax = tang.cross(ref).normalized()
        v_ax = tang.cross(u_ax).normalized()
        rings.append([bm.verts.new(p + (u_ax * math.cos(2.0 * math.pi * s / ring_segs) + v_ax * math.sin(2.0 * math.pi * s / ring_segs)) * radius) for s in range(ring_segs)])
    for i in range(len(rings) - 1):
        for s in range(ring_segs):
            sn = (s + 1) % ring_segs
            bm.faces.new((rings[i][s], rings[i][sn], rings[i + 1][sn], rings[i + 1][s]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    obj = new_mesh_obj(name, bm, col)
    polish_mesh(obj, smooth_angle_deg=65.0)
    return obj


def build_robot_arm_links(
    spec: ArmGeometrySpec, mats: dict[str, bpy.types.Material], col: bpy.types.Collection
) -> dict[str, bpy.types.Object]:
    base = cyl_along("ArmLink0_Base", 0.34, 0.30, 0.16, "Z", (0.0, 0.0, 0.08), col, segs=40)
    assign_material(base, mats["AnodizedSilver"])
    col_ped = cyl_along("BasePedestal", 0.27, 0.24, 1.68, "Z", (0.0, 0.0, -0.84), col, segs=36)
    assign_material(col_ped, mats["DarkAnodized"])
    foot_flange = cyl_along("BaseFoot", 0.44, 0.40, 0.07, "Z", (0.0, 0.0, -1.66), col, segs=40)
    assign_material(foot_flange, mats["BrushedTitanium"])
    mint_ring = cyl_along("BaseMintLED", 0.312, 0.312, 0.022, "Z", (0.0, 0.0, 0.115), col, segs=40)
    assign_material(mint_ring, mats["FridayMintLED"])
    bolts: list[bpy.types.Object] = [col_ped, foot_flange, mint_ring]
    for b_idx in range(8):
        ang = 2.0 * math.pi * (b_idx / 8.0)
        bolt = cyl_along("Bolt", 0.017, 0.017, 0.020, "Z", (math.cos(ang) * 0.255, math.sin(ang) * 0.255, 0.162), col, segs=14)
        assign_material(bolt, mats["DarkAnodized"])
        bolts.append(bolt)
    join_into(base, bolts)

    sh_local = spec.shoulder_z - 0.16
    turret = lofted_capsule_beam(
        "ArmLink1_Turret", 0.02, sh_local + 0.05, [(0.0, 0.268, 0.268), (0.30, 0.244, 0.244), (0.72, 0.192, 0.194), (1.0, 0.162, 0.180)], 0.015, 0.09, col
    )
    assign_material(turret, mats["RobotStudioWhite"])
    seam0 = cyl_along("TurretSeam", 0.274, 0.274, 0.020, "Z", (0.0, 0.0, 0.012), col, segs=40)
    assign_material(seam0, mats["DarkAnodized"])
    cap_l = cyl_along("ShoulderCapL", 0.186, 0.172, 0.056, "Y", (0.0, 0.236, sh_local), col, segs=36)
    cap_r = cyl_along("ShoulderCapR", 0.186, 0.172, 0.056, "Y", (0.0, -0.236, sh_local), col, segs=36)
    assign_material(cap_l, mats["BrushedTitanium"])
    assign_material(cap_r, mats["BrushedTitanium"])
    ring_l = cyl_along("ShoulderRingL", 0.190, 0.190, 0.018, "Y", (0.0, 0.202, sh_local), col, segs=36)
    ring_r = cyl_along("ShoulderRingR", 0.190, 0.190, 0.018, "Y", (0.0, -0.202, sh_local), col, segs=36)
    assign_material(ring_l, mats["DarkAnodized"])
    assign_material(ring_r, mats["DarkAnodized"])
    join_into(turret, [seam0, cap_l, cap_r, ring_l, ring_r])

    l1 = spec.upper_len
    upper = lofted_capsule_beam(
        "ArmLink2_Upper", 0.0, l1, [(0.0, 0.148, 0.160), (0.18, 0.136, 0.146), (0.42, 0.112, 0.120), (0.68, 0.108, 0.116), (0.86, 0.120, 0.128), (1.0, 0.128, 0.138)], 0.085, 0.085, col
    )
    assign_material(upper, mats["RobotStudioWhite"])
    band_low = lofted_capsule_beam("UpperBandLow", l1 * 0.19, l1 * 0.25, [(0.0, 0.141, 0.151), (1.0, 0.134, 0.143)], 0.004, 0.004, col, ring_segs=36)
    band_high = lofted_capsule_beam("UpperBandHigh", l1 * 0.77, l1 * 0.83, [(0.0, 0.118, 0.126), (1.0, 0.123, 0.131)], 0.004, 0.004, col, ring_segs=36)
    assign_material(band_low, mats["AnodizedSilver"])
    assign_material(band_high, mats["AnodizedSilver"])

    arc_pts = smooth_bezier_pts(Vector((-0.132, 0.0, l1 * 0.16)), Vector((-0.30, 0.0, l1 * 0.34)), Vector((-0.30, 0.0, l1 * 0.68)), Vector((-0.122, 0.0, l1 * 0.86)), count=26)
    conduit = conduit_tube("UpperConduit", arc_pts, 0.024, col)
    assign_material(conduit, mats["ConduitBraided"])
    clamp_a = cyl_along("ClampA", 0.035, 0.035, 0.028, "Z", (-0.136, 0.0, l1 * 0.16), col, segs=20)
    clamp_b = cyl_along("ClampB", 0.035, 0.035, 0.028, "Z", (-0.126, 0.0, l1 * 0.86), col, segs=20)
    assign_material(clamp_a, mats["DarkAnodized"])
    assign_material(clamp_b, mats["DarkAnodized"])
    join_into(upper, [band_low, band_high, conduit, clamp_a, clamp_b])

    l2 = spec.forearm_len
    fore = lofted_capsule_beam(
        "ArmLink3_Forearm", 0.06, l2 - 0.06, [(0.0, 0.126, 0.134), (0.24, 0.114, 0.118), (0.65, 0.088, 0.090), (1.0, 0.074, 0.075)], 0.06, 0.05, col
    )
    assign_material(fore, mats["RobotStudioWhite"])
    elb_drum = cyl_along("ElbowDrum", 0.140, 0.140, 0.29, "Y", (0.0, 0.0, 0.0), col, segs=36)
    assign_material(elb_drum, mats["RobotStudioWhite"])
    elb_cap_l = cyl_along("ElbowCapL", 0.136, 0.124, 0.046, "Y", (0.0, 0.166, 0.0), col, segs=36)
    elb_cap_r = cyl_along("ElbowCapR", 0.136, 0.124, 0.046, "Y", (0.0, -0.166, 0.0), col, segs=36)
    assign_material(elb_cap_l, mats["BrushedTitanium"])
    assign_material(elb_cap_r, mats["BrushedTitanium"])
    elb_mint = cyl_along("ElbowMint", 0.138, 0.138, 0.012, "Y", (0.0, 0.145, 0.0), col, segs=36)
    assign_material(elb_mint, mats["FridayMintLED"])
    wrist_collar = cyl_along("ForearmWristCollar", 0.080, 0.075, 0.062, "Z", (0.0, 0.0, l2 - 0.055), col, segs=32)
    assign_material(wrist_collar, mats["AnodizedSilver"])
    join_into(fore, [elb_drum, elb_cap_l, elb_cap_r, elb_mint, wrist_collar])

    bm_ws = bmesh.new()
    bmesh.ops.create_uvsphere(bm_ws, u_segments=32, v_segments=18, radius=0.082)
    wrist = new_mesh_obj("ArmLink4_WristChuck", bm_ws, col)
    assign_material(wrist, mats["AnodizedSilver"])
    polish_mesh(wrist, smooth_angle_deg=60.0)

    chuck_body = cyl_along("ChuckBody", 0.068, 0.054, 0.095, "Z", (0.0, 0.0, -0.068), col, segs=32)
    assign_material(chuck_body, mats["BrushedTitanium"])
    chuck_ring = cyl_along("ChuckMintRing", 0.070, 0.070, 0.013, "Z", (0.0, 0.0, -0.042), col, segs=32)
    assign_material(chuck_ring, mats["FridayMintLED"])
    collet_cone = cyl_along("ColletNose", 0.044, 0.054, 0.050, "Z", (0.0, 0.0, -0.135), col, segs=32)
    assign_material(collet_cone, mats["DarkAnodized"])

    jaws: list[bpy.types.Object] = [chuck_body, chuck_ring, collet_cone]
    for j_idx in range(3):
        jaw = rounded_rect_prism("StylusJaw", 0.018, 0.024, 0.075, 0.005, col, corner_segs=3)
        if isinstance(jaw.data, bpy.types.Mesh):
            jaw.data.transform(Matrix.Translation((0.038, 0.0, -0.180)))
            jaw.data.transform(Matrix.Rotation(2.0 * math.pi * (j_idx / 3.0), 4, "Z"))
        assign_material(jaw, mats["ElastomerGrip"])
        jaws.append(jaw)
    join_into(wrist, jaws)

    return {"ArmLink0_Base": base, "ArmLink1_Turret": turret, "ArmLink2_Upper": upper, "ArmLink3_Forearm": fore, "ArmLink4_WristChuck": wrist}


def build_corridor_arch_module(mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    pts_l = smooth_bezier_pts(Vector((-5.2, 0.0, -1.72)), Vector((-5.1, 0.0, 2.2)), Vector((-3.6, 0.0, 4.65)), Vector((0.0, 0.0, 4.78)), 16)
    pts_r = smooth_bezier_pts(Vector((0.0, 0.0, 4.78)), Vector((3.6, 0.0, 4.65)), Vector((5.1, 0.0, 2.2)), Vector((5.2, 0.0, -1.72)), 16)
    rib = conduit_tube("CorridorArch", pts_l + pts_r[1:], 0.11, col, ring_segs=18)
    assign_material(rib, mats["CorridorArchMetal"])
    light_bar = rounded_rect_prism("ArchLightStrip", 3.4, 0.10, 0.04, 0.015, col, corner_segs=3)
    light_bar.location = (0.0, 0.0, 4.62)
    assign_material(light_bar, mats["StudioStripLight"])
    return join_into(rib, [light_bar])

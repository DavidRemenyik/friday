import * as THREE from "./vendor/three.module.min.js";
import { GLTFLoader } from "./vendor/gltf-loader.min.js";
import { RoomEnvironment } from "./vendor/room-environment.min.js";
import { HALL_Z_END, HALL_Z_START, buildFactoryConveyorSystem } from "./corridor-conveyor.js";
import { buildMultiPrimitiveInstancer } from "./corridor-instancer.js";
import { createCorridorScreens } from "./corridor-screens.js";

const ROWS = 28;
const STATION_COUNT = ROWS * 2;
const BAY_COUNT = 33;
const BAY_SPACING = 4.80;
const BAY_Z_START = 10.5;
const ROW_Z_START = 10.5;
const ROW_SPACING = 4.80;
const RACK_ROWS = 14;
const RACK_COUNT = RACK_ROWS * 2;
const FLOOR_Y = -3.20;

const LAYOUT_DESKTOP = { x: 3.12, scale: 1.0, outwardYaw: 0.19, rackX: 6.22, rackScale: 1.0, bayScaleX: 1.0, bayScaleY: 1.0 };
const LAYOUT_PORTRAIT = { x: 1.98, scale: 0.64, outwardYaw: 0.15, rackX: 4.18, rackScale: 0.68, bayScaleX: 0.66, bayScaleY: 0.80 };

const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);

export function buildCorridorSection(renderer, disposables, onReady) {
  const group = new THREE.Group();
  group.position.set(0, 0, -56);

  const pmrem = new THREE.PMREMGenerator(renderer);
  const roomScene = new RoomEnvironment();
  const envRT = pmrem.fromScene(roomScene, 0.04);
  const envMap = envRT.texture;
  pmrem.dispose();
  roomScene.traverse((o) => {
    if (o.geometry) o.geometry.dispose();
    if (o.material) o.material.dispose();
  });
  disposables.push(envRT);

  const conveyor = buildFactoryConveyorSystem({ group, floorY: FLOOR_Y, envMap, disposables });

  const hemi = new THREE.HemisphereLight(0xeaf2ff, 0x182232, 0.92);
  const keyWarm = new THREE.DirectionalLight(0xfff6ec, 1.12);
  keyWarm.position.set(-4.0, 12.0, 10.0);
  const rimCool = new THREE.DirectionalLight(0xb4d8ff, 0.92);
  rimCool.position.set(4.5, 11.0, -8.0);
  const bayLights = [
    new THREE.PointLight(0xf4f8ff, 9.5, 24, 1.25),
    new THREE.PointLight(0xf4f8ff, 9.5, 24, 1.25),
    new THREE.PointLight(0xd4e8ff, 8.0, 28, 1.25),
    new THREE.PointLight(0xd4e8ff, 8.0, 28, 1.25),
    new THREE.PointLight(0xb8dcff, 7.5, 32, 1.25),
    new THREE.PointLight(0x6be8b4, 5.5, 20, 1.35),
  ];
  group.add(hemi, keyWarm, rimCool, ...bayLights);

  const screenBank = createCorridorScreens(disposables);
  const rigRoot = new THREE.Group();

  let meta = { loopSeconds: 6.0, clips: null };
  const stations = [];
  let staticInst = null, linkInstancers = null, loaded = false, lastPortrait = null;

  function applyStationLayout(isPortrait) {
    if (!loaded || !staticInst) return;
    lastPortrait = isPortrait;
    const cfg = isPortrait ? LAYOUT_PORTRAIT : LAYOUT_DESKTOP;
    const dummy = new THREE.Object3D();

    for (let b = 0; b < BAY_COUNT; b++) {
      dummy.position.set(0, FLOOR_Y, BAY_Z_START - b * BAY_SPACING);
      dummy.rotation.set(0, 0, 0);
      dummy.scale.set(cfg.bayScaleX, cfg.bayScaleY, 1.0);
      dummy.updateMatrix();
      staticInst.gantry.setAt(b, dummy.matrix);
    }
    staticInst.gantry.commit();

    let rk = 0;
    for (let r = 0; r < RACK_ROWS; r++) {
      const z = ROW_Z_START - ROW_SPACING * 0.5 - r * (ROW_SPACING * 2);
      for (const side of [-1, 1]) {
        dummy.position.set(side * cfg.rackX, FLOOR_Y, z);
        dummy.rotation.set(0, -side * Math.PI * 0.5, 0);
        dummy.scale.setScalar(cfg.rackScale);
        dummy.updateMatrix();
        staticInst.rack.setAt(rk++, dummy.matrix);
      }
    }
    staticInst.rack.commit();

    for (let i = 0; i < stations.length; i++) {
      const st = stations[i];
      st.anchor.position.set(st.side * cfg.x, FLOOR_Y, ROW_Z_START - st.row * ROW_SPACING);
      st.anchor.rotation.set(0, st.side * cfg.outwardYaw, 0);
      st.anchor.scale.setScalar(cfg.scale);
      st.anchor.updateMatrixWorld(true);
      staticInst.desk.setAt(st.index, st.anchor.matrixWorld);
      staticInst.mac.setAt(st.index, st.anchor.matrixWorld);
      if (st.scrMesh) st.scrMesh.matrix.copy(st.anchor.matrixWorld);
    }
    staticInst.desk.commit();
    staticInst.mac.commit();
  }

  const ready = Promise.all([
    new GLTFLoader().loadAsync(new URL("./models/friday-corridor.glb", import.meta.url).href),
    fetch(new URL("./models/friday-corridor-meta.json", import.meta.url).href).then((r) => (r.ok ? r.json() : meta)),
  ])
    .then(([gltf, metaJson]) => {
      meta = metaJson || meta;
      const byName = new Map();
      gltf.scene.traverse((obj) => {
        if (obj.name) byName.set(obj.name, obj);
        if (obj.isMesh) disposables.push(obj.geometry, obj.material);
      });

      const tuneDesk = (m) => {
        if (m.name === "FridayMintLED") return;
        const isTrim = m.name === "StudioDeskTrim";
        m.color.setHex(isTrim ? 0x323f50 : 0x0d121a);
        m.metalness = isTrim ? 0.42 : 0.10;
        m.roughness = isTrim ? 0.52 : 0.90;
        m.envMapIntensity = 0.08;
      };
      const tuneMac = (m) => {
        if (m.name === "AnodizedSilver") {
          m.color.setHex(0x8a97a8);
          m.roughness = 0.42;
          m.envMapIntensity = 0.36;
        }
      };
      const mkInst = (name, n, hook) => buildMultiPrimitiveInstancer(byName.get(name), n, envMap, group, disposables, hook);
      staticInst = {
        desk: mkInst("StationDesk", STATION_COUNT, tuneDesk),
        mac: mkInst("MacBookAir", STATION_COUNT, tuneMac),
        gantry: mkInst("CorridorGantryBay", BAY_COUNT),
        rack: mkInst("TelemetryRack", RACK_COUNT),
      };
      conveyor.bindModels(mkInst);
      const tunePlinth = (m) => {
        if (m.name === "BrushedTitanium") {
          m.color.setHex(0x3a4656);
          m.roughness = 0.50;
          m.envMapIntensity = 0.28;
        }
      };
      linkInstancers = {
        base: mkInst("ArmLink0_Base", STATION_COUNT, tunePlinth),
        turret: mkInst("ArmLink1_Turret", STATION_COUNT),
        upper: mkInst("ArmLink2_Upper", STATION_COUNT),
        forearm: mkInst("ArmLink3_Forearm", STATION_COUNT),
        wrist: mkInst("ArmLink4_WristChuck", STATION_COUNT),
        pencil: mkInst("ApplePencil", STATION_COUNT),
      };

      let screenGeo = null;
      byName.get("MacScreenSurface").traverse((c) => { if (c.isMesh && !screenGeo) screenGeo = c.geometry; });
      const clipMap = new Map(gltf.animations.map((a) => [a.name, a]));
      const rigTemplateR = byName.get("RigR_Base"), rigTemplateL = byName.get("RigL_Base");
      const rightProfiles = [0, 2, 4, 6], leftProfiles = [1, 3, 5, 7];
      let sIdx = 0;

      for (let r = 0; r < ROWS; r++) {
        for (const side of [-1, 1]) {
          const profIdx = (side > 0 ? rightProfiles : leftProfiles)[r % 4];
          const prof = screenBank.profiles[profIdx];
          const anchor = new THREE.Object3D();
          rigRoot.add(anchor);
          const prefix = side > 0 ? "RigR" : "RigL";
          const rigClone = (side > 0 ? rigTemplateR : rigTemplateL).clone(true);
          anchor.add(rigClone);

          let scrMesh = null;
          if (screenGeo) {
            scrMesh = new THREE.Mesh(screenGeo, screenBank.screens[profIdx].material);
            scrMesh.matrixAutoUpdate = false;
            group.add(scrMesh);
          }

          const mixer = new THREE.AnimationMixer(rigClone);
          const clip = clipMap.get(prof.clip);
          if (clip) mixer.clipAction(clip).play();
          stations.push({
            index: sIdx++, row: r, side, anchor, scrMesh, base: rigClone, mixer,
            turret: rigClone.getObjectByName(`${prefix}_Turret`),
            upper: rigClone.getObjectByName(`${prefix}_Upper`),
            forearm: rigClone.getObjectByName(`${prefix}_Forearm`),
            wrist: rigClone.getObjectByName(`${prefix}_Wrist`),
            phaseSeconds: prof.phase * (meta.loopSeconds || 6.0),
          });
        }
      }

      disposables.push({ dispose() { for (const st of stations) st.mixer.uncacheRoot(st.base); } });
      loaded = true;
      applyStationLayout(false);
      update(0, -16, false, 1.6);
      if (onReady) onReady();
    })
    .catch((err) => console.error("Corridor GLB load failed:", err));

  function update(t, camLocalZ, isReduced = false, aspect = 1.6) {
    const isPortrait = aspect < 0.85;
    if (loaded && isPortrait !== lastPortrait) applyStationLayout(isPortrait);

    const lz = clamp(camLocalZ - 6.0, HALL_Z_END + 10, HALL_Z_START - 2);
    bayLights[0].position.set(-3.8, 3.0, lz + 2.0);
    bayLights[1].position.set(3.8, 3.0, lz + 2.0);
    bayLights[2].position.set(-3.8, 2.8, lz - 13.0);
    bayLights[3].position.set(3.8, 2.8, lz - 13.0);
    bayLights[4].position.set(0.0, 3.2, lz - 28.0);
    bayLights[5].position.set(0.0, -1.5, lz - 6.0);
    if (!loaded || !linkInstancers) return;

    const loopDur = meta.loopSeconds || 6.0;
    const animClock = isReduced ? 0.55 : t;
    conveyor.update(animClock);
    screenBank.update(animClock, loopDur, meta.clips, isReduced);

    for (let i = 0; i < stations.length; i++) {
      const st = stations[i];
      st.mixer.setTime((animClock + st.phaseSeconds) % loopDur);
      st.anchor.updateMatrixWorld(true);
      linkInstancers.base.setAt(st.index, st.base.matrixWorld);
      linkInstancers.turret.setAt(st.index, st.turret.matrixWorld);
      linkInstancers.upper.setAt(st.index, st.upper.matrixWorld);
      linkInstancers.forearm.setAt(st.index, st.forearm.matrixWorld);
      linkInstancers.wrist.setAt(st.index, st.wrist.matrixWorld);
      linkInstancers.pencil.setAt(st.index, st.wrist.matrixWorld);
    }
    for (const inst of Object.values(linkInstancers)) inst.commit();
  }

  return { group, update, ready };
}

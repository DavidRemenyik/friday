import * as THREE from "./vendor/three.module.min.js";
import { GLTFLoader } from "./vendor/gltf-loader.min.js";
import { RoomEnvironment } from "./vendor/room-environment.min.js";
import { buildMultiPrimitiveInstancer, makeAisleFloorTexture } from "./corridor-instancer.js";
import { createCorridorScreens } from "./corridor-screens.js";

const ROWS = 18;
const STATION_COUNT = ROWS * 2;
const FLOOR_Y = -5.22;

const LAYOUT_DESKTOP = { zStart: 12.2, spacing: 6.85, x: 4.38, y: -1.04, scale: 2.32, pitch: 0.30, yaw: 0.58, archScale: 1.82, archY: -1.95 };
const LAYOUT_PORTRAIT = { zStart: 12.2, spacing: 5.65, x: 2.08, y: -1.98, scale: 1.45, pitch: 0.18, yaw: 0.56, archScale: 1.38, archY: -2.25 };

const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);

export function buildCorridorSection(renderer, disposables, onReady) {
  const group = new THREE.Group();
  group.position.set(0, 0, -56);

  const maxLen = ROWS * LAYOUT_DESKTOP.spacing + 26;
  const centerZ = LAYOUT_DESKTOP.zStart - (ROWS * LAYOUT_DESKTOP.spacing) * 0.5 + 2;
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

  const floorTex = makeAisleFloorTexture();
  const floorGeo = new THREE.PlaneGeometry(36, maxLen);
  const floorMat = new THREE.MeshStandardMaterial({ map: floorTex, color: 0x0b0f17, roughness: 0.90, metalness: 0.05, envMap, envMapIntensity: 0.10 });
  const floor = new THREE.Mesh(floorGeo, floorMat);
  floor.rotation.x = -Math.PI * 0.5;
  floor.position.set(0, FLOOR_Y, centerZ);
  group.add(floor);

  const railGeo = new THREE.BoxGeometry(0.07, 0.035, maxLen);
  const railMat = new THREE.MeshStandardMaterial({ color: 0x6c7c90, metalness: 0.60, roughness: 0.48, envMap, envMapIntensity: 0.30 });
  const mintGeo = new THREE.BoxGeometry(0.022, 0.022, maxLen);
  const mintMat = new THREE.MeshBasicMaterial({ color: 0x52cc70 });
  for (const sx of [-1.24, 1.24]) {
    const rail = new THREE.Mesh(railGeo, railMat);
    rail.position.set(sx, FLOOR_Y + 0.02, centerZ);
    const strip = new THREE.Mesh(mintGeo, mintMat);
    strip.position.set(sx * 0.9, FLOOR_Y + 0.018, centerZ);
    group.add(rail, strip);
  }
  disposables.push(floorTex, floorGeo, floorMat, railGeo, railMat, mintGeo, mintMat);

  const hemi = new THREE.HemisphereLight(0xf2f7ff, 0x1a2436, 1.35);
  const keyWarm = new THREE.DirectionalLight(0xfff8f0, 1.65);
  keyWarm.position.set(-3.5, 11.0, 9.0);
  const rimCool = new THREE.DirectionalLight(0xc4deff, 1.35);
  rimCool.position.set(4.0, 10.0, -6.0);
  const bankLeft = new THREE.PointLight(0xffffff, 24, 24, 1.15);
  const bankRight = new THREE.PointLight(0xffffff, 24, 24, 1.15);
  const aheadLeft = new THREE.PointLight(0xdceeff, 15, 28, 1.2);
  const aheadRight = new THREE.PointLight(0xdceeff, 15, 28, 1.2);
  group.add(hemi, keyWarm, rimCool, bankLeft, bankRight, aheadLeft, aheadRight);

  const screenBank = createCorridorScreens(disposables);
  const rigRoot = new THREE.Group();
  rigRoot.visible = false;
  group.add(rigRoot);

  let meta = { loopSeconds: 6.0, clips: null };
  const stations = [];
  let staticInst = null, linkInstancers = null, loaded = false, lastPortrait = null;

  function applyStationLayout(isPortrait) {
    if (!loaded || !staticInst) return;
    lastPortrait = isPortrait;
    const cfg = isPortrait ? LAYOUT_PORTRAIT : LAYOUT_DESKTOP;
    const archDummy = new THREE.Object3D();
    for (let r = 0; r < ROWS; r++) {
      archDummy.position.set(0, cfg.archY, cfg.zStart - r * cfg.spacing);
      archDummy.scale.setScalar(cfg.archScale);
      archDummy.updateMatrix();
      staticInst.arch.setAt(r, archDummy.matrix);
    }
    staticInst.arch.commit();

    for (let i = 0; i < stations.length; i++) {
      const st = stations[i];
      st.anchor.position.set(st.side * cfg.x, cfg.y, cfg.zStart - st.row * cfg.spacing);
      st.anchor.rotation.set(cfg.pitch, -st.side * cfg.yaw, 0);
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

      const matteDesk = (m) => {
        if (m.name === "FridayMintLED") return;
        const isTrim = m.name === "StudioDeskTrim";
        m.color.setHex(isTrim ? 0x3b4859 : 0x0b0f16);
        m.metalness = isTrim ? 0.50 : 0.06;
        m.roughness = isTrim ? 0.44 : 0.92;
        m.envMapIntensity = 0.12;
      };
      const darkenBaseFoot = (m) => {
        if (m.name === "BrushedTitanium") {
          m.color.setHex(0x0b0f16);
          m.metalness = 0.08;
          m.roughness = 0.92;
          m.envMapIntensity = 0.08;
        }
      };

      const tuneMacDeck = (m) => {
        if (m.name === "TrackpadGlass") {
          m.color.setHex(0x526173);
          m.metalness = 0.25;
          m.roughness = 0.42;
        }
      };
      const mkInst = (name, n, hook) => buildMultiPrimitiveInstancer(byName.get(name), n, envMap, group, disposables, hook);
      staticInst = { desk: mkInst("StationDesk", STATION_COUNT, matteDesk), mac: mkInst("MacBookAir", STATION_COUNT, tuneMacDeck), arch: mkInst("CorridorArch", ROWS) };
      linkInstancers = {
        base: mkInst("ArmLink0_Base", STATION_COUNT, darkenBaseFoot),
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

    const cfg = isPortrait ? LAYOUT_PORTRAIT : LAYOUT_DESKTOP;
    const lz = clamp(camLocalZ - 6.5, cfg.zStart - ROWS * cfg.spacing + 12, cfg.zStart - 2);
    bankLeft.position.set(-3.6, 2.5, lz + 1.8);
    bankRight.position.set(3.6, 2.5, lz + 1.8);
    aheadLeft.position.set(-3.4, 2.2, lz - 12);
    aheadRight.position.set(3.4, 2.2, lz - 12);
    if (!loaded || !linkInstancers) return;

    const loopDur = meta.loopSeconds || 6.0;
    const animClock = isReduced ? 0.55 : t;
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

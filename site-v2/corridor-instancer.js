import * as THREE from "./vendor/three.module.min.js";

export function makeFactoryFloorTexture() {
  const c = document.createElement("canvas");
  c.width = c.height = 512;
  const ctx = c.getContext("2d");
  ctx.fillStyle = "#1a2330";
  ctx.fillRect(0, 0, 512, 512);

  ctx.strokeStyle = "#0b1018";
  ctx.lineWidth = 4;
  for (let i = 0; i <= 512; i += 128) {
    ctx.beginPath();
    ctx.moveTo(i, 0);
    ctx.lineTo(i, 512);
    ctx.moveTo(0, i);
    ctx.lineTo(512, i);
    ctx.stroke();
  }

  ctx.strokeStyle = "rgba(186, 212, 242, 0.20)";
  ctx.lineWidth = 1.5;
  for (let i = 2; i <= 512; i += 128) {
    ctx.beginPath();
    ctx.moveTo(i, 0);
    ctx.lineTo(i, 512);
    ctx.moveTo(0, i);
    ctx.lineTo(512, i);
    ctx.stroke();
  }

  for (let y = 16; y < 512; y += 32) {
    for (let x = 16; x < 512; x += 32) {
      ctx.fillStyle = "#0d131c";
      ctx.beginPath();
      ctx.arc(x, y, 5.5, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = "rgba(205, 226, 250, 0.26)";
      ctx.lineWidth = 1.3;
      ctx.stroke();
    }
  }

  ctx.fillStyle = "rgba(108, 232, 168, 0.22)";
  ctx.fillRect(82, 0, 4, 512);
  ctx.fillRect(426, 0, 4, 512);

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(7, 38);
  tex.anisotropy = 4;
  return tex;
}

export function makeConveyorBeltTexture() {
  const c = document.createElement("canvas");
  c.width = 256;
  c.height = 512;
  const ctx = c.getContext("2d");
  ctx.fillStyle = "#131923";
  ctx.fillRect(0, 0, 256, 512);

  for (let y = 0; y < 512; y += 32) {
    ctx.fillStyle = "#090d13";
    ctx.fillRect(0, y, 256, 5);
    ctx.fillStyle = "#243042";
    ctx.fillRect(10, y + 5, 236, 3);
    ctx.fillStyle = "rgba(120, 224, 255, 0.35)";
    ctx.fillRect(8, y + 10, 6, 12);
    ctx.fillRect(242, y + 10, 6, 12);
  }
  ctx.fillStyle = "rgba(180, 204, 230, 0.12)";
  ctx.fillRect(126, 0, 4, 512);

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(1, 36);
  tex.anisotropy = 4;
  return tex;
}

export function buildMultiPrimitiveInstancer(templateObj, count, envMap, targetGroup, disposables, matHook) {
  const entries = [];
  templateObj.updateWorldMatrix(true, true);
  templateObj.traverse((child) => {
    if (!child.isMesh) return;
    const localOffset = child.matrixWorld.clone();
    const mat = child.material.clone();
    if (envMap && "envMap" in mat) {
      mat.envMap = envMap;
      mat.envMapIntensity = 0.50;
    }
    if (matHook) matHook(mat);
    const inst = new THREE.InstancedMesh(child.geometry, mat, count);
    inst.frustumCulled = false;
    targetGroup.add(inst);
    disposables.push(child.geometry, mat, inst);
    entries.push({ inst, localOffset });
  });

  const scratch = new THREE.Matrix4();
  return {
    setAt(index, worldMatrix) {
      for (let i = 0; i < entries.length; i++) {
        scratch.multiplyMatrices(worldMatrix, entries[i].localOffset);
        entries[i].inst.setMatrixAt(index, scratch);
      }
    },
    commit() {
      for (let i = 0; i < entries.length; i++) entries[i].inst.instanceMatrix.needsUpdate = true;
    },
  };
}

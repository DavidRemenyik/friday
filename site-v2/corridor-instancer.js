import * as THREE from "./vendor/three.module.min.js";

export function makeAisleFloorTexture() {
  const c = document.createElement("canvas");
  c.width = c.height = 512;
  const ctx = c.getContext("2d");
  ctx.fillStyle = "#080c12";
  ctx.fillRect(0, 0, 512, 512);
  ctx.strokeStyle = "rgba(150, 180, 215, 0.085)";
  ctx.lineWidth = 2;
  for (let i = 0; i <= 512; i += 64) {
    ctx.beginPath();
    ctx.moveTo(i, 0);
    ctx.lineTo(i, 512);
    ctx.moveTo(0, i);
    ctx.lineTo(512, i);
    ctx.stroke();
  }
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(6, 28);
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
      mat.envMapIntensity = 0.72;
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

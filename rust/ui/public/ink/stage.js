(function () {
  const hex = (c) => {
    const m = /^#?([0-9a-f]{6})$/i.exec(c || "");
    return m
      ? [0, 2, 4].map((i) => parseInt(m[1].slice(i, i + 2), 16) / 255)
      : null;
  };
  const mul = (a, b) => {
    const o = new Float32Array(16);
    for (let c = 0; c < 4; c++)
      for (let r = 0; r < 4; r++)
        o[c * 4 + r] =
          a[r] * b[c * 4] +
          a[4 + r] * b[c * 4 + 1] +
          a[8 + r] * b[c * 4 + 2] +
          a[12 + r] * b[c * 4 + 3];
    return o;
  };
  const identity = () =>
    new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
  const translate = (p) => {
    const m = identity();
    m[12] = p[0];
    m[13] = p[1];
    m[14] = p[2];
    return m;
  };
  const scale = (s) => {
    const v = Array.isArray(s) ? s : [s, s, s];
    const m = identity();
    m[0] = v[0];
    m[5] = v[1];
    m[10] = v[2];
    return m;
  };
  const turn = (axis, degrees) => {
    const a = (degrees * Math.PI) / 180;
    const c = Math.cos(a);
    const s = Math.sin(a);
    const m = identity();
    const [i, j] = axis === 0 ? [1, 2] : axis === 1 ? [2, 0] : [0, 1];
    m[i * 4 + i] = c;
    m[j * 4 + j] = c;
    m[i * 4 + j] = s;
    m[j * 4 + i] = -s;
    return m;
  };
  const apply = (m, p) => [
    m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12],
    m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13],
    m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14],
  ];
  const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
  const cross = (a, b) => [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0],
  ];
  const unit = (v) => {
    const l = Math.hypot(v[0], v[1], v[2]) || 1;
    return [v[0] / l, v[1] / l, v[2] / l];
  };
  const lookAt = (eye, at) => {
    const z = unit(sub(eye, at));
    const x = unit(cross([0, 1, 0], z));
    const y = cross(z, x);
    const d = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    return new Float32Array([
      x[0],
      y[0],
      z[0],
      0,
      x[1],
      y[1],
      z[1],
      0,
      x[2],
      y[2],
      z[2],
      0,
      -d(x, eye),
      -d(y, eye),
      -d(z, eye),
      1,
    ]);
  };
  const perspective = (fov, aspect, near, far) => {
    const f = 1 / Math.tan(fov / 2);
    return new Float32Array([
      f / aspect,
      0,
      0,
      0,
      0,
      f,
      0,
      0,
      0,
      0,
      (far + near) / (near - far),
      -1,
      0,
      0,
      (2 * far * near) / (near - far),
      0,
    ]);
  };
  const seconds = (text) => (parseFloat(text) || 0) * (/ms$/.test(text) ? 0.001 : 1);
  const vertex = `attribute vec3 p; attribute vec3 n; uniform mat4 mvp; uniform mat4 model; varying vec3 vn; varying vec3 vp;
    void main() { vn = mat3(model) * n; vp = (model * vec4(p, 1.0)).xyz; gl_Position = mvp * vec4(p, 1.0); }`;
  const fragment = `precision mediump float; varying vec3 vn; varying vec3 vp; uniform vec3 eye; uniform vec3 ink; uniform float time; uniform float alpha;
    void main() {
      vec3 n = normalize(vn), v = normalize(eye - vp);
      float rim = pow(1.0 - abs(dot(n, v)), 2.0);
      float scan = 0.78 + 0.22 * sin(vp.y * 52.0 - time * 2.6);
      float sweep = smoothstep(0.985, 1.0, sin(vp.y * 2.4 - time * 1.1) * 0.5 + 0.5);
      float a = clamp((0.16 + 0.95 * rim + 0.4 * sweep) * scan * alpha, 0.0, 1.0);
      gl_FragColor = vec4(mix(ink, vec3(1.0), rim * 0.5 + sweep * 0.5) * a, a);
    }`;
  const stages = new Map();
  let warned = false;

  function open(el) {
    const [cw] = (el.getAttribute("data-canvas") || "1280 800").split(" ").map(Number);
    const k = window.innerWidth / cw;
    const box = ["x", "y", "width", "height"].map((a) => Number(el.getAttribute(a)) * k);
    const ratio = window.devicePixelRatio || 1;
    const canvas = document.createElement("canvas");
    const words = document.createElement("div");
    const ink = window.fridayInkColour || "#FFFFFF";
    canvas.width = box[2] * ratio;
    canvas.height = box[3] * ratio;
    for (const node of [canvas, words]) {
      node.style.cssText = `position:absolute;left:${box[0]}px;top:${box[1]}px;width:${box[2]}px;height:${box[3]}px;pointer-events:none`;
      document.body.appendChild(node);
    }
    canvas.style.background =
      "radial-gradient(closest-side at 50% 52%, rgba(5,9,18,.86), rgba(5,9,18,.74) 52%, rgba(5,9,18,.3) 82%, rgba(5,9,18,0) 100%)";
    for (const [width, bottom, strength] of [
      [62, 9, 0.55],
      [44, 11.5, 0.3],
    ]) {
      const ring = document.createElement("div");
      ring.style.cssText = `position:absolute;left:${50 - width / 2}%;bottom:${bottom}%;width:${width}%;height:${width * 0.16}%;border-radius:50%;border:1px solid ${ink};opacity:${strength};box-shadow:0 0 14px ${ink}, inset 0 0 10px ${ink}`;
      words.appendChild(ring);
    }
    const gl = canvas.getContext("webgl", {
      alpha: true,
      premultipliedAlpha: true,
      antialias: true,
    });
    if (!gl) {
      if (!warned) {
        warned = true;
        window.fridayInkLog && window.fridayInkLog("3D is off: the overlay got no WebGL context");
      }
      canvas.remove();
      words.remove();
      return null;
    }
    const program = gl.createProgram();
    for (const [type, source] of [
      [gl.VERTEX_SHADER, vertex],
      [gl.FRAGMENT_SHADER, fragment],
    ]) {
      const s = gl.createShader(type);
      gl.shaderSource(s, source);
      gl.compileShader(s);
      gl.attachShader(program, s);
    }
    gl.linkProgram(program);
    gl.useProgram(program);
    gl.disable(gl.DEPTH_TEST);
    gl.disable(gl.CULL_FACE);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE);
    const u = Object.fromEntries(
      ["eye", "time", "mvp", "model", "ink", "alpha"].map((n) => [
        n,
        gl.getUniformLocation(program, n),
      ]),
    );
    const a = {
      p: gl.getAttribLocation(program, "p"),
      n: gl.getAttribLocation(program, "n"),
    };
    const camera = JSON.parse(el.getAttribute("data-camera") || "{}");
    return {
      el,
      canvas,
      words,
      gl,
      u,
      a,
      box,
      k,
      camera,
      parts: new Map(),
      labels: new Map(),
      motions: [],
      meshes: new Map(),
      born: performance.now() / 1000,
      ink,
    };
  }

  function mesh(stage, part) {
    if (part.kind === "group") return null;
    const key = part.kind + part.recipe;
    if (stage.meshes.has(key)) return stage.meshes.get(key);
    let built = null;
    try {
      built = inkBuild(part.kind, part.recipe);
    } catch (e) {
      if (!warned) {
        warned = true;
        window.fridayInkLog &&
          window.fridayInkLog("3D part " + part.kind + " was not built: " + e.message);
      }
    }
    if (built) {
      const { gl } = stage;
      const buffer = (target, data) => {
        const b = gl.createBuffer();
        gl.bindBuffer(target, b);
        gl.bufferData(target, data, gl.STATIC_DRAW);
        return b;
      };
      built = {
        positions: buffer(gl.ARRAY_BUFFER, built.positions),
        normals: buffer(gl.ARRAY_BUFFER, built.normals),
        indices: buffer(gl.ELEMENT_ARRAY_BUFFER, new Uint32Array(built.indices)),
        count: built.indices.length,
        samples: Array.from(built.samples),
      };
    }
    stage.meshes.set(key, built);
    return built;
  }

  function sync() {
    const root = document.getElementById("stage");
    if (!root) return;
    for (const el of root.getElementsByTagName("scene3d")) {
      if (!stages.has(el.id)) {
        const s = open(el);
        if (s) {
          stages.set(el.id, s);
          s.gl.getExtension("OES_element_index_uint");
        }
      }
    }
    const now = performance.now() / 1000;
    for (const el of root.getElementsByTagName("part3d")) {
      const stage = stages.get(el.getAttribute("data-stage"));
      const part = JSON.parse(el.getAttribute("data-part"));
      if (!stage || stage.parts.has(part.id)) continue;
      stage.parts.set(part.id, {
        part,
        mesh: mesh(stage, part),
        born: now + seconds(el.style.animationDelay),
        grow: seconds(el.style.animationDuration) || 0.3,
      });
      stage.frame = null;
    }
    for (const el of root.getElementsByTagName("label3d")) {
      const stage = stages.get(el.getAttribute("data-stage"));
      const label = JSON.parse(el.getAttribute("data-label"));
      if (!stage || stage.labels.has(label.id)) continue;
      const node = document.createElement("div");
      node.textContent = label.text;
      node.style.cssText = `position:absolute;white-space:nowrap;transform:translate(-50%,-100%);font-family:'Friday Hand',ui-monospace,monospace;font-weight:800;font-size:${Number(el.getAttribute("font-size")) * stage.k}px;color:${stage.ink};text-shadow:0 0 6px rgba(5,9,18,.95), 0 1px 2px rgba(5,9,18,.9), 0 0 14px ${stage.ink}55;opacity:0;transition:opacity .25s`;
      stage.words.appendChild(node);
      stage.labels.set(label.id, {
        label,
        node,
        born: now + seconds(el.style.animationDelay),
      });
    }
    for (const el of root.getElementsByTagName("motion3d")) {
      const stage = stages.get(el.getAttribute("data-stage"));
      if (!stage || el.__seen) continue;
      el.__seen = true;
      stage.motions.push({
        op: JSON.parse(el.getAttribute("data-op")),
        born: now + seconds(el.style.animationDelay),
      });
    }
  }

  function matrix(stage, id, t, full) {
    const entry = stage.parts.get(id);
    if (!entry) return identity();
    const { part } = entry;
    let at = part.at;
    let rotate = part.rotate || [0, 0, 0];
    let size = part.scale == null ? 1 : part.scale;
    let spin = null;
    for (const { op, born } of stage.motions) {
      if (op.target !== id || t < born) continue;
      const u = ((t - born) % (op.period || 4)) / (op.period || 4);
      if (op.kind === "path" && op.points && op.points.length > 1) {
        const pts = op.closed ? op.points.concat([op.points[0]]) : op.points;
        const lengths = pts.slice(1).map((p, i) => Math.hypot(...sub(p, pts[i])));
        const total = lengths.reduce((a, b) => a + b, 0);
        let d = u * total;
        let i = 0;
        while (i < lengths.length - 1 && d > lengths[i]) d -= lengths[i++];
        const f = lengths[i] ? d / lengths[i] : 0;
        at = pts[i].map((v, j) => v + (pts[i + 1][j] - v) * f);
      } else if (op.kind === "spin") {
        const ax = Array.isArray(op.axis)
          ? Math.abs(op.axis[0]) > 0.5
            ? 0
            : Math.abs(op.axis[2]) > 0.5
              ? 2
              : 1
          : op.axis === "x"
            ? 0
            : op.axis === "z"
              ? 2
              : 1;
        spin = [ax, u * 360];
      } else if (op.kind === "bob") {
        at = [at[0], at[1] + (op.amount || 0.1) * Math.sin(u * 2 * Math.PI), at[2]];
      } else if (op.kind === "pulse") {
        size = (Array.isArray(size) ? size : [size, size, size]).map(
          (v) => v * (1 + (op.amount || 0.1) * Math.sin(u * 2 * Math.PI)),
        );
      }
    }
    const grown = full ? 1 : Math.min(1, Math.max(0, (t - entry.born) / entry.grow));
    const eased = 1 - Math.pow(1 - grown, 3);
    let m = mul(mul(mul(translate(at), turn(0, rotate[0])), turn(1, rotate[1])), turn(2, rotate[2]));
    if (spin) m = mul(m, turn(spin[0], spin[1]));
    m = mul(m, mul(scale(size), scale(eased)));
    return part.parent ? mul(matrix(stage, part.parent, t, true), m) : m;
  }

  function frame(stage) {
    if (stage.frame) return stage.frame;
    const points = [];
    for (const [id, entry] of stage.parts) {
      if (!entry.mesh) continue;
      const m = matrix(stage, id, entry.born + 100, true);
      const s = entry.mesh.samples;
      for (let i = 0; i < s.length; i += 3) points.push(apply(m, [s[i], s[i + 1], s[i + 2]]));
    }
    if (!points.length) return { centre: [0, 0, 0], radius: 1, rise: 1 };
    const lo = [0, 1, 2].map((i) => Math.min(...points.map((p) => p[i])));
    const hi = [0, 1, 2].map((i) => Math.max(...points.map((p) => p[i])));
    const centre = lo.map((v, i) => (v + hi[i]) / 2);
    return (stage.frame = {
      centre,
      radius:
        Math.max(...points.map((p) => Math.hypot(p[0] - centre[0], p[2] - centre[2]))) || 1,
      rise: (hi[1] - lo[1]) / 2 + 0.25,
    });
  }

  function draw(stage, t) {
    const { gl, u, a, canvas, camera } = stage;
    const goal = frame(stage);
    const seen =
      stage.seen ||
      (stage.seen = {
        centre: goal.centre.slice(),
        radius: goal.radius,
        rise: goal.rise,
      });
    seen.centre = seen.centre.map((v, i) => v + (goal.centre[i] - v) * 0.08);
    seen.radius += (goal.radius - seen.radius) * 0.08;
    seen.rise += (goal.rise - seen.rise) * 0.08;
    const { centre, radius, rise } = seen;
    const fov = ((camera.fov || 35) * Math.PI) / 180;
    const aspect = canvas.width / canvas.height;
    const tilt = ((camera.tilt == null ? 15 : camera.tilt) * Math.PI) / 180;
    const wide = 2 * Math.atan(Math.tan(fov / 2) * aspect);
    const distance =
      Math.max(
        radius / Math.tan(wide / 2),
        rise / Math.tan(fov / 2) + radius * Math.sin(Math.abs(tilt)),
      ) * 1.22;
    const angle = -0.3 + 0.6 * Math.sin((t - stage.born) * (camera.spin || 0.7) * 0.5);
    const eye = [
      centre[0] + distance * Math.cos(tilt) * Math.sin(angle),
      centre[1] + distance * Math.sin(tilt),
      centre[2] + distance * Math.cos(tilt) * Math.cos(angle),
    ];
    const view = lookAt(eye, centre);
    const both = mul(perspective(fov, aspect, distance * 0.05, distance * 4), view);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.uniform3fv(u.eye, eye);
    gl.uniform1f(u.time, t - stage.born);
    const ink = hex(stage.ink) || [1, 1, 1];
    for (const [id, entry] of stage.parts) {
      if (!entry.mesh || t < entry.born) continue;
      const m = matrix(stage, id, t, false);
      const material = entry.part.material || {};
      const own = hex(material.color) || hex(material.tint);
      const grown = Math.min(1, (t - entry.born) / 0.6);
      const flicker =
        grown < 1 ? 0.55 + 0.45 * Math.sin(t * 70) * (1 - grown) + 0.45 * grown : 1;
      gl.uniformMatrix4fv(u.mvp, false, mul(both, m));
      gl.uniformMatrix4fv(u.model, false, m);
      gl.uniform3fv(u.ink, own ? own.map((v, i) => v * 0.6 + ink[i] * 0.4) : ink);
      gl.uniform1f(
        u.alpha,
        flicker *
          (material.mat === "glow" || material.emissive
            ? 1.5
            : material.mat === "glass" || material.mat === "water"
              ? 0.6
              : 1),
      );
      for (const [loc, buffer] of [
        [a.p, entry.mesh.positions],
        [a.n, entry.mesh.normals],
      ]) {
        gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
        gl.enableVertexAttribArray(loc);
        gl.vertexAttribPointer(loc, 3, gl.FLOAT, false, 0, 0);
      }
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, entry.mesh.indices);
      gl.drawElements(gl.TRIANGLES, entry.mesh.count, gl.UNSIGNED_INT, 0);
    }
    const placed = [];
    for (const { label, node, born } of stage.labels.values()) {
      const entry = stage.parts.get(label.follow);
      let point = label.point;
      if (entry && entry.mesh) {
        const m = matrix(stage, label.follow, t, true);
        const s = entry.mesh.samples;
        let top = -1e9;
        for (let i = 1; i < s.length; i += 3) top = Math.max(top, s[i]);
        point = apply(m, [0, top + 0.06, 0]);
      }
      if (!point || t < born) continue;
      const x = both[0] * point[0] + both[4] * point[1] + both[8] * point[2] + both[12];
      const y = both[1] * point[0] + both[5] * point[1] + both[9] * point[2] + both[13];
      const w = both[3] * point[0] + both[7] * point[1] + both[11] * point[2] + both[15];
      const left = ((x / w) * 0.5 + 0.5) * stage.box[2];
      const line = parseFloat(node.style.fontSize) * 1.15;
      let top = (0.5 - (y / w) * 0.5) * stage.box[3];
      while (
        placed.some(
          (q) =>
            Math.abs(q[0] - left) < (q[2] + node.offsetWidth) / 2 + 6 &&
            Math.abs(q[1] - top) < line,
        )
      ) {
        top -= line;
      }
      placed.push([left, top, node.offsetWidth]);
      node.style.left = left + "px";
      node.style.top = top + "px";
      node.style.opacity = 1;
    }
  }

  function tick() {
    if (stages.size) {
      const t = performance.now() / 1000;
      for (const stage of stages.values()) draw(stage, t);
    }
    if (document.hidden) setTimeout(tick, 100);
    else requestAnimationFrame(tick);
  }

  window.fridayStage = {
    attach() {
      const el = document.getElementById("stage");
      if (!el || el.__stageObserved) return;
      el.__stageObserved = true;
      new MutationObserver(sync).observe(el, { childList: true, subtree: true });
    },
    clear() {
      for (const s of stages.values()) {
        s.canvas.remove();
        s.words.remove();
      }
      stages.clear();
    },
  };
  tick();
})();

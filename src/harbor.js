import * as T from 'three'
import {
  pi,
  paint,
  glow,
  black,
  iron,
  chrome,
  brass,
  yellow,
  red,
  ivory,
  group,
  mesh,
  box,
  ball,
  bar,
  ring,
  batch,
  cyl,
  rope,
  canvasMap,
  flare,
} from './geometry.js'
import { random } from './simulation.js'

function pier(scene, rand) {
  const dock = group(scene)
  const map = canvasMap(768, 256, (ctx, w, h) => {
    ctx.fillStyle = '#80614b'
    ctx.fillRect(0, 0, w, h)
    for (let i = 0; i < 2700; i++) {
      const y = rand() * h,
        x = rand() * w
      ctx.fillStyle = rand() < 0.48 ? 'rgba(26,13,9,.18)' : 'rgba(220,215,190,.12)'
      ctx.fillRect(x, y, rand() * 310, rand() * 2.4)
    }
    for (const y of [0, 252]) {
      ctx.fillStyle = '#44362e'
      ctx.fillRect(0, y, w, 4)
    }
  })
  const wood = paint(0x928c80, 0.53, 0.12, { map })
  const post = paint(0x604737, 0.81)
  const twine = paint(0x957256, 0.91)
  for (let k = 0; k < 22; k++) {
    const z = k * 0.41 + 0.35
    box(dock, wood, 0, 0.74 + rand() * 0.015, z, 6.9, 0.23, 0.396)
    for (const s of [-1, 1]) cyl(dock, iron, s * 3.1, 0.867, z, 0.027, 0.015)
  }
  for (const x of [-3.22, 3.22]) {
    for (const z of [0.52, 3.15, 6.45, 8.8]) {
      cyl(dock, post, x, 0.56, z, 0.176, 2.74, 0.15, 9)
      cyl(dock, iron, x, 1.86, z, 0.17, 0.2)
      cyl(dock, black, x, 1.32, z, 0.184, 0.116)
      for (let i = 0; i < 4; i++)
        ring(dock, twine, x, 1.46 + i * 0.047, z, 0.176, 0.032).rotation.x = pi / 2
    }
    for (const z of [0.52, 3.15, 6.45]) {
      const d = z === 0.52 ? 2.63 : z === 3.15 ? 3.3 : 2.35
      rope(
        dock,
        twine,
        [
          [x, 1.55, z],
          [x, 1.13, z + d * 0.5],
          [x, 1.55, z + d],
        ],
        0.039,
      )
    }
  }
  for (const x of [-2, 2]) {
    cyl(dock, iron, x, 0.93, 0.48, 0.18, 0.155)
    cyl(dock, black, x, 1.14, 0.48, 0.11, 0.34)
    cyl(dock, iron, x, 1.3, 0.48, 0.18, 0.067)
  }
  for (let i = 0; i < 6; i++)
    ring(dock, twine, -2.59, 0.9 + i * 0.045, 1.34, 0.33 + rand() * 0.03, 0.035).rotation.x = pi / 2
  batch(dock)
  dock.userData.skipMirror = true
}

function island(scene, rand) {
  const island = group(scene, -46, 0, -64)
  const stones = [0x23323b, 0x485454, 0x303b3c, 0x444846].map((c) => paint(c, 0.95))
  const green = paint(0x1a3631, 0.91)
  for (let i = 0; i < 110; i++) {
    const x = (rand() - 0.5) * 41,
      z = (rand() - 0.5) * 19
    const h = Math.max(0.55, 8.2 - Math.abs(x) * 0.33 - Math.abs(z) * 0.28)
    const b = mesh(island, new T.DodecahedronGeometry(1, 0), stones[i % 4], x, h * 0.24, z)
    b.scale.set(1 + rand() * 4, h * (0.4 + 0.45 * rand()), 2 + rand() * 5)
    b.rotation.set(rand() * 0.38, rand() * pi, 0.5 - rand())
    if (i % 2 === 0 && z < 0) {
      const y = h * 0.69
      const scale = 0.7 + rand() * 1.95
      for (let j = 0; j < 3; j++)
        cyl(island, green, x, y + scale * j * 0.89, z, (1.1 - 0.22 * j) * scale, 2.7 * scale, 0, 7)
    }
  }
  const house = group(island, 0, 7.1, 0)
  for (let j = 0; j < 5; j++)
    cyl(
      house,
      j % 2 ? red : ivory,
      0,
      1.62 + 3.24 * j,
      0,
      2.34 - j * 0.21,
      3.24,
      2.34 - (j + 1) * 0.21,
      32,
    )
  for (let j = 0; j < 4; j++) box(house, black, 0.18, 2.5 + 3.24 * j, 2.22 - j * 0.21, 0.52, 1.06, 0.19)
  cyl(house, black, 0, 16.2, 0, 1.36, 0.86, 2.1)
  cyl(house, iron, 0, 16.76, 0, 2.3, 0.24)
  cyl(house, glow(0xffedab), 0, 18, 0, 1.19, 2.4)
  for (let j = 0; j < 12; j++) {
    const x = Math.cos((pi * j) / 6),
      z = Math.sin((pi * j) / 6)
    cyl(house, black, 1.22 * x, 18, 1.22 * z, 0.069, 2.4)
    cyl(house, black, 2.14 * x, 17.39, 2.14 * z, 0.042, 1.21)
  }
  ring(house, iron, 0, 17.96, 0, 2.16, 0.056).rotation.x = pi / 2
  cyl(house, red, 0, 19.78, 0, 1.67, 1.33, 0.27)
  cyl(house, black, 0, 20.96, 0, 0.085, 1.6)
  flare(house, 0xffb63d, 1.36, 18, 1.89, 9)
  box(island, ivory, -5.64, 7.32, 0, 6.3, 3.1, 4.4)
  for (const s of [-1, 1])
    box(island, red, -5.64, 9.31, s * 1.21, 6.94, 0.32, 2.98).rotation.x = s * 0.48
  batch(island)
  // Layered headlands with a receding tree line.
  for (let j = 0; j < 3; j++) {
    const pts = [],
      idx = []
    const n = 2400
    const ridge = (t) => Math.abs(Math.sin(t))
    for (let i = 0; i <= n; i++) {
      const a = (2 * pi * i) / n
      const radius = 90 + 22 * j + 2.5 * Math.sin(8 * a)
      const r = a + j * 0.67
      const cut = 1 - 0.9 * Math.exp(-Math.pow((a - 0.49) * 3.8, 2))
      const h =
        (3 +
          6 * j +
          5 * ridge(10 * r) +
          2.6 * ridge(19 * r) +
          1.35 * ridge(37 * r) +
          0.8 * ridge(83 * r) +
          0.5 * ridge(153 * r) +
          rand() * 1.2) *
        cut
      for (const y of [-5, h]) pts.push(radius * Math.sin(a), y, -radius * Math.cos(a))
      const k = i * 2
      if (i) idx.push(k - 2, k - 1, k, k - 1, k, k + 1)
    }
    const geo = new T.BufferGeometry()
    geo.setAttribute('position', new T.Float32BufferAttribute(pts, 3))
    geo.setIndex(idx)
    const m = mesh(
      scene,
      geo,
      new T.MeshBasicMaterial({ color: [0x243e47, 0x415864, 0x8b8f91][j], side: T.DoubleSide }),
    )
    m.castShadow = false
  }
}

function birds(scene, rand) {
  const list = []
  for (let j = 0; j < 13; j++) {
    const g = group(scene)
    const x = (rand() - 0.54) * 53,
      y = 6 + rand() * 9,
      z = -18 - rand() * 24
    const parts = []
    for (const s of [-1, 1]) {
      const wing = group(g)
      bar(wing, ivory, [0, 0, 0], [s * 0.44, 0.19, 0.08], 0.082, 0.05, 5)
      bar(wing, black, [s * 0.44, 0.19, 0.08], [s * 0.88, -0.036, 0.25], 0.057, 0.002, 5)
      parts.push(wing)
    }
    ball(g, ivory, 0, 0, 0, 0.083, 0.089, 0.26)
    bar(g, yellow, [0, 0, -0.25], [0, -0.036, -0.35], 0.028, 0.004)
    g.rotation.y = rand() * 4
    list.push({ g, parts, x, y, z, t: 0 })
  }
  return (dt, beam) => {
    list.forEach((b, i) => {
      const p = b.g.position
      if (!dt) b.t = 0
      else b.t += dt * beam.rate(p.x, p.y, p.z)
      p.set(b.x + 4 * Math.sin(b.t), b.y + 0.5 * Math.sin(b.t * 3), b.z + 3 * Math.sin(b.t * 1.3))
      b.parts[0].rotation.z = 0.58 * Math.sin(i + b.t * 8)
      b.parts[1].rotation.z = -b.parts[0].rotation.z
    })
  }
}

export function buildHarbor(scene) {
  const rand = random(181)
  pier(scene, rand)
  island(scene, rand)
  const buoys = []
  for (const [x, z] of [
    [-11, -8],
    [11, -8],
    [13, -17],
    [23, -7],
    [32, 1],
    [-21, -15],
    [-15, -2],
  ]) {
    const b = group(scene, x, 0, z)
    b.rotation.z = rand() * 0.5 - 0.25
    cyl(b, red, 0, 0.24, 0, 0.5, 0.57, 0.43)
    cyl(b, ivory, 0, 0.63, 0, 0.42, 0.23, 0.36)
    cyl(b, red, 0, 0.89, 0, 0.36, 0.33, 0.1)
    cyl(b, iron, 0, 1.26, 0, 0.056, 0.64)
    ball(b, glow(0xff3f10), 0, 1.59, 0, 0.089)
    flare(b, 0xff5410, 0, 1.59, 0, 1)
    batch(b)
    buoys.push({ b, x, z, tilt: b.rotation.z, time: 0 })
  }
  const flock = birds(scene, rand)
  return (dt, beam) => {
    flock(dt, beam)
    for (const buoy of buoys) {
      const { b, x, z, tilt } = buoy
      buoy.time = dt ? buoy.time + dt * beam.rate(x, 0.66, z) : 0
      b.position.y = 0.13 * Math.sin(1.83 * z + 0.51 * x - buoy.time * 2)
      b.rotation.z = tilt + 0.15 * Math.sin(buoy.time * 2)
    }
  }
}

export function buildTorch(camera) {
  const mount = group(camera),
    torch = group(mount)
  const rubber = paint(0x10171b, 0.71, 0.08),
    alloy = paint(0x303a42, 0.32, 0.77)
  // The hand light points down local -Z.
  const barrel = (mat, z, r, length, end = r) =>
    bar(torch, mat, [0, 0, z], [0, 0, z - length], r, end, 48)
  barrel(rubber, 0.13, 0.062, 0.39)
  barrel(brass, -0.08, 0.066, 0.064)
  barrel(alloy, -0.118, 0.071, 0.093, 0.092)
  barrel(black, -0.204, 0.093, 0.12)
  barrel(yellow, -0.266, 0.097, 0.039)
  barrel(alloy, -0.31, 0.1, 0.032)
  for (let k = 0; k < 6; k++) barrel(iron, -0.16 - k * 0.015, 0.091 + k * 0.001, 0.007)
  for (let k = 0; k < 26; k++) {
    const a = (k * Math.PI) / 13
    box(
      torch,
      alloy,
      Math.cos(a) * 0.093,
      Math.sin(a) * 0.093,
      -0.262,
      0.009,
      0.014,
      0.098,
      0.003,
    ).rotation.z = a
  }
  barrel(black, -0.34, 0.104, 0.019)
  barrel(chrome, -0.359, 0.099, 0.009)
  for (let k = 0; k < 10; k++) barrel(alloy, 0.12 - k * 0.021, 0.064, 0.008)
  box(torch, black, 0, 0.066, -0.094, 0.055, 0.024, 0.087, 0.008)
  const diode = glow(0x56e1e2)
  for (let k = 0; k < 3; k++) box(torch, diode, 0, 0.079, -0.073 - 0.017 * k, 0.023, 0.002, 0.008)
  // Folded glove, knuckles and canvas cuff.
  const glove = group(torch)
  ball(glove, rubber, 0.035, -0.041, 0.062, 0.104, 0.102, 0.175)
  for (let i = 0; i < 4; i++) {
    const z = -0.037 + i * 0.055
    ball(glove, black, 0.065, 0.012, z, 0.062, 0.068, 0.037)
    ball(glove, rubber, 0.069, 0.043, z, 0.047, 0.041, 0.032)
  }
  ball(glove, rubber, -0.048, 0.027, 0.033, 0.046, 0.058, 0.096).rotation.x = -0.32
  ball(glove, alloy, -0.06, 0.057, -0.004, 0.036, 0.03, 0.054).rotation.x = -0.27
  barrel(iron, 0.236, 0.135, 0.07)
  barrel(yellow, 0.191, 0.138, 0.02)
  batch(torch)
  const bulb = flare(torch, 0xffecba, 0, 0.032, -0.39, 0.31, 0.63)
  const shaft = new T.Mesh(
    new T.PlaneGeometry(2, 2),
    new T.ShaderMaterial({
      uniforms: { source: { value: new T.Vector2() }, aspect: { value: 1 }, width: { value: 0.2 } },
      transparent: true,
      depthWrite: false,
      depthTest: false,
      blending: T.AdditiveBlending,
      vertexShader: `varying vec2 screen;
      void main(){screen=position.xy;gl_Position=vec4(position.xy,0.,1.);}`,
      fragmentShader: `varying vec2 screen;
      uniform vec2 source;
      uniform float aspect,width;
      void main(){
        vec2 uv=screen*vec2(aspect,1.);
        vec2 start=source*vec2(aspect,1.);
        float t=clamp(dot(uv,start)/dot(start,start),0.,1.);
        float r=mix(width,.092,t);
        float d=length(uv-t*start)/r;
        float fan=exp(-d*d*2.3)*(.09+.27*t);
        fan+=.034*(1.-smoothstep(.56,1.,d));
        float halo=exp(-dot(uv,uv)/(width*width)*1.63);
        float rim=.13*exp(-length(uv-start)*9.);
        gl_FragColor=vec4(vec3(1.,.87,.57),fan+.074*halo+rim);
      }`,
    }),
  )
  camera.add(shaft)
  shaft.frustumCulled = false
  shaft.renderOrder = 5
  const screenPoint = new T.Vector3()
  const flash = new T.PointLight(0xffcd74, 0.043, 0.48)
  torch.add(flash)
  flash.position.set(-0.11, 0.16, -0.27)
  return (aspect, lit, sway, angle) => {
    const x = Math.min(0.4, 0.231 * aspect)
    mount.position.set(x + 0.005 * sway, -0.265 - Math.max(0, 1 - aspect) * 0.31, -0.473)
    torch.scale.setScalar(0.79)
    torch.rotation.set(0.25 + 0.012 * sway, 0.44, -0.16, 'YXZ')
    bulb.visible = lit
    shaft.visible = lit
    if (lit) {
      bulb.getWorldPosition(screenPoint)
      screenPoint.project(camera)
      shaft.material.uniforms.source.value.set(screenPoint.x, screenPoint.y)
      shaft.material.uniforms.aspect.value = aspect
      shaft.material.uniforms.width.value = Math.tan(angle) / Math.tan((camera.fov * pi) / 360)
    }
    diode.color.set(lit ? 0xffde75 : 0x83ddd7)
  }
}

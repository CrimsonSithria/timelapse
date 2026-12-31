import * as T from 'three'
import {
  pi,
  paint,
  glow,
  black,
  iron,
  chrome,
  yellow,
  red,
  ivory,
  group,
  mesh,
  box,
  ball,
  bar,
  ring,
  face,
  batch,
  label,
  flare,
} from './geometry.js'

// Loft a longitudinal profile. Each station specifies x, centre height and two radii.
function loft(parent, mat, sections, z = 0, a = 0, b = 2 * pi, n = 40) {
  const points = [],
    idx = []
  sections.forEach(([x, y, h, w], i) => {
    for (let j = 0; j <= n; j++) {
      const t = a + ((b - a) * j) / n
      points.push(x, y + h * Math.sin(t), z + w * Math.cos(t))
      if (i && j) {
        const k = i * (n + 1) + j
        idx.push(k - n - 2, k - 1, k, k - n - 2, k, k - n - 1)
      }
    }
  })
  const g = new T.BufferGeometry()
  g.setAttribute('position', new T.Float32BufferAttribute(points, 3))
  g.setIndex(idx)
  g.computeVertexNormals()
  return mesh(parent, g, mat)
}

const orange = paint(0xff4d0b, 0.32, 0.23)
const stripe = paint(0x162c36, 0.39, 0.38)
const glass = paint(0x193747, 0.12, 0.68, { side: T.DoubleSide, envMapIntensity: 2.4 })
const blade = paint(0x19232a, 0.38, 0.38, { side: T.DoubleSide })
function aerofoil(p, mat, x, y, z, chord, thick, span) {
  const part = group(p, x, y, z)
  const pts = []
  for (let i = 0; i < 48; i++) {
    const t = (i / 48) * 2 * pi
    pts.push(
      new T.Vector2(Math.cos(t) * chord * 0.5, Math.sin(t) * thick * 0.45 * (1 + 0.52 * Math.cos(t))),
    )
  }
  const g = new T.ExtrudeGeometry(new T.Shape(pts), { depth: span, bevelEnabled: false })
  mesh(part, g, mat, 0, 0, -span * 0.5)
  return part
}

export function buildPlane(scene) {
  const plane = group(scene),
    body = group(plane)
  const fuse = [
    [-4.8, 0.34, 0.01, 0.01],
    [-4.62, 0.33, 0.2, 0.13],
    [-3.85, 0.3, 0.275, 0.23],
    [-1.46, 0.11, 0.62, 0.63],
    [-0.89, 0.04, 0.75, 0.77],
    [1.38, 0, 0.78, 0.8],
    [1.97, 0, 0.69, 0.72],
    [2.33, 0, 0.66, 0.66],
    [2.37, 0, 0.01, 0.01],
  ]
  loft(body, orange, fuse)
  const band = fuse.slice(1, -1).map(([x, y, h, w]) => [x, y, h + 0.012, w + 0.012])
  for (const side of [-1, 1]) {
    const a = side === 1 ? 0 : pi
    loft(body, ivory, band, 0, a - 0.21, a + 0.24, 10)
    loft(body, stripe, band, 0, a - 0.32, a - 0.23, 4)
    loft(body, stripe, band, 0, a + 0.26, a + 0.32, 4)
  }
  loft(body, stripe, [
    [2.12, 0, 0.698, 0.708],
    [2.28, 0, 0.683, 0.69],
  ])
  loft(body, orange, [
    [2.28, 0, 0.694, 0.698],
    [2.83, 0, 0.702, 0.704],
    [2.97, 0, 0.64, 0.64],
    [3, 0, 0.55, 0.55],
  ])
  loft(body, black, [
    [2.97, 0, 0.549, 0.55],
    [2.97, 0, 0.01, 0.01],
  ])
  for (let j = 0; j < 14; j++) {
    const a = (j * pi) / 7
    bar(
      body,
      iron,
      [3, Math.cos(a) * 0.23, Math.sin(a) * 0.23],
      [3, Math.cos(a) * 0.5, Math.sin(a) * 0.5],
      0.056,
    )
  }
  for (const x of [2.26, 2.89])
    ring(body, chrome, x, 0, 0, x === 2.26 ? 0.703 : 0.675, 0.022).rotation.y = pi / 2
  // Canopy with individual metal window frames, cabin sill and door seams.
  box(body, orange, 0.06, 0.48, 0, 2.18, 0.49, 1.34, 0.16)
  box(body, black, 0.01, 0.96, 0, 2.05, 0.52, 1.17, 0.13)
  for (const s of [-1, 1]) {
    for (const [l, r, t, u] of [
      [-1.05, -0.29, -0.87, -0.29],
      [-0.23, 0.55, -0.23, 0.55],
      [0.61, 1.57, 0.61, 1.02],
    ]) {
      const pts = [
        [l, 0.42, s * 0.785],
        [r, 0.42, s * 0.785],
        [u, 1.29, s * 0.593],
        [t, 1.29, s * 0.593],
      ]
      face(body, glass, pts)
      pts.forEach((v, i) => bar(body, stripe, v, pts[(i + 1) % 4], 0.041))
    }
    const front = [
      [1.58, 0.42, s * 0.786],
      [1.88, 0.42, 0],
      [1.18, 1.29, 0],
      [1.02, 1.29, 0.598 * s],
    ]
    face(body, glass, front)
    front.forEach((pt, i) => bar(body, orange, pt, front[(i + 1) % 4], 0.035))
    box(body, iron, -0.02, 0.02, s * 0.835, 0.25, 0.05, 0.04, 0.01)
    bar(body, black, [-0.27, 0.4, s * 0.78], [-0.27, -0.39, s * 0.72], 0.012)
    for (let i = 0; i < 5; i++)
      box(body, black, 1.65 + i * 0.09, -0.17, s * (0.76 - i * 0.012), 0.048, 0.2, 0.025).rotation.z =
        -0.17
    bar(body, iron, [1.96, -0.45, s * 0.48], [1.6, -0.76, s * 0.72], 0.112)
    label(body, 'SAR', 0.8, 0.03, 0.82 * s, 1.6, 0.33, '#142632').rotation.y = s === 1 ? 0 : pi
    // Floats, keels, connecting spars and struts.
    const fz = s * 1.35
    const float = [
      [-2.7, -1.48, 0.05, 0.035],
      [-2.3, -1.57, 0.14, 0.18],
      [-0.5, -1.69, 0.27, 0.32],
      [1.68, -1.69, 0.316, 0.33],
      [2.47, -1.59, 0.24, 0.24],
      [2.98, -1.37, 0.035, 0.045],
    ]
    loft(body, ivory, float, fz)
    loft(
      body,
      stripe,
      float.map(([x, y, h, w]) => [x, y, h + 0.01, w + 0.01]),
      fz,
      pi,
      2 * pi,
      20,
    )
    loft(
      body,
      orange,
      float.map(([x, y, h, w]) => [x, y, h + 0.016, w + 0.016]),
      fz,
      -0.1,
      0.36,
      6,
    )
    for (const x of [-0.99, 1.32]) {
      bar(body, iron, [x, -0.38, s * 0.56], [x - 0.13, -1.61, fz], 0.07)
      bar(body, ivory, [x, -1.58, 0], [x, -1.58, fz], 0.05)
      bar(body, chrome, [x, -0.6, 0], [x - 0.13, -1.61, fz], 0.023)
    }
    bar(body, iron, [-1, -0.39, s * 0.55], [1.26, -1.59, fz], 0.04)
    bar(body, stripe, [-0.6, -0.29, s * 0.66], [0.12, 1.27, s * 4.34], 0.046)
    bar(body, ivory, [1.03, -0.32, s * 0.71], [0.92, 1.27, s * 4.34], 0.062)
    // Wing panels, flap hinges, high-visibility recognition bands.
    let edge = 0
    for (const [len, m] of [
      [4.58, orange],
      [0.49, ivory],
      [0.22, stripe],
      [0.47, ivory],
      [0.81, orange],
      [0.15, stripe],
    ]) {
      aerofoil(body, m, 0.22, 1.39, s * (edge + len * 0.5), 2.09, 0.27, len)
      edge += len
    }
    ball(body, orange, 0.22, 1.39, s * edge, 1.04, 0.12, 0.19)
    bar(body, stripe, [-0.73, 1.396, s * 1.43], [-0.73, 1.396, s * 6.54], 0.04)
    for (let i = 0; i < 4; i++) box(body, iron, -0.6, 1.303, s * (2.1 + i * 1.26), 0.29, 0.068, 0.047)
    const light = s === 1 ? 0xff310c : 0x40ffb4
    ball(body, glow(light), 0.69, 1.42, s * 6.86, 0.07)
    flare(body, light, 0.72, 1.45, s * 6.94, 0.92)
    ball(body, glow(0xfff7cf), 1.247, 1.39, s * 2.64, 0.095)
    flare(body, 0xffce87, 1.31, 1.39, s * 2.64, 1.44)
    aerofoil(body, orange, -3.94, 0.5, s * 1.05, 1.19, 0.14, 2.1)
    aerofoil(body, ivory, -3.94, 0.5, s * 2.21, 1.19, 0.14, 0.22)
  }
  const fin = new T.Shape(
    [
      [-4.62, 0.4],
      [-4.94, 2.19],
      [-4.82, 2.35],
      [-4.12, 2.33],
      [-3.19, 0.36],
    ].map(([x, y]) => new T.Vector2(x, y)),
  )
  mesh(
    body,
    new T.ExtrudeGeometry(fin, {
      depth: 0.12,
      bevelThickness: 0.045,
      bevelSize: 0.045,
      bevelSegments: 2,
    }),
    orange,
    0,
    0,
    -0.06,
  )
  box(body, ivory, -4.35, 1.85, 0, 1.11, 0.23, 0.23)
  label(body, '07', -4.19, 1.24, 0.129, 0.95, 0.61)
  bar(body, black, [-1.43, 0.68, 0], [-1.64, 1.46, 0], 0.03, 0.011)
  bar(body, black, [-1.64, 1.46, 0], [-4.66, 2.34, 0], 0.009)
  ball(body, glow(0xff350a), -4.67, 2.41, 0, 0.064)
  flare(body, 0xff3912, -4.67, 2.41, 0, 0.87)
  const prop = group(plane, 3.19, 0, 0)
  for (let i = 0; i < 3; i++) {
    const b = group(prop)
    b.rotation.x = (i * 2 * pi) / 3 + 0.14
    face(b, blade, [
      [0, 0.11, -0.08],
      [0, 0.98, -0.156],
      [0, 1.55, -0.08],
      [0.024, 1.53, 0.102],
      [0.025, 0.85, 0.13],
      [0.01, 0.12, 0.063],
    ])
    box(b, yellow, 0.01, 1.545, 0, 0.053, 0.15, 0.184, 0.022)
    box(b, ivory, 0.01, 1.4, 0, 0.054, 0.06, 0.19)
  }
  ball(prop, chrome, 0, 0, 0, 0.44, 0.238, 0.238)
  batch(prop)
  batch(body)
  return (p) => {
    plane.position.set(p.x, p.y, p.z)
    plane.rotation.set(p.roll, p.yaw, p.pitch, 'YZX')
    prop.rotation.x = p.time * 37
  }
}

export function buildLoad(scene, x, z) {
  const base = group(scene, x, 0, z),
    cage = group(base)
  const signal = paint(0xffb626, 0.45, 0.46)
  const side = paint(0xa63b10, 0.67, 0.34)
  box(cage, side, 0, 0, 0, 3.1, 2.2, 3, 0.04)
  for (const s of [-1, 1]) {
    for (let i = -6; i <= 6; i++) {
      box(cage, orange, i * 0.223, 0, s * 1.505, 0.117, 2.06, 0.093)
      box(cage, orange, s * 1.56, 0, i * 0.223, 0.093, 2.06, 0.117)
    }
    for (const t of [-1, 1]) {
      box(cage, stripe, 1.54 * s, 0, 1.48 * t, 0.14, 2.3, 0.14)
      bar(cage, black, [s * 1.5, 1.1, t * 1.46], [0, 2.46, 0], 0.028)
    }
    box(cage, signal, 0, 1.06 * s, 0, 3.25, 0.23, 3.15)
    for (let i = -5; i <= 5; i++) {
      box(cage, black, i * 0.28, 1.06 * s, 1.58, 0.15, 0.242, 0.022).rotation.z = -0.45
      box(cage, black, -1.626, 1.06 * s, i * 0.28, 0.023, 0.242, 0.15).rotation.x = 0.45
    }
  }
  box(cage, signal, 0, 0, 1.56, 1.15, 1.1, 0.075)
  for (const s of [-1, 1])
    box(cage, stripe, 0.18 * s, 0.04, 1.62, 0.53, 0.145, 0.06).rotation.z = -s * 0.65
  cylHook(cage)
  batch(cage)
  const cable = bar(base, black, [0, 0, 0], [0, 1, 0], 0.036)
  // The operator can freeze the hoist anywhere within its travel.
  const crane = group(base)
  for (const dx of [-0.6, 0.6]) {
    for (const dz of [-0.6, 0.6]) {
      bar(crane, yellow, [dx * 1.5, -1, dz * 1.5 - 8], [dx, 16, dz - 8], 0.112)
      bar(crane, iron, [dx, 16, dz - 8], [0, 14, 1], 0.062)
    }
    for (let j = 0; j < 15; j++) {
      const a = (j % 2 ? -1 : 1) * 0.69
      bar(crane, yellow, [dx, j, a - 8], [dx, j + 1, -a - 8], 0.065)
      bar(crane, yellow, [a, j, dx - 8], [-a, j + 1, dx - 8], 0.065)
    }
  }
  box(crane, iron, 0, 13.9, -4.8, 1.22, 0.51, 13.2)
  box(crane, orange, 0, 12.65, -7.7, 2.3, 2, 2.32)
  box(crane, glass, 0, 12.93, -7.7, 2.35, 0.84, 2.35)
  box(crane, black, 0, 0.19, -8, 3.46, 1.3, 3.46)
  batch(crane)
  base.visible = false
  return (load) => {
    base.visible = !!load
    if (!load) return
    cage.position.y = load.y
    cable.scale.y = 14 - load.y - 2.4
    cable.position.y = 14 - cable.scale.y * 0.5
  }
}
function cylHook(p) {
  box(p, iron, 0, 2.57, 0, 0.53, 0.62, 0.32, 0.08)
  ring(p, yellow, 0, 2.46, 0.18, 0.183, 0.06)
}

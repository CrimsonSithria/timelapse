import * as T from 'three'
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js'
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js'

export const v = (x = 0, y = 0, z = 0) => new T.Vector3(x, y, z)
export const pi = Math.PI
export const paint = (color, roughness = 0.54, metalness = 0.13, opts = {}) =>
  new T.MeshStandardMaterial({ color, roughness, metalness, ...opts })
export const glow = (color) => new T.MeshBasicMaterial({ color })
export const black = paint(0x141e23, 0.41, 0.57)
export const iron = paint(0x43525a, 0.34, 0.76)
export const chrome = paint(0xb4bfba, 0.24, 0.78)
export const brass = paint(0xde8821, 0.35, 0.65)
export const yellow = paint(0xffae18, 0.38, 0.35)
export const red = paint(0xe52c09, 0.32, 0.26)
export const ivory = paint(0xfff2cd, 0.42, 0.26)
export function place(parent, obj, x = 0, y = 0, z = 0) {
  obj.position.set(x, y, z)
  parent.add(obj)
  return obj
}
export const group = (p, ...xyz) => place(p, new T.Group(), ...xyz)
export function mesh(p, geo, mat, ...xyz) {
  const m = new T.Mesh(geo, mat)
  m.receiveShadow = m.castShadow = !mat.transparent && !mat.isMeshBasicMaterial
  return place(p, m, ...xyz)
}
export function box(p, m, x, y, z, w, h, d, r = 0) {
  return mesh(p, r ? new RoundedBoxGeometry(w, h, d, 2, r) : new T.BoxGeometry(w, h, d), m, x, y, z)
}
export function cyl(p, m, x, y, z, r, h, top = r, n = 20) {
  return mesh(p, new T.CylinderGeometry(top, r, h, n), m, x, y, z)
}
export function ball(p, m, x, y, z, w, h = w, d = w) {
  return mesh(p, new T.SphereGeometry(1, 16, 10).scale(w, h, d), m, x, y, z)
}
export function bar(p, m, a, b, r, top = r, n = 10) {
  const start = v(...a),
    end = v(...b)
  const pos = start.clone().lerp(end, 0.5)
  const obj = cyl(p, m, pos.x, pos.y, pos.z, r, start.distanceTo(end), top, n)
  obj.quaternion.setFromUnitVectors(v(0, 1), end.sub(start).normalize())
  return obj
}
export function rope(p, m, points, r) {
  return mesh(
    p,
    new T.TubeGeometry(new T.CatmullRomCurve3(points.map((t) => v(...t))), 16, r, 6, false),
    m,
  )
}
export function ring(p, m, x, y, z, r, t) {
  return mesh(p, new T.TorusGeometry(r, t, 10, 36), m, x, y, z)
}
export function face(p, mat, points) {
  const g = new T.BufferGeometry().setFromPoints(points.map((t) => v(...t)))
  const idx = []
  for (let i = 1; i < points.length - 1; i++) idx.push(0, i, i + 1)
  g.setIndex(idx)
  g.computeVertexNormals()
  return mesh(p, g, mat)
}

// Merge fixed subassemblies into one draw per material, keeping moving groups free.
export function batch(root) {
  const mats = new Map()
  root.updateWorldMatrix(true, true)
  const inv = root.matrixWorld.clone().invert()
  const parts = []
  root.traverse((obj) => {
    if (!obj.isMesh || obj.material.transparent) return
    const geo = obj.geometry.index ? obj.geometry.toNonIndexed() : obj.geometry.clone()
    if (!geo.getAttribute('uv'))
      geo.setAttribute(
        'uv',
        new T.BufferAttribute(new Float32Array(geo.attributes.position.count * 2), 2),
      )
    geo.applyMatrix4(new T.Matrix4().multiplyMatrices(inv, obj.matrixWorld))
    if (!mats.has(obj.material)) mats.set(obj.material, [])
    mats.get(obj.material).push(geo)
    parts.push(obj)
  })
  for (const part of parts) {
    part.removeFromParent()
    part.geometry.dispose()
  }
  for (const [m, gs] of mats) {
    mesh(root, mergeGeometries(gs), m)
    gs.forEach((g) => g.dispose())
  }
  return root
}
export function canvasMap(w, h, draw) {
  const c = document.createElement('canvas')
  c.width = w
  c.height = h
  draw(c.getContext('2d'), w, h)
  const map = new T.CanvasTexture(c)
  map.colorSpace = T.SRGBColorSpace
  map.anisotropy = 4
  return map
}
export function label(p, text, x, y, z, w, h, color = '#fff8df') {
  const map = canvasMap(512, 128, (ctx) => {
    ctx.fillStyle = color
    ctx.textAlign = 'center'
    ctx.textBaseline = 'middle'
    ctx.font = 'italic 900 112px Arial, sans-serif'
    ctx.fillText(text, 256, 68, 498)
  })
  return mesh(
    p,
    new T.PlaneGeometry(w, h),
    paint(0xffffff, 0.5, 0.12, { map, alphaTest: 0.46, side: T.DoubleSide }),
    x,
    y,
    z,
  )
}
const flareTexture = () =>
  canvasMap(128, 128, (ctx) => {
    const g = ctx.createRadialGradient(64, 64, 0, 64, 64, 64)
    for (const [a, c] of [
      [0, 1],
      [0.12, 0.66],
      [0.36, 0.19],
      [1, 0],
    ])
      g.addColorStop(a, 'rgba(255,255,255,' + c + ')')
    ctx.fillStyle = g
    ctx.fillRect(0, 0, 128, 128)
  })
let flareMap
export function flare(p, color, x, y, z, s, opacity = 1) {
  flareMap ||= flareTexture()
  const spr = new T.Sprite(
    new T.SpriteMaterial({
      map: flareMap,
      color,
      opacity,
      transparent: true,
      depthWrite: false,
      blending: T.AdditiveBlending,
    }),
  )
  spr.scale.set(s, s, 1)
  return place(p, spr, x, y, z)
}

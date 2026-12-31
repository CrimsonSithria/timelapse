import assert from 'node:assert/strict'
import { test } from 'node:test'
import { Beam, STEP, Clock, Rescue, missions, Spray, clearance } from '../src/simulation.js'

const eye = { x: 0, y: 2.5, z: 4.55 }
const off = new Beam().set(eye, { x: 0, y: 0, z: -1 }, false, false)
function aimedAt(target, focus = false) {
  const x = target.x - eye.x,
    y = target.y - eye.y,
    z = target.z - eye.z
  const distance = Math.hypot(x, y, z)
  return new Beam().set(eye, { x: x / distance, y: y / distance, z: z / distance }, true, focus)
}
test('local rate is zero behind the light and in the dark, partial at the edge', () => {
  const b = aimedAt({ x: 0, y: 2.5, z: -10 })
  assert.equal(b.rate(0, 2.5, -10), 1)
  assert.equal(b.rate(0, 2.5, 6), 0)
  assert.equal(b.rate(0, 2.5, -80), 0)
  assert.equal(b.rate(4, 2.5, -10), 0)
  assert.ok(b.rate(2.6, 2.5, -10) > 0 && b.rate(2.6, 2.5, -10) < 1)
  assert.equal(aimedAt({ x: 0, y: 2.5, z: -10 }, true).rate(2.6, 2.5, -10), 0)
})
test('30, 60 and 144 Hz all drive exactly 120 ticks in one second', () => {
  for (const fps of [30, 60, 144]) {
    const c = new Clock()
    let n = 0
    for (let i = 0; i < fps; i++) c.advance(1 / fps, () => n++)
    assert.equal(n, 120)
  }
})
test('a passing beam splits a splash and freezes individual velocities', () => {
  const s = new Spray(2000)
  const initial = s.xyz.slice()
  const beam = aimedAt({ x: 0, y: 3, z: -10 })
  s.step(STEP, beam)
  let moving = 0
  for (let i = 0; i < initial.length; i += 3) moving += Number(s.xyz[i] !== initial[i])
  assert.ok(moving > 0 && moving < s.count)
  const xyz = s.xyz.slice(),
    v = s.v.slice()
  for (let i = 0; i < 240; i++) s.step(STEP, off)
  assert.deepEqual(s.xyz, xyz)
  assert.deepEqual(s.v, v)
  s.step(STEP, beam)
  assert.notDeepEqual(s.xyz, xyz)
  s.reset()
  assert.deepEqual(s.xyz, initial)
})
test('uncleared path collides, restart restores the flight', () => {
  const r = new Rescue(1)
  for (let i = 0; i < 600; i++) r.step(STEP, aimedAt(r.plane))
  assert.equal(r.state, 'collision')
  const fresh = new Rescue(1)
  assert.equal(fresh.state, 'flying')
  assert.equal(fresh.progress, 0)
})
test('overrunning the motor brings a load back down', () => {
  const r = new Rescue(1),
    l = r.loads[0]
  for (let i = 0; i < 324; i++) r.step(STEP, aimedAt(l))
  assert.ok(l.y > clearance)
  for (let i = 0; i < 324; i++) r.step(STEP, aimedAt(l))
  assert.ok(l.y < clearance)
})
for (const [i, m] of missions.entries())
  test(m.title + ' can be cleared with a real cone', () => {
    const r = new Rescue(i)
    for (const l of r.loads) {
      for (let j = 0; j < 500 && l.y < 9; j++) r.step(STEP, aimedAt(l, true))
      assert.ok(l.y > clearance)
      const before = l.y
      for (let j = 0; j < 120; j++) r.step(STEP, off)
      assert.equal(l.y, before)
    }
    assert.equal(r.progress, 0)
    for (let j = 0; j < 1000; j++) r.step(STEP, aimedAt(r.plane))
    assert.equal(r.state, 'safe')
    assert.equal(r.progress, 1)
  })

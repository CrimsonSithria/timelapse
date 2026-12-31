// World units are metres. Only the fixed-step driver consumes wall time.
export const STEP = 1 / 120
export const missions = [
  { title: 'Breakwater', loads: [], hint: 'Keep the floatplane in your beam until it clears the bay.' },
  {
    title: 'Heavy lift',
    loads: [8],
    hint: 'Lift the cargo with your beam. Freeze it high, then guide the plane under it.',
  },
  {
    title: 'Narrow escape',
    loads: [7, 15],
    hint: 'Clear both loads. Use a narrow beam to keep the plane and cargo on separate clocks.',
  },
]

export function random(seed) {
  return () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
    return seed / 4294967296
  }
}

export const clamp = (x, lo = 0, hi = 1) => Math.max(lo, Math.min(hi, x))
export const smooth = (t) => t * t * (3 - 2 * t)

export class Clock {
  debt = 0
  advance(elapsed, fn) {
    // Discard long stalls instead of skipping through a collision on tab return.
    this.debt += Math.min(elapsed, 0.1)
    while (this.debt + 1e-10 >= STEP) {
      fn(STEP)
      this.debt -= STEP
    }
  }
}

export class Beam {
  set(origin, direction, lit, focused) {
    this.x = origin.x
    this.y = origin.y
    this.z = origin.z
    this.dx = direction.x
    this.dy = direction.y
    this.dz = direction.z
    this.lit = lit
    this.angle = ((focused ? 5.1 : 12.5) * Math.PI) / 180
    this.edge = Math.cos(this.angle)
    this.core = Math.cos(this.angle * 0.58)
    return this
  }

  rate(x, y, z) {
    if (!this.lit) return 0
    x -= this.x
    y -= this.y
    z -= this.z
    const depth = x * this.dx + y * this.dy + z * this.dz
    if (depth <= 0 || depth >= 70) return 0
    const dot = depth / Math.sqrt(x * x + y * y + z * z)
    if (dot <= this.edge) return 0
    const angular = dot >= this.core ? 1 : smooth((dot - this.edge) / (this.core - this.edge))
    return angular * clamp((70 - depth) / 24)
  }
}

const startX = 0.25
export const flightZ = (x) => -10.5 + 2.7 * Math.sin((x - startX) * 0.245)

function flight(plane, t) {
  const x = startX + 2.7 * t + 0.021 * t * t * t
  const climb = Math.max(0, x - 17)
  plane.x = x
  plane.y = 3.88 + 0.28 * Math.sin(t * 1.5) + climb * climb * 0.042
  plane.z = flightZ(Math.min(x, 17)) - 0.34 * climb
  plane.yaw = -Math.atan(0.6615 * Math.cos(Math.min(x - startX, 16.75) * 0.245))
  plane.roll = -0.33 * Math.cos(t * 1.1)
  plane.pitch = -0.08 * Math.cos(t * 1.45) + Math.min(0.5, climb * 0.06)
}

export const clearance = 7.8
const endX = 29
export class Rescue {
  constructor(index = 0) {
    this.index = index
    this.plane = { time: 0, speed: 0 }
    flight(this.plane, 0)
    this.loads = missions[index].loads.map((x, i) => ({
      x,
      z: flightZ(x),
      y: 3.55,
      time: 0,
      speed: 0,
      period: i === 0 ? 5.4 : 4.6,
    }))
    this.state = 'flying'
  }

  get target() {
    return this.loads.find((l) => l.y < clearance && l.x + 2.6 > this.plane.x) || this.plane
  }

  get progress() {
    return clamp((this.plane.x - startX) / (endX - startX))
  }

  step(dt, beam) {
    if (this.state !== 'flying') return
    const p = this.plane
    // These are rigid assemblies. Sample the fuselage and engine together.
    p.speed = Math.max(
      beam.rate(p.x, p.y, p.z),
      beam.rate(p.x + 2.6 * Math.cos(p.yaw), p.y + 2.6 * Math.sin(p.pitch), p.z - 2.6 * Math.sin(p.yaw)),
    )
    if (p.speed) {
      p.time += p.speed * dt
      flight(p, p.time)
    }
    for (const load of this.loads) {
      load.speed = beam.rate(load.x, load.y, load.z)
      if (load.speed) {
        load.time += load.speed * dt
        load.y = 3.55 + 3.5 * (1 - Math.cos((2 * Math.PI * load.time) / load.period))
      }
      // Conservative clearance around the banking wings and hanging slings.
      if (Math.abs(load.x - p.x) < 2.6 && load.y < clearance) {
        this.state = 'collision'
        return
      }
    }
    if (this.progress === 1) this.state = 'safe'
  }
}

// Shared profile for the water surface and the foam thrown off its crest.
export function breaker(x, t) {
  const amp = Math.exp(-Math.pow((x + 7.4) / 7.35, 2))
  const ripple =
    0.24 * Math.sin(x * 3.7 + t * 7) +
    0.17 * Math.cos(13 * x + 5 * t) +
    0.44 * Math.cos(1.54 * x - t * 4)
  const h = 10.36 * amp + 0.66 + 0.67 * ripple * t
  const z = -19 + 6.5 * Math.cos((t + 0.055) * 5.2) + 0.29 * ripple + 0.13 * x
  return [x - 3.6 * Math.sin(3.9 * t) * amp, t * h - 0.46, z]
}

// Positions and velocities freeze together, including mid-bounce.
export class Spray {
  constructor(count, seed = 71) {
    this.count = count
    this.xyz = new Float32Array(count * 3)
    this.v = new Float32Array(count * 3)
    this.seed = seed
    this.reset()
  }

  reset() {
    const rand = random(this.seed)
    const pos = this.xyz,
      v = this.v
    for (let i = 0; i < pos.length; i += 3) {
      if (i >= pos.length * 0.56) {
        const [x, y, z] = breaker(rand() * 19 - 17, 1 - 0.11 * rand())
        const jet = rand() ** 2 * (1.5 + 0.87 * Math.sin(4 * x) + 0.38 * Math.cos(9 * x))
        pos[i] = x + jet * 0.87 + (rand() - 0.5) * 0.86
        pos[i + 1] = y + jet * (1.55 - jet * 0.36) + rand() * 0.57
        pos[i + 2] = z + jet * 1.41 + (rand() - 0.4) * 1.94
        v[i] = 1.23 + rand() * 2.77
        v[i + 1] = rand() * 3.53 - jet * 2.8
        v[i + 2] = rand() * 3.76
        continue
      }
      const side = rand() < 0.5 ? -1 : 1
      const r = rand()
      const angle = rand() * Math.PI * 2
      const size = 0.4 + rand() * 0.7
      const x = rand() * 4.8 - 3.8
      pos[i] = x + side * (r * r * 3.2 + 0.4) + Math.cos(angle) * rand() * size
      pos[i + 1] = 0.16 + Math.pow(rand(), 1.6) * (1.2 + 6 * r) * size
      pos[i + 2] = -10.6 + x * 0.52 + side * (1.5 + r * 2.5) + Math.sin(angle) * size
      v[i] = (rand() - 0.65) * 5
      v[i + 1] = rand() * 9 - 2
      v[i + 2] = side * (0.3 + rand() * 3.1)
    }
  }

  step(dt, beam) {
    if (!beam.lit) return
    const pos = this.xyz,
      v = this.v
    for (let i = 0; i < pos.length; i += 3) {
      if (pos[i + 1] < 0) continue
      const h = dt * beam.rate(pos[i], pos[i + 1], pos[i + 2])
      if (!h) continue
      pos[i] += v[i] * h
      pos[i + 1] += v[i + 1] * h - 4.905 * h * h
      pos[i + 2] += v[i + 2] * h
      v[i + 1] -= 9.81 * h
      if (pos[i + 1] < 0.08) {
        if (v[i + 1] < -3) {
          pos[i + 1] = 0.08
          v[i + 1] *= -0.21
        } else pos[i + 1] = -1
      }
    }
  }
}

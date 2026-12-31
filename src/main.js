import * as T from 'three'
import style from './style.css'
import barlow from '@fontsource/barlow-condensed/files/barlow-condensed-latin-800-italic.woff2'
import plex from '@fontsource/ibm-plex-mono/files/ibm-plex-mono-latin-500-normal.woff2'
import sky from './assets/sky.jpg'
import { buildPlane, buildLoad } from './aircraft.js'
import { buildHarbor, buildTorch } from './harbor.js'
import { buildSea } from './water.js'
import { v } from './geometry.js'
import { Beam, Clock, Rescue, missions, clamp, flightZ, clearance } from './simulation.js'
import { Sound } from './sound.js'

const $ = (id) => document.getElementById(id)
const body = document.body,
  canvas = $('world')
const styles = document.createElement('style')
styles.textContent =
  `@font-face{font-family:Barlow;src:url("${barlow}");font-weight:800;font-style:italic}
  @font-face{font-family:Plex;src:url("${plex}");font-weight:500}` + style
document.head.append(styles)

async function main() {
  const renderer = new T.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' })
  renderer.toneMapping = T.ACESFilmicToneMapping
  renderer.toneMappingExposure = 1.07
  renderer.shadowMap.enabled = true
  renderer.shadowMap.type = T.PCFSoftShadowMap
  const scene = new T.Scene()
  const camera = new T.PerspectiveCamera(54, 1, 0.035, 225)
  scene.add(camera)
  const panorama = await new T.TextureLoader().loadAsync(sky)
  panorama.colorSpace = T.SRGBColorSpace
  panorama.wrapS = T.RepeatWrapping
  panorama.mapping = T.EquirectangularReflectionMapping
  scene.environment = panorama
  scene.environmentIntensity = 0.76
  scene.fog = new T.FogExp2(0x97b3bd, 0.009)
  scene.add(new T.HemisphereLight(0xc9ecff, 0x49617b, 1.48))
  const sun = new T.DirectionalLight(0xffd496, 3.6)
  sun.position.set(24, 19, -18)
  sun.castShadow = true
  sun.target.position.set(0, 1, -6)
  Object.assign(sun.shadow.camera, { left: -21, right: 21, top: 18, bottom: -18, near: 0.5, far: 80 })
  sun.shadow.mapSize.set(1536, 1536)
  sun.shadow.normalBias = 0.019
  sun.shadow.bias = -0.00012
  scene.add(sun, sun.target)
  const fill = new T.DirectionalLight(0xffebd0, 1.26)
  fill.position.set(-6, 7, 9)
  scene.add(fill)
  const spot = new T.SpotLight(0xffebbd, 0, 68, 0.21, 0.55, 1.3)
  scene.add(spot, spot.target)
  const sea = buildSea(scene, panorama)
  const harbor = buildHarbor(scene)
  const plane = buildPlane(scene)
  const hoists = missions.map((m) => m.loads.map((x) => buildLoad(scene, x, flightZ(x))))
  const torch = buildTorch(camera)
  camera.traverse((m) => {
    m.castShadow = false
  })
  const beam = new Beam(),
    clock = new Clock(),
    audio = new Sound()
  const keys = new Set()
  const aim = v(),
    proj = v(),
    player = v()
  let state = 'menu',
    rescue,
    yaw = 0,
    pitch = 0,
    drag = null,
    lit = false,
    tight = false,
    touchFocus = false
  let prev = performance.now(),
    dirty = true,
    steps = 0,
    sway = 0,
    priorLit = false
  const down = (code) => (keys.has(code) ? 1 : 0)
  const playing = () => state === 'playing'
  const visibleGuide = $('guide'),
    caption = visibleGuide.querySelector('span')
  const text = (el, s) => {
    if (el.textContent !== s) el.textContent = s
  }
  function resize() {
    const w = innerWidth,
      h = innerHeight
    camera.aspect = w / h
    camera.fov = 54 + clamp(1.3 - camera.aspect) * 21
    camera.updateProjectionMatrix()
    renderer.setPixelRatio(Math.min(devicePixelRatio, 1.6, Math.sqrt(2300000 / (w * h))))
    renderer.setSize(w, h, false)
    dirty = true
  }
  function reset(index) {
    rescue = new Rescue(index)
    sea.reset()
    harbor(0, beam)
    clock.debt = 0
    yaw = 0
    pitch = 0.082
    player.set(0, 2.5, 4.55)
    steps = sway = 0
    touchFocus = false
    dirty = true
  }
  function release() {
    keys.clear()
    drag = null
    lit = false
    audio.step(false, 0, 0)
  }
  function menu(mode) {
    state = mode
    release()
    if (document.pointerLockElement) document.exitPointerLock()
    body.classList.remove('playing', 'locked', 'lit')
    const i = rescue.index
    const last = mode === 'safe' && i === missions.length - 1
    const label = 'Mission 0' + (i + 1) + ' / 03'
    text($('number'), mode === 'safe' ? (last ? 'All missions complete' : label + ' · Clear') : label)
    text(
      $('name'),
      {
        menu: missions[i].title,
        paused: 'Paused',
        collision: 'Impact',
        safe: last ? 'Bay secured' : 'Flight clear',
      }[mode],
    )
    text(
      $('blurb'),
      {
        menu: 'Time moves only where you shine your flashlight.',
        paused: missions[i].hint,
        collision:
          'The plane hit the cargo. Freeze the load above the flight path before moving the plane.',
        safe: last
          ? 'All three flights made it out. The harbor is clear.'
          : 'Up next — ' + missions[i + 1]?.title + '. ' + missions[i + 1]?.hint,
      }[mode],
    )
    text(
      $('start').querySelector('span'),
      {
        menu: 'Start mission',
        paused: 'Resume',
        collision: 'Try again',
        safe: last ? 'Play again' : 'Next mission',
      }[mode],
    )
    $('again').hidden = mode !== 'paused' && mode !== 'safe'
    text($('again'), mode === 'safe' ? 'Replay' : 'Restart')
    dirty = true
  }
  function play(resetCurrent = false) {
    if (playing() || $('manual').open) return
    audio.init().catch(() => {})
    if (resetCurrent || state === 'collision') reset(rescue.index)
    else if (state === 'safe') reset((rescue.index + 1) % missions.length)
    state = 'playing'
    body.classList.add('playing')
    $('task').querySelector('small').textContent =
      '0' + (rescue.index + 1) + ' / 03   ' + missions[rescue.index].title
    if (matchMedia('(pointer:fine)').matches && canvas.requestPointerLock) {
      try {
        canvas.requestPointerLock()?.catch(() => {})
      } catch {}
    }
    prev = performance.now()
    dirty = true
  }
  function hud() {
    const p = rescue.plane,
      target = rescue.target
    const cargo = p !== target
    // A grazing ray can touch an overhead crate while the core tracks the plane.
    // Keep guidance on the primary target instead of snapping to that fringe.
    const rising = lit && rescue.loads.find((l) => l.speed > Math.max(0.06, p.speed))
    const high = rising && rising.y >= clearance
    const title = high ? 'Release to freeze' : cargo ? 'Lift the cargo' : 'Guide the plane'
    text($('task').querySelector('strong'), title)
    $('track').firstChild.style.width = rescue.progress * 100 + '%'
    const t = rising || target
    proj.set(t.x, t.y, t.z).project(camera)
    const behind = proj.z > 1
    const px = proj.x * (behind ? -1 : 1),
      py = proj.y * (behind ? -1 : 1)
    const outside = behind || Math.abs(px) > 0.86 || Math.abs(py) > 0.7
    visibleGuide.style.left = 50 + clamp(px, -0.8, 0.8) * 50 + '%'
    visibleGuide.style.top = 50 - clamp(py, -0.69, 0.68) * 50 + '%'
    visibleGuide.hidden = !outside && lit && t.speed > 0.22 && !rising
    text(
      caption,
      (outside && px < -0.1 ? '‹ ' : '') +
        (high ? 'Clear' : t === p ? 'Plane' : 'Lift') +
        (outside && px > 0.1 ? ' ›' : ''),
    )
    let msg = high
      ? 'Release now · Load clear'
      : cargo
        ? 'Hold the beam on the cargo and raise it high'
        : 'Keep your light on the plane'
    if (!cargo && rescue.progress > 0.12 && !outside && p.speed > 0.25 && lit) msg = ''
    if (!cargo && !tight && !rising && rescue.loads.some((l) => l.speed > 0.04))
      msg = matchMedia('(pointer:coarse)').matches
        ? 'Tap Focus to avoid moving the cargo'
        : 'Hold Shift to avoid moving the cargo'
    if (outside) {
      const dir = behind || Math.abs(px) > 0.86 ? (px > 0 ? 'right' : 'left') : py > 0 ? 'up' : 'down'
      msg = 'Look ' + dir + ' to find the ' + (t === p ? 'plane' : 'cargo')
    }
    $('info').hidden = !msg
    text($('info'), msg)
    body.classList.toggle('focused', tight)
    body.classList.toggle('lit', lit)
  }
  function look(x, y) {
    yaw -= x
    pitch = clamp(pitch - y, -1.27, 1.29)
    dirty = true
  }
  function update(dt) {
    const turning = down('ArrowRight') - down('ArrowLeft')
    const tilt = down('ArrowDown') - down('ArrowUp')
    const speed = tight ? 0.46 : 1.04
    if (turning || tilt) look(turning * dt * speed, tilt * dt * speed)
    const dx = down('KeyD') - down('KeyA'),
      dz = down('KeyS') - down('KeyW')
    if (dx || dz) {
      const k = (dt * 2.9) / Math.hypot(dx, dz)
      player.x = clamp(player.x + k * (dx * Math.cos(yaw) + dz * Math.sin(yaw)), -2.88, 2.88)
      player.z = clamp(player.z + k * (dz * Math.cos(yaw) - dx * Math.sin(yaw)), 0.93, 8.58)
      steps += dt * 9
      dirty = true
    }
    const now = lit
    if (now !== priorLit) {
      audio.effect(lit ? 420 : 240, lit ? 150 : 70, 0.082)
      priorLit = now
    }
    sway += (dx || dz ? Math.sin(steps) - sway : -sway) * Math.min(1, dt * 13)
  }
  function pose() {
    camera.position.copy(player)
    camera.position.y += 0.023 * sway
    camera.rotation.set(pitch, yaw, 0, 'YXZ')
    camera.updateMatrixWorld()
    camera.getWorldDirection(aim)
    beam.set(camera.position, aim, lit, tight)
    spot.position.copy(camera.position)
    spot.target.position.copy(spot.position).add(aim)
    spot.intensity = lit ? (tight ? 180 : 118) : 0
    spot.angle = beam.angle
  }
  function paintFrame() {
    plane(rescue.plane)
    hoists.forEach((row, i) =>
      row.forEach((show, j) => show(i === rescue.index ? rescue.loads[j] : null)),
    )
    sea.draw(beam, canvas.height)
    torch(camera.aspect, lit, sway, beam.angle)
    if (playing()) hud()
    sea.reflect(renderer, camera)
    renderer.render(scene, camera)
    dirty = false
  }
  function loop(time) {
    const dt = clamp((time - prev) / 1000, 0, 0.1)
    prev = time
    if (playing()) {
      const on = !!(down('Space') || down('Mouse') || down('Touch'))
      const focus = !!(touchFocus || down('ShiftLeft') || down('ShiftRight') || down('Right'))
      dirty ||= lit !== on || tight !== focus || on || Math.abs(sway) > 0.001
      lit = on
      tight = focus
      update(dt)
      pose()
      clock.advance(dt, (h) => {
        if (!beam.lit || rescue.state !== 'flying') return
        rescue.step(h, beam)
        sea.step(h, beam)
        harbor(h, beam)
      })
      if (!lit) {
        rescue.plane.speed = 0
        for (const load of rescue.loads) load.speed = 0
      }
      if (lit) audio.step(true, rescue.plane.speed, Math.max(0, ...rescue.loads.map((l) => l.speed)))
      else if (dirty) audio.step(false, 0, 0)
      if (rescue.state !== 'flying') {
        const won = rescue.state === 'safe'
        audio.effect(won ? 440 : 124, won ? 960 : 28, won ? 0.55 : 1.3)
        menu(rescue.state)
      }
    }
    if (dirty) {
      pose()
      paintFrame()
    }
    requestAnimationFrame(loop)
  }
  $('start').onclick = () => play()
  $('again').onclick = () => play(true)
  $('pause').onclick = () => menu('paused')
  $('help').onclick = () => $('manual').showModal()
  $('back').onclick = () => $('manual').close()
  $('sound').onclick = () => {
    const mute = audio.mute()
    $('sound').classList.toggle('muted', mute)
    $('sound').setAttribute('aria-label', mute ? 'Enable sound' : 'Mute sound')
    $('sound').title = (mute ? 'Enable sound' : 'Mute sound') + ' (M)'
  }
  if (!document.fullscreenEnabled) $('full').hidden = true
  $('full').onclick = () =>
    document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen()
  document.addEventListener('pointerlockchange', () => {
    const was = body.classList.contains('locked')
    body.classList.toggle('locked', !!document.pointerLockElement)
    if (was && !document.pointerLockElement && playing()) menu('paused')
  })
  addEventListener('keydown', (e) => {
    if ($('manual').open || e.altKey || e.metaKey || e.ctrlKey) return
    const c = e.code
    if (['Space', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(c) && playing())
      e.preventDefault()
    if (e.repeat) return
    if (c === 'KeyM') $('sound').click()
    if (c === 'KeyF' && !$('full').hidden) $('full').click()
    if (!playing()) {
      if (c === 'Enter' && document.activeElement.tagName !== 'BUTTON') play()
      if (c === 'KeyP' && state === 'paused') play()
      if (c === 'KeyR' && state !== 'menu') play(true)
      return
    }
    if (['Escape', 'KeyP'].includes(c)) return menu('paused')
    if (c === 'KeyR') {
      release()
      reset(rescue.index)
      return
    }
    keys.add(c)
  })
  addEventListener('keyup', (e) => keys.delete(e.code))
  canvas.oncontextmenu = (e) => e.preventDefault()
  canvas.addEventListener('mousedown', (e) => {
    if (!playing()) return
    if (e.button === 0) keys.add('Mouse')
    if (e.button === 2) keys.add('Right')
  })
  addEventListener('mouseup', (e) => keys.delete(e.button === 2 ? 'Right' : 'Mouse'))
  addEventListener('mousemove', (e) => {
    if (!playing() || e.sourceCapabilities?.firesTouchEvents) return
    if (!document.pointerLockElement && !e.buttons) return
    const k = tight ? 0.00135 : 0.00255
    look(e.movementX * k, e.movementY * k)
  })
  canvas.onpointerdown = (e) => {
    if (!playing() || e.pointerType === 'mouse') return
    e.preventDefault()
    canvas.setPointerCapture(e.pointerId)
    drag = { id: e.pointerId, x: e.clientX, y: e.clientY }
  }
  canvas.onpointermove = (e) => {
    if (e.pointerId !== drag?.id) return
    const k = 2.4 / Math.max(innerWidth, innerHeight)
    look((e.clientX - drag.x) * k, (e.clientY - drag.y) * k)
    drag.x = e.clientX
    drag.y = e.clientY
  }
  canvas.onlostpointercapture = () => {
    drag = null
  }
  $('shine').onpointerdown = (e) => {
    e.preventDefault()
    $('shine').setPointerCapture(e.pointerId)
    keys.add('Touch')
  }
  $('shine').onlostpointercapture = () => keys.delete('Touch')
  $('focus').onclick = () => {
    touchFocus = !touchFocus
  }
  addEventListener('resize', resize)
  addEventListener('blur', () => {
    if (playing()) menu('paused')
  })
  document.addEventListener('visibilitychange', () => {
    if (document.hidden && playing()) menu('paused')
  })
  resize()
  reset(0)
  menu('menu')
  pose()
  paintFrame()
  body.classList.add('ready')
  requestAnimationFrame(loop)
}
main().catch((err) => {
  console.error(err)
  $('loading').textContent = 'Could not start. Enable WebGL 2 in your browser and reload. ' + err.message
})

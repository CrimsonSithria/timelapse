// Drive the built offline game using its HUD and normal controls only.
import { chromium } from 'playwright-core'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { mkdir } from 'node:fs/promises'
import assert from 'node:assert/strict'
const browser = await chromium.launch({
  channel: process.env.BROWSER || 'chrome',
  headless: true,
  args: ['--enable-unsafe-swiftshader', '--disable-background-timer-throttling'],
})
const errors = []
await mkdir('playtest', { recursive: true })
const src = pathToFileURL(resolve('dist/Timelapse.html')).href
async function openPage(opts) {
  const page = await browser.newPage(opts)
  page.on('console', (m) => {
    if (m.type() === 'error') errors.push(m.text().slice(0, 1000))
  })
  page.on('pageerror', (m) => errors.push(m.message))
  page.on('request', (req) => {
    if (req.url().startsWith('http')) errors.push('Remote dependency ' + req.url())
  })
  await page.goto(src)
  await page.waitForSelector('body.ready', { timeout: 12000 })
  await page.evaluate(() => document.fonts.ready)
  return page
}
const snap = (page, name) => page.screenshot({ path: 'playtest/' + name + '.jpg', quality: 90 })
try {
  const page = await openPage({ viewport: { width: 1280, height: 800 } })
  await snap(page, 'title')
  await page.click('#help')
  assert.ok(await page.locator('dialog').isVisible())
  await page.click('#back')
  await page.click('#sound')
  assert.ok(await page.locator('.muted').count())
  await page.click('#start')
  await page.waitForSelector('body.playing')
  await page.keyboard.down('Space')
  await page.waitForFunction(() => parseFloat(document.querySelector('#track i').style.width) > 2)
  await snap(page, 'beam')
  await page.keyboard.up('Space')
  await page.waitForSelector('body:not(.lit)')
  const pct = () => page.locator('#track i').evaluate((el) => el.style.width)
  const frozen = await pct()
  await page.waitForTimeout(300)
  assert.equal(await pct(), frozen)
  await page.keyboard.press('p')
  await page.waitForSelector('#start')
  await page.click('#again')
  await page.waitForFunction(() => document.querySelector('#track i').style.width === '0%')
  console.log('Audio toggle, guide, release, pause and restart passed')
  await page.setViewportSize({ width: 800, height: 500 })
  // Steer using the on-screen diamond. The driver has no access to the simulation.
  async function track(what) {
    return page.evaluate(
      (method) =>
        new Promise((resolve, reject) => {
          let held = false,
            frames = 0
          const release = () => {
            document.dispatchEvent(new MouseEvent('mouseup', { button: 0, bubbles: true }))
            held = false
          }
          function guide() {
            const read = (id) => document.getElementById(id)
            const task = read('task').querySelector('strong').textContent
            if (!document.body.classList.contains('playing')) {
              release()
              resolve(read('name').textContent)
              return
            }
            const marker = read('guide')
            const x = (parseFloat(marker.style.left) - 50) / 50
            const y = (parseFloat(marker.style.top) - 50) / 50
            if (++frames > 650) {
              release()
              reject(Error('Could not track ' + method + ' ' + task + ' ' + [x, y]))
              return
            }
            if (method === 'lift' && task === 'Release to freeze') {
              release()
              requestAnimationFrame(() => resolve('clear'))
              return
            }
            const rate = method === 'lift' ? 0.00135 : 0.00255
            const dx = Math.round(Math.atan(x * 0.81) / rate),
              dy = Math.round(Math.atan(y * 0.51) / rate)
            document.dispatchEvent(
              new MouseEvent('mousemove', { bubbles: true, buttons: 1, movementX: dx, movementY: dy }),
            )
            if (!held && Math.abs(x) < 0.085 && Math.abs(y) < 0.085) {
              read('world').dispatchEvent(new MouseEvent('mousedown', { button: 0 }))
              held = true
            }
            requestAnimationFrame(guide)
          }
          requestAnimationFrame(guide)
        }),
      what,
    )
  }
  assert.equal(await track('plane'), 'Flight clear')
  console.log('Breakwater cleared')
  await snap(page, 'win')
  await page.click('#start')
  await page.waitForTimeout(300)
  await snap(page, 'crane')
  for (let n = 1; n <= 2; n++) {
    for (let j = 0; j < n; j++) {
      await page.keyboard.down('Shift')
      await page.waitForSelector('.focused')
      assert.equal(await track('lift'), 'clear')
      await page.keyboard.up('Shift')
      await page.waitForSelector('body:not(.lit):not(.focused)')
    }
    await snap(page, 'clearance-' + n)
    const outcome = await track('plane')
    if (outcome === 'Impact') await snap(page, 'impact')
    assert.equal(outcome, n === 1 ? 'Flight clear' : 'Bay secured')
    console.log(n === 1 ? 'Heavy lift cleared' : 'Narrow escape cleared')
    await page.click('#start')
    await page.waitForTimeout(400)
  }
  assert.ok((await page.locator('#task small').textContent()).includes('Breakwater'))
  await page.close()
  const mobile = await openPage({
    hasTouch: true,
    isMobile: true,
    viewport: { width: 390, height: 844 },
  })
  await snap(mobile, 'portrait')
  await mobile.tap('#start')
  const button = await mobile.locator('#shine').boundingBox()
  const session = await mobile.context().newCDPSession(mobile)
  const finger = { x: button.x + 30, y: button.y + 30 }
  await session.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [finger] })
  await mobile.waitForFunction(() => parseFloat(document.querySelector('#track i').style.width) > 0)
  await session.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await mobile.waitForSelector('body:not(.lit)')
  await mobile.tap('#focus')
  await mobile.waitForSelector('body.focused')
  await snap(mobile, 'touch')
  await mobile.tap('#pause')
  await mobile.waitForSelector('#start')
  await mobile.setViewportSize({ width: 844, height: 390 })
  await snap(mobile, 'landscape')
  assert.deepEqual(errors, [])
  console.log('Replay and touch controls passed. No browser errors or remote assets.')
} finally {
  await browser.close()
}

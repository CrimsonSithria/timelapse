// Local, synthesized transport, switch and motor sounds. No samples or music.
export class Sound {
  muted = false
  async init() {
    if (this.ctx) return this.ctx.resume()
    if (!window.AudioContext) return
    const c = (this.ctx = new AudioContext())
    this.master = c.createGain()
    this.master.gain.value = this.muted ? 0 : 0.6
    this.master.connect(c.destination)
    const buffer = c.createBuffer(1, c.sampleRate * 3, c.sampleRate)
    const samples = buffer.getChannelData(0)
    for (let i = 0; i < samples.length; i++) samples[i] = Math.random() * 2 - 1
    this.noise = c.createBufferSource()
    this.noise.buffer = buffer
    this.noise.loop = true
    const wind = c.createBiquadFilter()
    wind.frequency.value = 660
    this.surf = c.createGain()
    this.surf.gain.value = 0
    this.noise.connect(wind).connect(this.surf).connect(this.master)
    this.noise.start()
    this.engine = c.createOscillator()
    this.engine.type = 'sawtooth'
    const motor = c.createBiquadFilter()
    motor.frequency.value = 230
    this.volume = c.createGain()
    this.volume.gain.value = 0
    this.engine.connect(motor).connect(this.volume).connect(this.master)
    this.engine.start()
  }
  mute() {
    this.muted = !this.muted
    if (this.ctx) this.master.gain.setTargetAtTime(this.muted ? 0 : 0.6, this.ctx.currentTime, 0.015)
    return this.muted
  }
  step(lit, speed, lift) {
    if (!this.ctx) return
    const t = this.ctx.currentTime
    this.surf.gain.setTargetAtTime(lit ? 0.23 : 0, t, 0.07)
    this.engine.frequency.setTargetAtTime(42 + speed * 27 + lift * 82, t, 0.045)
    this.volume.gain.setTargetAtTime(lit ? 0.11 * speed + 0.057 * lift : 0, t, 0.04)
  }
  effect(from, to, time) {
    const c = this.ctx
    if (!c) return
    const o = c.createOscillator(),
      gain = c.createGain()
    o.frequency.value = from
    o.frequency.exponentialRampToValueAtTime(to, c.currentTime + time)
    gain.gain.value = 0.19
    gain.gain.exponentialRampToValueAtTime(0.0001, c.currentTime + time)
    o.connect(gain).connect(this.master)
    o.start()
    o.stop(c.currentTime + time)
  }
}

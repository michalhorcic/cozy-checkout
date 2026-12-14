// This identifies a browser tab, not a person; admin PIN remains the authority.
// Connect params must work over HTTP and when browser storage is unavailable.
export function createCookingDevice(environment = globalThis) {
  let cached
  return () => {
    if (cached) return cached
    try { cached = environment.sessionStorage?.getItem("cooking-device") } catch (_) { /* private browsing */ }
    if (cached) return cached
    try { cached = environment.crypto?.randomUUID?.() } catch (_) { /* use older Web Crypto API */ }
    if (!cached) {
      const bytes = new Uint8Array(16)
      try {
        if (!environment.crypto?.getRandomValues) throw new Error("unsupported")
        environment.crypto.getRandomValues(bytes)
      } catch (_) {
        for (let i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256)
      }
      bytes[6] = (bytes[6] & 15) | 64
      bytes[8] = (bytes[8] & 63) | 128
      const hex = Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("")
      cached = `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`
    }
    try { environment.sessionStorage?.setItem("cooking-device", cached) } catch (_) { /* retain in memory */ }
    return cached
  }
}

export const cookingDevice = createCookingDevice()

export const CookingWorkspace = {
  mounted() {
    this.sound = false
    const wakeButton = this.el.querySelector("[data-cooking-wake]")
    if (wakeButton) wakeButton.hidden = !globalThis.navigator?.wakeLock
    this.syncOffset = () => {
      const target = this.el.querySelector('input[name="cooking[target]"]')
      const offset = this.el.querySelector('input[name="cooking[target_offset]"]')
      if (target && offset) {
        const date = target.value ? new Date(target.value) : new Date()
        offset.value = String(date.getTimezoneOffset())
      }
    }
    this.el.addEventListener("change", this.syncOffset)
    this.syncOffset()
    this.alarmed = new Set()
    this.onClick = async event => {
      if (event.target.closest("[data-cooking-print]")) window.print()
      if (event.target.closest("[data-cooking-sound]")) {
        this.audio ||= new (window.AudioContext || window.webkitAudioContext)()
        await this.audio.resume()
        this.sound = true
        event.target.closest("[data-cooking-sound]").textContent = "Zvuk zapnutý · přehrát"
        this.beep()
      }
      const wakeButton = event.target.closest("[data-cooking-wake]")
      if (wakeButton) {
        try {
          if (!navigator.wakeLock) throw new Error("unsupported")
          this.wake = await navigator.wakeLock.request("screen")
          wakeButton.textContent = "Displej zůstává zapnutý"
          this.wake.addEventListener("release", () => { wakeButton.textContent = "Neuspávat displej" })
        } catch (_) { wakeButton.textContent = "Neuspání není dostupné" }
      }
    }
    this.el.addEventListener("click", this.onClick)
    this.tick = () => {
      this.el.querySelectorAll("[data-cooking-countdown]").forEach(el => {
        const deadline = Number(el.dataset.deadline)
        const now = Date.now() / 1000
        const remaining = deadline ? Math.ceil(deadline - now) : Number(el.dataset.remaining || 0)
        const seconds = Math.abs(remaining)
        el.textContent = `${remaining < 0 ? "Kontrola · +" : ""}${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`
        if (deadline && remaining <= 0 && !this.alarmed.has(deadline)) {
          this.alarmed.add(deadline)
          if (this.sound) this.beep()
        }
      })
    }
    this.interval = setInterval(this.tick, 500)
    this.tick()
  },
  updated() {
    const wakeButton = this.el.querySelector("[data-cooking-wake]")
    if (wakeButton) wakeButton.hidden = !globalThis.navigator?.wakeLock
    const soundButton = this.el.querySelector("[data-cooking-sound]")
    if (soundButton && this.sound) soundButton.textContent = "Zvuk zapnutý · přehrát"
    this.syncOffset(); this.tick()
  },
  beep() {
    if (!this.audio) return
    const oscillator = this.audio.createOscillator()
    const gain = this.audio.createGain()
    gain.gain.value = 0.1
    oscillator.connect(gain); gain.connect(this.audio.destination)
    oscillator.start(); oscillator.stop(this.audio.currentTime + 0.3)
  },
  destroyed() {
    clearInterval(this.interval)
    this.el.removeEventListener("click", this.onClick)
    this.el.removeEventListener("change", this.syncOffset)
    this.wake?.release()
    this.audio?.close()
  }
}

export const ProcedureOrder = {
  mounted() {
    this.guard = event => {
      if (this.el.dataset.dirty !== "true") return
      event.preventDefault()
      event.returnValue = ""
    }
    this.navigate = event => {
      if (this.el.dataset.dirty === "true" && event.target.closest("a[href]") && !window.confirm("Zahodit neuložené změny postupu?")) {
        event.preventDefault(); event.stopImmediatePropagation()
      }
    }
    window.addEventListener("beforeunload", this.guard)
    document.addEventListener("click", this.navigate, true)
    this.start = event => {
      const row = event.target.closest("[data-procedure-step]")
      if (row && !event.target.matches("input,textarea,select")) event.dataTransfer.setData("text/plain", row.dataset.procedureStep)
      else event.preventDefault()
    }
    this.over = event => event.preventDefault()
    this.drop = event => {
      event.preventDefault()
      const row = event.target.closest("[data-procedure-step]")
      const id = event.dataTransfer.getData("text/plain")
      if (row && id) this.pushEvent("reorder", {id, before: row.dataset.procedureStep})
    }
    this.el.addEventListener("dragstart", this.start)
    this.el.addEventListener("dragover", this.over)
    this.el.addEventListener("drop", this.drop)
  },
  destroyed() {
    window.removeEventListener("beforeunload", this.guard)
    document.removeEventListener("click", this.navigate, true)
    this.el.removeEventListener("dragstart", this.start)
    this.el.removeEventListener("dragover", this.over)
    this.el.removeEventListener("drop", this.drop)
  }
}

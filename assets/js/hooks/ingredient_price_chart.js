// All financial values and labels come from the server. JavaScript only selects
// a calendar day and exposes its already calculated values to mouse, touch and keyboard users.
export const IngredientPriceChart = {
  mounted() {
    this.read = () => {
      this.samples = JSON.parse(this.el.dataset.samples)
      this.surface = this.el.querySelector("[data-chart-surface]")
      this.tooltip = this.el.querySelector("[data-chart-tooltip]")
      this.cursor = this.el.querySelector("[data-chart-cursor]")
    }
    this.layout = () => {
      const width = Math.max(280, Math.round(this.surface.getBoundingClientRect().width))
      if (width === this.width) return
      this.width = width
      this.plotWidth = width - 110
      this.surface.setAttribute("viewBox", `0 0 ${width} 280`)
      const x = original => 90 + (Number(original) - 90) / 690 * this.plotWidth
      this.el.querySelectorAll("[data-chart-path]").forEach(path => {
        const parts = path.dataset.chartPath.trim().split(/\s+/)
        for (let i = 1; i < parts.length; i += 3) parts[i] = x(parts[i])
        path.setAttribute("d", parts.join(" "))
      })
      this.el.querySelectorAll("[data-chart-x]").forEach(point => point.setAttribute("cx", x(point.dataset.chartX)))
      this.el.querySelectorAll("[data-chart-grid]").forEach(line => line.setAttribute("x2", width - 20))
      this.el.querySelector("[data-chart-end]").setAttribute("x", width - 20)
      if (this.index != null) {
        const position = 90 + this.index / Math.max(this.samples.length - 1, 1) * this.plotWidth
        this.cursor.setAttribute("x1", position)
        this.cursor.setAttribute("x2", position)
      }
    }
    this.show = (index, announce = false) => {
      index = Math.max(0, Math.min(this.samples.length - 1, index))
      if (this.index === index && !this.tooltip.hidden) return
      this.index = index
      const sample = this.samples[index]
      this.tooltip.setAttribute("aria-live", announce ? "polite" : "off")
      for (const [field, value] of Object.entries({date: sample.date, purchase: sample.purchase, average: sample.average, details: sample.details})) {
        this.el.querySelector(`[data-chart-${field}]`).textContent = value
      }
      this.tooltip.hidden = false
      const x = 90 + index / Math.max(this.samples.length - 1, 1) * this.plotWidth
      this.cursor.setAttribute("x1", x)
      this.cursor.setAttribute("x2", x)
      this.cursor.classList.remove("hidden")
    }
    this.hide = () => {
      this.tooltip.hidden = true
      this.cursor.classList.add("hidden")
    }
    this.select = (event, announce = false) => {
      const matrix = this.surface.getScreenCTM()
      if (!matrix) return
      const point = this.surface.createSVGPoint()
      point.x = event.clientX
      point.y = event.clientY
      const x = point.matrixTransform(matrix.inverse()).x
      this.show(Math.round((x - 90) / this.plotWidth * (this.samples.length - 1)), announce)
    }
    this.onMove = event => {
      if (event.pointerType !== "touch" && this.surface.contains(event.target)) this.select(event)
    }
    this.onClick = event => {
      if (!this.surface.contains(event.target)) return
      this.select(event, true)
      this.surface.focus({preventScroll: true})
    }
    this.onFocus = event => {
      if (event.target === this.surface) this.show(this.index ?? this.samples.length - 1, true)
    }
    this.onLeave = () => { if (document.activeElement !== this.surface) this.hide() }
    this.onBlur = () => this.hide()
    this.onKey = event => {
      if (event.target !== this.surface) return
      const current = this.index ?? this.samples.length - 1
      let next
      switch (event.key) {
        case "ArrowLeft": next = current - 1; break
        case "ArrowRight": next = current + 1; break
        case "Home": next = 0; break
        case "End": next = this.samples.length - 1; break
        case "Escape": event.preventDefault(); this.hide(); return
        default: return
      }
      event.preventDefault()
      this.show(next, true)
    }
    this.read()
    this.layout()
    this.observer = new ResizeObserver(() => this.layout())
    this.observer.observe(this.surface)
    this.el.addEventListener("pointermove", this.onMove)
    this.el.addEventListener("pointerleave", this.onLeave)
    this.el.addEventListener("click", this.onClick)
    this.el.addEventListener("focusin", this.onFocus)
    this.el.addEventListener("focusout", this.onBlur)
    this.el.addEventListener("keydown", this.onKey)
  },
  updated() {
    this.read()
    this.index = null
    this.width = null
    this.layout()
    this.hide()
  },
  destroyed() {
    this.observer.disconnect()
    this.el.removeEventListener("pointermove", this.onMove)
    this.el.removeEventListener("pointerleave", this.onLeave)
    this.el.removeEventListener("click", this.onClick)
    this.el.removeEventListener("focusin", this.onFocus)
    this.el.removeEventListener("focusout", this.onBlur)
    this.el.removeEventListener("keydown", this.onKey)
  }
}

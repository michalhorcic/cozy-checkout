// Search only the address at the caret so manually entered recipients survive selection.
export function recipientToken(value, caret = value.length) {
  const start = Math.max(value.lastIndexOf(",", caret - 1), value.lastIndexOf(";", caret - 1)) + 1
  const next = value.slice(caret).search(/[,;]/)
  const end = next < 0 ? value.length : caret + next
  return {start, end, query: value.slice(start, end).trim()}
}

export function replaceRecipient(value, token, email) {
  const space = value.slice(token.start, token.end).match(/^\s*/)[0]
  const replacement = space + email
  return {
    value: value.slice(0, token.start) + replacement + value.slice(token.end),
    caret: token.start + replacement.length
  }
}

export const MailRecipients = {
  mounted() {
    this.input = this.el.querySelector("input")
    this.list = this.el.querySelector("[data-recipient-options]")
    this.status = this.el.querySelector("[data-recipient-status]")
    this.request = 0
    this.matches = []
    this.active = -1
    this.search = () => {
      this.close()
      const request = this.request
      const value = this.input.value
      const caret = this.input.selectionStart ?? value.length
      const token = recipientToken(value, caret)
      if (token.query.length < 3 || token.query.length > 200) return
      this.timer = setTimeout(() => {
        this.pushEventTo(this.el, "search-recipients", {query: token.query}, ({matches}) => {
          if (request !== this.request || document.activeElement !== this.input ||
              this.input.value !== value || this.input.selectionStart !== caret) return
          this.token = token
          this.matches = matches
          this.list.replaceChildren()
          matches.forEach((match, index) => {
            const option = document.createElement("div")
            option.id = `${this.list.id}-${index}`
            option.setAttribute("role", "option")
            option.setAttribute("aria-selected", "false")
            option.dataset.index = index
            option.className = "cursor-pointer rounded px-3 py-2 text-sm hover:bg-secondary-100"
            option.textContent = `${match.name} · ${match.email}`
            this.list.append(option)
          })
          this.list.className = "max-h-60 overflow-y-auto rounded-lg border border-secondary-200 bg-white shadow-lg mb-2"
          this.list.hidden = matches.length === 0
          this.input.setAttribute("aria-expanded", String(matches.length > 0))
          this.status.textContent = matches.length ? "" : "Žádný host nenalezen. Adresu můžete zadat ručně."
        })
      }, 200)
    }
    this.select = index => {
      const match = this.matches[index]
      if (!match) return
      const result = replaceRecipient(this.input.value, this.token, match.email)
      this.input.value = result.value
      this.input.focus()
      this.input.setSelectionRange(result.caret, result.caret)
      this.input.dispatchEvent(new Event("input", {bubbles: true}))
      this.close()
    }
    this.keydown = event => {
      if (event.key === "Escape") this.close()
      if (this.list.hidden || event.isComposing) return
      if (["ArrowDown", "ArrowUp"].includes(event.key)) {
        event.preventDefault()
        const step = event.key === "ArrowDown" ? 1 : -1
        this.active = (this.active + step + this.matches.length) % this.matches.length
        Array.from(this.list.children).forEach((option, index) => {
          const selected = index === this.active
          option.setAttribute("aria-selected", String(selected))
          option.classList.toggle("bg-secondary-100", selected)
          if (selected) {
            this.input.setAttribute("aria-activedescendant", option.id)
            option.scrollIntoView({block: "nearest"})
          }
        })
      } else if (event.key === "Enter") {
        // Enter in an open suggestion list must never submit the mail form.
        event.preventDefault()
        if (this.active >= 0) this.select(this.active)
      }
    }
    this.pointerdown = event => {
      const option = event.target.closest("[data-index]")
      if (!option) return
      event.preventDefault()
      this.select(Number(option.dataset.index))
    }
    this.blur = () => this.close()
    this.caretMoved = event => {
      if (["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)) this.search()
    }
    this.input.addEventListener("input", this.search)
    this.input.addEventListener("click", this.search)
    this.input.addEventListener("focus", this.search)
    this.input.addEventListener("keydown", this.keydown)
    this.input.addEventListener("keyup", this.caretMoved)
    this.input.addEventListener("blur", this.blur)
    this.list.addEventListener("pointerdown", this.pointerdown)
  },
  updated() {
    this.input.setAttribute("aria-expanded", String(!this.list.hidden))
    if (!this.list.hidden && this.active >= 0) {
      this.input.setAttribute("aria-activedescendant", this.list.children[this.active].id)
    }
  },
  close() {
    clearTimeout(this.timer)
    this.request++
    this.matches = []
    this.active = -1
    this.list.hidden = true
    this.status.textContent = ""
    this.input.setAttribute("aria-expanded", "false")
    this.input.removeAttribute("aria-activedescendant")
  },
  disconnected() { this.close() },
  destroyed() {
    this.close()
    this.input.removeEventListener("input", this.search)
    this.input.removeEventListener("click", this.search)
    this.input.removeEventListener("focus", this.search)
    this.input.removeEventListener("keydown", this.keydown)
    this.input.removeEventListener("keyup", this.caretMoved)
    this.input.removeEventListener("blur", this.blur)
    this.list.removeEventListener("pointerdown", this.pointerdown)
  }
}

// A check belongs to an exact calculation, range and group, never to an ingredient alone.
export const ShoppingChecklist = {
  mounted() {
    this.memory = {}
    this.hideChecked = false
    this.onChange = event => {
      const input = event.target.closest('[data-shopping-check]')
      if (!input) return
      const checks = this.readChecks()
      if (input.checked) checks[input.dataset.shoppingCheck] = input.dataset.fingerprint
      else delete checks[input.dataset.shoppingCheck]
      this.writeChecks(checks)
      this.reconcile()
    }
    this.creationToken = this.el.dataset.creationToken
    this.onSave = () => this.pushEvent('save_list', {checks: this.readChecks(), creation_token: this.creationToken})
    this.saveHost = this.el.closest('#kitchen-shopping-page')
    this.saveHost?.addEventListener('shopping-save', this.onSave)
    this.onClick = event => {
      if (!event.target.closest('[data-hide-checked]')) return
      this.hideChecked = !this.hideChecked
      this.reconcile()
    }
    this.el.addEventListener('change', this.onChange)
    this.el.addEventListener('click', this.onClick)
    this.reconcile()
  },
  updated() { this.reconcile() },
  destroyed() {
    this.el.removeEventListener('change', this.onChange)
    this.el.removeEventListener('click', this.onClick)
    this.saveHost?.removeEventListener('shopping-save', this.onSave)
  },
  key() { return `cozy:kitchen-shopping:v1:${this.el.dataset.scope}` },
  readChecks() {
    return this.memory[this.key()] || {}
  },
  writeChecks(checks) {
    this.memory[this.key()] = checks
  },
  reconcile() {
    if (this.scope !== this.el.dataset.scope) this.hideChecked = false
    this.scope = this.el.dataset.scope
    const signatures = JSON.parse(this.el.dataset.signatures || '{}')
    const stored = this.readChecks()
    const checks = Object.fromEntries(Object.entries(stored).filter(([id, signature]) => signatures[id] === signature))
    this.writeChecks(checks)
    this.el.querySelectorAll('[data-print-unchecked]').forEach(link => {
      const url = new URL(link.href)
      url.searchParams.set('checked', JSON.stringify(checks))
      link.href = url.href
    })
    this.el.querySelectorAll('[data-shopping-check]').forEach(input => {
      const checked = checks[input.dataset.shoppingCheck] === input.dataset.fingerprint
      input.checked = checked
      const row = input.closest('[data-shopping-row]')
      row.dataset.checked = checked ? 'true' : 'false'
      row.hidden = this.hideChecked && checked
    })
    this.el.querySelectorAll('[data-checked-count]').forEach(el => { el.textContent = Object.keys(checks).length })
    this.el.querySelectorAll('[data-hide-checked]').forEach(button => {
      button.setAttribute('aria-pressed', this.hideChecked ? 'true' : 'false')
      button.textContent = this.hideChecked ? 'Zobrazit i odškrtnuté' : 'Skrýt odškrtnuté'
    })
    const rows = [...this.el.querySelectorAll('[data-shopping-row]')]
    const done = this.el.querySelector('[data-all-checked]')
    if (done) done.hidden = !(rows.length > 0 && rows.every(row => row.hidden))
  }
}

// Recipe exclusions apply to every range, including the dedicated print view.
export const ShoppingExclusions = {
  mounted() {
    this.onSaveClick = event => {
      if (event.target.closest('[data-save-shopping-list]')) this.el.dispatchEvent(new CustomEvent('shopping-save'))
    }
    this.el.addEventListener('click', this.onSaveClick)
    this.storageKey = 'cozy:kitchen-shopping:excluded-recipes:v1'
    this.restoreExclusions()
    this.handleEvent('shopping-exclusions-saved', ({ids}) => {
      try { localStorage.setItem(this.storageKey, JSON.stringify(ids)) } catch { /* usable without storage */ }
    })
    this.onRecipeSearch = event => {
      if (!event.target.matches('[data-recipe-search]')) return
      this.filterRecipes()
    }
    this.el.addEventListener('input', this.onRecipeSearch)
  },
  reconnected() { this.restoreExclusions() },
  restoreExclusions() {
    let ids = []
    try {
      const stored = JSON.parse(localStorage.getItem(this.storageKey) || '[]')
      if (Array.isArray(stored)) ids = stored.filter(id => typeof id === 'string')
    } catch { /* usable without storage */ }
    this.pushEvent('restore_excluded_recipes', {ids})
  },
  updated() { this.filterRecipes() },
  filterRecipes() {
    // Print is a disconnected snapshot; send recipe exclusions with the URL
    // instead of relying on a LiveView hook inside the new window.
    this.el.querySelectorAll('[data-shopping-print]').forEach(link => {
      const url = new URL(link.href)
      url.searchParams.set('excluded', this.el.dataset.excludedRecipes || '[]')
      link.href = url.href
    })
    const query = (this.el.querySelector('[data-recipe-search]')?.value || '')
      .normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
    this.el.querySelectorAll('[data-recipe-option]').forEach(option => {
      option.style.display = option.dataset.recipeOption.includes(query) ? '' : 'none'
    })
  },
  destroyed() {
    this.el.removeEventListener('input', this.onRecipeSearch)
    this.el.removeEventListener('click', this.onSaveClick)
  }
}

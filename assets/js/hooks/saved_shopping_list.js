// Bring the saved row back into view after its inline form closes.
export const SavedShoppingList = {
  mounted() {
    this.handleEvent('shopping-item-saved', ({id}) => {
      const row = this.el.querySelector(`#saved-item-${id}`)
      if (!row) return
      row.focus({preventScroll: true})
      row.scrollIntoView({block: 'nearest'})
    })
  }
}

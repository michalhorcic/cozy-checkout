// Call print synchronously from the native click to preserve Safari user activation.
export const RecipePrint = {
  mounted() {
    this.printRecipe = () => {
      if (!this.el.disabled) window.print()
    }
    this.el.addEventListener("click", this.printRecipe)
  },
  destroyed() {
    this.el.removeEventListener("click", this.printRecipe)
  }
}

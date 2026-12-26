import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

const source = await readFile(new URL('../../assets/js/hooks/recipe_print.js', import.meta.url), 'utf8')
const {RecipePrint} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)

test('native click prints synchronously, respects disabled state and cleans up on navigation', () => {
  const previousWindow = globalThis.window
  let clicks = 0
  let inClick = false
  globalThis.window = {print() {
    assert.equal(inClick, true, 'print must retain the native user activation')
    clicks++
  }}
  try {
    const button = new EventTarget()
    button.disabled = false
    const hook = {el: button}
    const click = () => {
      inClick = true
      button.dispatchEvent(new Event('click'))
      inClick = false
    }
    RecipePrint.mounted.call(hook)
    click()
    assert.equal(clicks, 1)
    button.disabled = true
    click()
    assert.equal(clicks, 1)
    button.disabled = false
    RecipePrint.destroyed.call(hook)
    click()
    assert.equal(clicks, 1)
    RecipePrint.mounted.call(hook)
    click()
    assert.equal(clicks, 2)
    RecipePrint.destroyed.call(hook)
  } finally {
    globalThis.window = previousWindow
  }
})

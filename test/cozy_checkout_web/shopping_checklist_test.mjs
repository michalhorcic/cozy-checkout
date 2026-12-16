import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

const source = await readFile(new URL('../../assets/js/hooks/shopping_checklist.js', import.meta.url), 'utf8')
const {ShoppingChecklist} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)

function checklist() {
  const link = {href: 'https://example.test/admin/kitchen-shopping/print?from=2027-01-08&booking=group-a&mode=Sezona&unchecked=true'}
  const row = {dataset: {}, hidden: false}
  const input = {
    dataset: {shoppingCheck: 'flour', fingerprint: 'calculation-a'},
    checked: false,
    closest: () => row
  }
  const count = {}
  const el = {
    dataset: {scope: 'week:group-a', signatures: JSON.stringify({flour: 'calculation-a'})},
    addEventListener() {}, removeEventListener() {},
    querySelector: () => null,
    querySelectorAll: selector => ({
      '[data-print-unchecked]': [link],
      '[data-shopping-check]': [input],
      '[data-checked-count]': [count],
      '[data-hide-checked]': [],
      '[data-shopping-row]': [row]
    })[selector]
  }
  const hook = {...ShoppingChecklist, el}
  hook.mounted()
  return {hook, link, input, row, count, toggle(checked) {
    input.checked = checked
    hook.onChange({target: {closest: () => input}})
  }}
}

test('print captures checks, preserves filters and allows unchecking again', () => {
  const c = checklist()
  c.toggle(true)
  const snapshot = c.link.href
  const url = new URL(snapshot)
  assert.deepEqual(JSON.parse(url.searchParams.get('checked')), {flour: 'calculation-a'})
  assert.equal(url.searchParams.get('mode'), 'Sezona')
  assert.equal(url.searchParams.get('booking'), 'group-a')
  assert.equal(c.count.textContent, 1)
  c.hook.onClick({target: {closest: () => ({})}})
  assert.equal(c.row.hidden, true)
  c.toggle(false)
  assert.equal(c.row.hidden, false)
  assert.deepEqual(JSON.parse(new URL(c.link.href).searchParams.get('checked')), {})
  assert.deepEqual(JSON.parse(new URL(snapshot).searchParams.get('checked')), {flour: 'calculation-a'})
})

test('checks survive patches, stay scoped and expire with changed calculations or a new page', () => {
  const c = checklist()
  c.toggle(true)
  c.hook.updated()
  assert.equal(c.input.checked, true)
  c.hook.el.dataset.scope = 'week:group-b'
  c.hook.updated()
  assert.equal(c.input.checked, false)
  c.hook.el.dataset.scope = 'week:group-a'
  c.hook.updated()
  assert.equal(c.input.checked, true)
  assert.equal(checklist().input.checked, false)
  c.hook.el.dataset.signatures = JSON.stringify({flour: 'calculation-b'})
  c.input.dataset.fingerprint = 'calculation-b'
  c.hook.updated()
  assert.equal(c.input.checked, false)
  assert.deepEqual(JSON.parse(new URL(c.link.href).searchParams.get('checked')), {})
})

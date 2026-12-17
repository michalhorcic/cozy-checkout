import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

const source = await readFile(new URL('../../assets/js/hooks/shopping_checklist.js', import.meta.url), 'utf8')
const {ShoppingChecklist, ShoppingExclusions} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)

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
    dataset: {creationToken: 'creation-token', scope: 'week:group-a', signatures: JSON.stringify({flour: 'calculation-a'})},
    closest: () => ({addEventListener() {}, removeEventListener() {}}),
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

test('all print links capture recipe exclusions without losing checks or filters', () => {
  const links = [
    {href: 'https://example.test/admin/kitchen-shopping/print?from=2027-01-08'},
    {href: 'https://example.test/admin/kitchen-shopping/print?category=Dry&unchecked=true&checked=%7B%22flour%22%3A%22signature%22%7D'}
  ]
  const hook = {...ShoppingExclusions, el: {
    dataset: {excludedRecipes: JSON.stringify(['recipe-a'])},
    querySelector: () => null,
    querySelectorAll: selector => selector === '[data-shopping-print]' ? links : []
  }}
  hook.updated()
  for (const link of links) {
    assert.deepEqual(JSON.parse(new URL(link.href).searchParams.get('excluded')), ['recipe-a'])
  }
  const filtered = new URL(links[1].href)
  assert.equal(filtered.searchParams.get('category'), 'Dry')
  assert.deepEqual(JSON.parse(filtered.searchParams.get('checked')), {flour: 'signature'})
  hook.el.dataset.excludedRecipes = '[]'
  hook.updated()
  assert.deepEqual(JSON.parse(new URL(links[0].href).searchParams.get('excluded')), [])
})

test('saving carries only valid checks and does not depend on visible rows', () => {
  const c = checklist()
  c.toggle(true)
  let saved
  c.hook.pushEvent = (name, payload) => { saved = {name, payload} }
  c.hook.onSave()
  assert.deepEqual(saved, {name: 'save_list', payload: {checks: {flour: 'calculation-a'}, creation_token: 'creation-token'}})
  c.hook.el.dataset.signatures = JSON.stringify({flour: 'changed'})
  c.hook.updated()
  c.hook.onSave()
  assert.deepEqual(saved.payload.checks, {})
})

test('creation retry keeps the original token across server patches', () => {
  const c = checklist()
  c.hook.el.dataset.creationToken = 'new-server-mount-token'
  c.hook.updated()
  let payload
  c.hook.pushEvent = (_name, value) => { payload = value }
  c.hook.onSave()
  assert.equal(payload.creation_token, 'creation-token')
})

test('removing the checklist releases its save listener even after DOM detachment', () => {
  const c = checklist()
  let removed = false
  c.hook.saveHost = {removeEventListener(name, callback) {
    removed = name === 'shopping-save' && callback === c.hook.onSave
  }}
  c.hook.el.closest = () => null
  c.hook.destroyed()
  assert.equal(removed, true)
})

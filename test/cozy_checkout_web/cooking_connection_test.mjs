import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'
const importSource = async path => {
  const source = await readFile(new URL(path, import.meta.url), 'utf8')
  return import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
}
const {createCookingDevice} = await importSource('../../assets/js/hooks/cooking_workspace.js')
const {initPageProgress} = await importSource('../../assets/js/page_progress.js')
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/

test('LiveView connect identity works on HTTP without crypto.randomUUID', () => {
  const values = new Map()
  const environment = {crypto: {getRandomValues(bytes) { bytes.fill(23); return bytes }}, sessionStorage: {
    getItem: key => values.get(key), setItem: (key, value) => values.set(key, value)
  }}
  const resolve = createCookingDevice(environment)
  assert.match(resolve(), uuid)
  assert.equal(resolve(), resolve())
  assert.equal(createCookingDevice(environment)(), resolve())
})

test('blocked storage keeps the same controller across reconnects', () => {
  const environment = {crypto: {randomUUID: () => 'browser-id'}, get sessionStorage() { throw new Error('denied') }}
  const resolve = createCookingDevice(environment)
  assert.equal(resolve(), 'browser-id')
  assert.equal(resolve(), 'browser-id')
})

test('storage write failures and unavailable Web Crypto cannot prevent joining', () => {
  const environment = {sessionStorage: {getItem: () => null, setItem() { throw new Error('denied') }}}
  const resolve = createCookingDevice(environment)
  assert.match(resolve(), uuid)
  assert.equal(resolve(), resolve())
  const broken = createCookingDevice({crypto: {randomUUID() { throw new Error('denied') }, getRandomValues() { throw new Error('denied') }}})
  assert.match(broken(), uuid)
})

function progress() {
  const events = new Map()
  let visible = false
  let close, error
  initPageProgress({show() { visible = true }, hide() { visible = false }}, {
    onClose(fn) { close = fn }, onError(fn) { error = fn }
  }, {addEventListener(name, fn) { events.set(name, fn) }})
  return {event: (name, detail) => events.get(`phx:page-loading-${name}`)({detail}), visible: () => visible, close: () => close(), error: () => error()}
}

test('connection errors do not leave the loading bar running indefinitely', () => {
  const p = progress()
  p.event('start', {kind: 'initial', to: '/admin/bookings'})
  assert.equal(p.visible(), true)
  p.event('start', {kind: 'error', to: '/admin/bookings'})
  assert.equal(p.visible(), false)
  p.event('start', {kind: 'initial', to: '/admin/bookings'})
  p.event('stop', {kind: 'initial', to: '/admin/bookings'})
  assert.equal(p.visible(), false)
})

test('overlapping submits finish only after all matching replies', () => {
  const p = progress(), first = {}, second = {}
  p.event('start', {kind: 'element', target: first})
  p.event('start', {kind: 'element', target: second})
  p.event('stop', {kind: 'element', target: first})
  assert.equal(p.visible(), true)
  p.event('stop', {kind: 'element', target: second})
  assert.equal(p.visible(), false)
  p.event('start', {kind: 'patch', to: '/admin/bookings'})
  p.close()
  assert.equal(p.visible(), false)
  p.event('start', {kind: 'redirect', to: '/admin/recipes'})
  p.error()
  assert.equal(p.visible(), false)
})

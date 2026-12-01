import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

const source = await readFile(new URL('../../assets/js/scroll_lock.js', import.meta.url), 'utf8')
const {ScrollLockManager} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)

function browser() {
  const classes = new Set()
  const events = new Map()
  let notifyRemoval
  const document = {
    body: {style: {overflow: 'auto'}},
    documentElement: {
      classList: {
        toggle(name, enabled) { enabled ? classes.add(name) : classes.delete(name) }
      }
    }
  }
  const window = {
    addEventListener(name, callback) { events.set(name, callback) },
    MutationObserver: class {
      constructor(callback) { notifyRemoval = callback }
      observe(target, options) {
        assert.equal(target, document.body)
        assert.deepEqual(options, {childList: true, subtree: true})
      }
    }
  }
  const manager = new ScrollLockManager(document, window)
  return {
    manager, document,
    owner: id => ({id, isConnected: true}),
    locked: () => classes.has('cozy-scroll-locked'),
    event: (name, target) => events.get(name)({target}),
    removed: () => notifyRemoval()
  }
}

test('closing an inner modal keeps the outer modal locked', () => {
  const b = browser()
  const outer = b.owner('reservation'), inner = b.owner('new-guest')
  b.event('cozy:scroll-lock', outer)
  b.event('cozy:scroll-lock', inner)
  b.event('cozy:scroll-unlock', inner)
  assert.equal(b.locked(), true)
  b.event('cozy:scroll-unlock', outer)
  assert.equal(b.locked(), false)
})

test('closing the outer overlay first preserves another active owner', () => {
  const b = browser()
  const panel = b.owner('panel'), dialog = b.owner('dialog')
  b.manager.lock(panel)
  b.manager.lock(dialog)
  b.manager.unlock(panel)
  assert.equal(b.locked(), true)
  b.manager.unlock(dialog)
  assert.equal(b.locked(), false)
})

test('duplicate open and close notifications never strand or steal a lock', () => {
  const b = browser()
  const owner = b.owner('dialog'), other = b.owner('other')
  for (let i = 0; i < 10; i++) {
    b.manager.lock(owner)
    b.manager.lock(owner)
    b.manager.unlock(owner)
    assert.equal(b.locked(), false)
  }
  b.manager.lock(other)
  b.manager.unlock(owner)
  assert.equal(b.locked(), true)
})

test('removing a parent without child phx-remove releases all orphaned locks', () => {
  const b = browser()
  const outer = b.owner('outer'), inner = b.owner('inner')
  b.manager.lock(outer)
  b.manager.lock(inner)
  outer.isConnected = inner.isConnected = false
  b.removed()
  assert.equal(b.locked(), false)
})

test('removing one modal preserves a surviving modal and ignores detached mounts', () => {
  const b = browser()
  const removed = b.owner('removed'), active = b.owner('active')
  b.manager.lock(removed)
  b.manager.lock(active)
  removed.isConnected = false
  b.removed()
  b.manager.unlock(active)
  b.manager.lock(removed)
  assert.equal(b.locked(), false)
})

test('a stale close cannot unlock a replacement element with the same id', () => {
  const b = browser()
  const old = b.owner('dialog'), replacement = b.owner('dialog')
  b.manager.lock(old)
  old.isConnected = false
  b.manager.lock(replacement)
  b.manager.unlock(old)
  assert.equal(b.locked(), true)
  b.manager.unlock(replacement)
  assert.equal(b.locked(), false)
})

test('navigation and history restoration reconcile owners without resetting live dialogs', () => {
  const b = browser()
  const owner = b.owner('dialog')
  b.manager.lock(owner)
  b.event('phx:page-loading-stop')
  assert.equal(b.locked(), true)
  owner.isConnected = false
  b.event('pageshow')
  assert.equal(b.locked(), false)
})

test('locking leaves original page styles untouched', () => {
  const b = browser()
  const owner = b.owner('dialog')
  b.manager.lock(owner)
  assert.equal(b.document.body.style.overflow, 'auto')
  b.document.body.style.overflow = 'scroll'
  b.manager.unlock(owner)
  assert.equal(b.document.body.style.overflow, 'scroll')
})

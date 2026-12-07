import test from 'node:test'
import assert from 'node:assert/strict'
import {MailRichText} from '../../assets/js/hooks/mail_rich_text.js'

function editor({sequence = 3, edited = false} = {}) {
  const input = {value: '<p>Local text</p>'}
  const replacements = []
  const state = {
    sequence,
    edited,
    revision: '0',
    recovery: '0',
    html: input.value,
    el: {
      dataset: {sequence: String(sequence), revision: '0', recovery: '0'},
      querySelector: () => input
    },
    editor: {commands: {setContent(html, options) {
      assert.deepEqual(options, {emitUpdate: false})
      state.html = html
      replacements.push(html)
    }}},
    sync() { input.value = this.html },
    updateStatus() {}
  }
  return {state, input, replacements}
}

// Model a LiveView patch whose metadata arrives while an in-flight form input
// still retains its local value. The incoming server tree has the new content.
function patch(state, html, dataset = {}) {
  const incoming = {
    dataset: {...state.el.dataset, ...dataset},
    querySelector: () => ({value: html})
  }
  MailRichText.beforeUpdate?.call(state, incoming)
  state.el.dataset = incoming.dataset
  MailRichText.updated.call(state)
}

test('explicit replacement uses server HTML even when the textarea is still locked', () => {
  const {state, input, replacements} = editor()
  patch(state, '<p>New shared signature</p>', {revision: '1'})
  assert.deepEqual(replacements, ['<p>New shared signature</p>'])
  assert.equal(input.value, '<p>New shared signature</p>')
})

test('ordinary save acknowledgements preserve local content and editor history', () => {
  const {state, input, replacements} = editor()
  patch(state, '<p>Earlier saved text</p>')
  assert.deepEqual(replacements, [])
  assert.equal(input.value, '<p>Local text</p>')
})

test('a delayed replacement cannot overwrite typing newer than the submitted sequence', () => {
  const {state, input, replacements} = editor({sequence: 4, edited: true})
  patch(state, '<p>Shared signature</p>', {revision: '1', sequence: '3'})
  patch(state, '<p>Later save acknowledgement</p>', {sequence: '4'})
  assert.deepEqual(replacements, [])
  assert.equal(input.value, '<p>Local text</p>')
})

test('recovery uses incoming HTML and sequence before the form input is restored', () => {
  const {state, input, replacements} = editor()
  patch(state, '<p>Recovered text</p>', {recovery: '1', sequence: '8'})
  assert.deepEqual(replacements, ['<p>Recovered text</p>'])
  assert.equal(input.value, '<p>Recovered text</p>')
  assert.equal(state.sequence, 8)
})

test('recovery preserves edits made since the hook mounted', () => {
  const {state, input, replacements} = editor({edited: true})
  patch(state, '<p>Recovered text</p>', {recovery: '1', sequence: '2'})
  assert.deepEqual(replacements, [])
  assert.equal(input.value, '<p>Local text</p>')
})

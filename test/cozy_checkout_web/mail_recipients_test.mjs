import test from 'node:test'
import assert from 'node:assert/strict'
import {recipientToken, replaceRecipient} from '../../assets/js/hooks/mail_recipients.js'

test('selection replaces the current name and preserves manually entered addresses', () => {
  const value = 'manual@example.cz, Jana; later@example.cz'
  const token = recipientToken(value, value.indexOf(';'))
  assert.equal(token.query, 'Jana')
  const result = replaceRecipient(value, token, 'jana@example.cz')
  assert.equal(result.value, 'manual@example.cz, jana@example.cz; later@example.cz')
  assert.equal(result.caret, result.value.indexOf(';'))
})

test('a recipient can be selected in the first field or after a separator', () => {
  assert.deepEqual(replaceRecipient('Jan', recipientToken('Jan'), 'jan@example.cz'), {
    value: 'jan@example.cz', caret: 14
  })
  const value = 'manual@example.cz;  Jan'
  assert.equal(replaceRecipient(value, recipientToken(value), 'jan@example.cz').value,
    'manual@example.cz;  jan@example.cz')
})

test('an empty trailing recipient does not search the previous address', () => {
  assert.equal(recipientToken('manual@example.cz, ').query, '')
})

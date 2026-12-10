import test from 'node:test';
import assert from 'node:assert/strict';
import { AUTO_TIME_DEFAULTS, autoDuration, autoTimeConfig } from '../public/autotime.js';

const q = (text, options) => ({ text, options });

test('automatic time limits use the words in the question and choices', () => {
  // 5 + 28 words: 10 + 33 × 0.4 = 23.2 → 25.
  assert.equal(autoDuration(q('Siapa yang membangun bahtera itu?', ['satu dua tiga empat lima six tujuh', 'a b c d e f g', 'a b c d e f g', 'a b c d e f g'])), 25);
  // 6 + 8 words: 15.6 → 20; whole-second rounding keeps 16.
  const short = q('Aku __________ kepada Allahku setiap kali', ['mengucap syukur', 'memuji Tuhan', 'berdoa selalu', 'berterima kasih']);
  assert.equal(autoDuration(short), 20);
  assert.equal(autoDuration(short, { ...AUTO_TIME_DEFAULTS, roundTo: 1 }), 16);
  // An exact multiple is not rounded up again: 10 + 25 × 0.4 = 20.
  assert.equal(autoDuration(q(Array(25).fill('kata').join(' '), [])), 20);
  // Kept within min and max.
  assert.equal(autoDuration(q('Ya?', ['a', 'b'])), 15);
  assert.equal(autoDuration(q('Ya?', ['a', 'b']), { ...AUTO_TIME_DEFAULTS, base: 0, roundTo: 1 }), 10);
  assert.equal(autoDuration(q(Array(500).fill('kata').join(' '), [])), 60);
});

test('automatic time settings come from AUTO_TIME_* variables with defaults', () => {
  assert.deepEqual(autoTimeConfig({}), AUTO_TIME_DEFAULTS);
  assert.deepEqual(autoTimeConfig({ AUTO_TIME_BASE: '5', AUTO_TIME_PER_QUESTION_WORD: '0.5', AUTO_TIME_PER_OPTION_WORD: '0.3', AUTO_TIME_ROUND_TO: '1', AUTO_TIME_MIN: '15', AUTO_TIME_MAX: '90' }),
    { base: 5, perQuestionWord: 0.5, perOptionWord: 0.3, roundTo: 1, min: 15, max: 90 });
  assert.equal(autoTimeConfig({ AUTO_TIME_BASE: '' }).base, 10);
  for (const env of [{ AUTO_TIME_BASE: 'ten' }, { AUTO_TIME_ROUND_TO: '0' }, { AUTO_TIME_ROUND_TO: '2.5' }, { AUTO_TIME_MAX: '301' }, { AUTO_TIME_PER_OPTION_WORD: '-1' }, { AUTO_TIME_MIN: '40', AUTO_TIME_MAX: '30' }]) {
    assert.throws(() => autoTimeConfig(env), /AUTO_TIME_/);
  }
});

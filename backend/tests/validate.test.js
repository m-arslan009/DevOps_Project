const {
  DONE_ERROR,
  TITLE_ERROR,
  normalizeTitle,
  parseDone,
  parseTaskId,
} = require('../src/validate');

describe('normalizeTitle', () => {
  test('trims a usable title', () => {
    expect(normalizeTitle('  Read chapter 2  ')).toEqual({
      ok: true,
      title: 'Read chapter 2',
    });
  });

  test('accepts a title of exactly 200 characters', () => {
    const title = 'a'.repeat(200);
    expect(normalizeTitle(title)).toEqual({ ok: true, title });
  });

  test('rejects empty, overlong, and non-string titles', () => {
    expect(normalizeTitle('   ')).toEqual({ ok: false, error: TITLE_ERROR });
    expect(normalizeTitle('a'.repeat(201))).toEqual({ ok: false, error: TITLE_ERROR });
    expect(normalizeTitle(12)).toEqual({ ok: false, error: TITLE_ERROR });
    expect(normalizeTitle(null)).toEqual({ ok: false, error: TITLE_ERROR });
  });
});

describe('parseTaskId', () => {
  test('accepts a positive integer string', () => {
    expect(parseTaskId('15')).toBe(15);
  });

  test('rejects an integer that is too large to be safe', () => {
    expect(parseTaskId('9'.repeat(20))).toBeNull();
  });

  test('rejects zero, fractions, and padded numbers', () => {
    expect(parseTaskId('0')).toBeNull();
    expect(parseTaskId('1.5')).toBeNull();
    expect(parseTaskId('01')).toBeNull();
    expect(parseTaskId('1e2')).toBeNull();
    expect(parseTaskId(4)).toBeNull();
  });
});

describe('parseDone', () => {
  test('accepts booleans only', () => {
    expect(parseDone(true)).toEqual({ ok: true, done: true });
    expect(parseDone(false)).toEqual({ ok: true, done: false });
    expect(parseDone('true')).toEqual({ ok: false, error: DONE_ERROR });
  });
});

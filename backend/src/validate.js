const TITLE_ERROR = 'Title is required (max 200 characters).';
const DONE_ERROR = 'Field "done" must be a boolean.';

function normalizeTitle(value) {
  if (typeof value !== 'string') {
    return { ok: false, error: TITLE_ERROR };
  }
  const title = value.trim();
  if (title.length === 0 || title.length > 200) {
    return { ok: false, error: TITLE_ERROR };
  }
  return { ok: true, title };
}

function parseTaskId(value) {
  if (typeof value !== 'string' || !/^[1-9][0-9]*$/.test(value)) {
    return null;
  }
  const id = Number(value);
  if (!Number.isSafeInteger(id)) {
    return null;
  }
  return id;
}

function parseDone(value) {
  if (typeof value !== 'boolean') {
    return { ok: false, error: DONE_ERROR };
  }
  return { ok: true, done: value };
}

module.exports = {
  TITLE_ERROR,
  DONE_ERROR,
  normalizeTitle,
  parseTaskId,
  parseDone,
};

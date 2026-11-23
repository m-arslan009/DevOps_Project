const CREATE_TASKS = `
CREATE TABLE IF NOT EXISTS tasks (
  id SERIAL PRIMARY KEY,
  title VARCHAR(200) NOT NULL,
  done BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
)`;

async function migrate(pool) {
  await pool.query(CREATE_TASKS);
}

async function waitForDatabase(pool, attempts = 30, delayMs = 2000) {
  let lastError = new Error('Database did not become ready.');
  for (let attempt = 1; attempt <= attempts; attempt += 1) {
    try {
      await pool.query('SELECT 1');
      return;
    } catch (err) {
      lastError = err;
      if (attempt === attempts) {
        break;
      }
      await new Promise((resolve) => {
        setTimeout(resolve, delayMs);
      });
    }
  }
  throw lastError;
}

module.exports = { CREATE_TASKS, migrate, waitForDatabase };

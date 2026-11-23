const { CREATE_TASKS, migrate, waitForDatabase } = require('../src/migrate');

describe('migrate', () => {
  test('creates the tasks table', async () => {
    const pool = { query: jest.fn().mockResolvedValue({ rows: [] }) };
    await migrate(pool);
    expect(pool.query).toHaveBeenCalledWith(CREATE_TASKS);
    expect(CREATE_TASKS).toMatch(/CREATE TABLE IF NOT EXISTS tasks/i);
  });
});

describe('waitForDatabase', () => {
  test('uses its default retry settings when the database is already up', async () => {
    const pool = { query: jest.fn().mockResolvedValue({ rows: [] }) };
    await waitForDatabase(pool);
    expect(pool.query).toHaveBeenCalledTimes(1);
  });

  test('returns when the first check succeeds', async () => {
    const pool = { query: jest.fn().mockResolvedValue({ rows: [{ '?column?': 1 }] }) };
    await waitForDatabase(pool, 3, 0);
    expect(pool.query).toHaveBeenCalledTimes(1);
  });

  test('retries and then throws the last error', async () => {
    const pool = { query: jest.fn().mockRejectedValue(new Error('still down')) };
    await expect(waitForDatabase(pool, 2, 0)).rejects.toThrow('still down');
    expect(pool.query).toHaveBeenCalledTimes(2);
  });
});

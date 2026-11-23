const { spawnSync } = require('child_process');
const fs = require('fs');
const path = require('path');

jest.mock('pg', () => {
  const query = jest.fn().mockResolvedValue({ rows: [], rowCount: 0 });
  const handlers = {};
  function Pool() {
    this.query = query;
    this.on = jest.fn((event, handler) => {
      handlers[event] = handler;
    });
  }
  Pool.query = query;
  Pool.handlers = handlers;
  return { Pool };
});

const { Pool } = require('pg');
const { buildPoolConfig, failStartup, start } = require('../src/server');

describe('buildPoolConfig', () => {
  test('defaults the host and port', () => {
    const config = buildPoolConfig({});
    expect(config.host).toBe('localhost');
    expect(config.port).toBe(5432);
  });

  test('leaves SSL off for the local database', () => {
    const config = buildPoolConfig({
      DB_HOST: 'db',
      DB_PORT: '5432',
      DB_USER: 'taskboard',
      DB_PASSWORD: 'secret',
      DB_NAME: 'taskboard',
    });
    expect(config.host).toBe('db');
    expect(config.port).toBe(5432);
    expect(config.ssl).toBeUndefined();
  });

  test('loads the RDS certificate bundle when SSL is requested', () => {
    const caPath = path.join(__dirname, '..', 'certs', 'rds-global-bundle.pem');
    const config = buildPoolConfig({
      DB_HOST: 'taskboard.example.rds.amazonaws.com',
      DB_USER: 'taskboard',
      DB_PASSWORD: 'secret',
      DB_NAME: 'taskboard',
      DB_SSL: 'true',
      DB_SSL_CA: caPath,
    });
    expect(config.ssl.rejectUnauthorized).toBe(true);
    expect(config.ssl.ca).toContain('BEGIN CERTIFICATE');
    expect(fs.existsSync(caPath)).toBe(true);
  });
});

describe('failStartup', () => {
  test('logs and exits', () => {
    const exit = jest.spyOn(process, 'exit').mockImplementation(() => {});
    failStartup(new Error('nope'));
    expect(exit).toHaveBeenCalledWith(1);
    exit.mockRestore();
  });
});

describe('start', () => {
  test('migrates and listens, and logs pool errors', async () => {
    const { server, pool } = await start({
      DB_HOST: 'db',
      DB_PORT: '5432',
      DB_USER: 'taskboard',
      DB_PASSWORD: 'secret',
      DB_NAME: 'taskboard',
      PORT: '0',
      APP_VERSION: '1.0.0',
      GIT_SHA: 'test',
    });

    expect(pool.query).toHaveBeenCalled();
    const address = server.address();
    expect(address.port).toBeGreaterThan(0);
    Pool.handlers.error(new Error('connection reset'));
    await new Promise((resolve, reject) => {
      server.close((err) => (err ? reject(err) : resolve()));
    });
  });

  test('the process exits when the database never becomes ready', () => {
    const result = spawnSync(process.execPath, ['src/server.js'], {
      cwd: path.join(__dirname, '..'),
      encoding: 'utf8',
      env: {
        ...process.env,
        DB_HOST: '127.0.0.1',
        DB_PORT: '1',
        DB_USER: 'taskboard',
        DB_PASSWORD: 'test-only',
        DB_NAME: 'taskboard',
        DB_WAIT_ATTEMPTS: '1',
        DB_WAIT_DELAY_MS: '0',
        PORT: '0',
      },
    });
    expect(result.status).toBe(1);
    expect(result.stderr + result.stdout).toMatch(/startup failed/);
  });
});

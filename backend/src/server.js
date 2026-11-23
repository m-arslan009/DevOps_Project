const fs = require('fs');
const path = require('path');
const { Pool } = require('pg');
const { createApp } = require('./app');
const { migrate, waitForDatabase } = require('./migrate');

function buildPoolConfig(env = process.env) {
  const config = {
    host: env.DB_HOST || 'localhost',
    port: Number(env.DB_PORT || 5432),
    user: env.DB_USER,
    password: env.DB_PASSWORD,
    database: env.DB_NAME,
    connectionTimeoutMillis: 3000,
  };

  if (env.DB_SSL === 'true') {
    const caPath =
      env.DB_SSL_CA || path.join(__dirname, '..', 'certs', 'rds-global-bundle.pem');
    config.ssl = {
      rejectUnauthorized: true,
      ca: fs.readFileSync(caPath, 'utf8'),
    };
  }

  return config;
}

async function start(env = process.env) {
  const pool = new Pool(buildPoolConfig(env));
  pool.on('error', (err) => {
    console.error(
      JSON.stringify({
        level: 'error',
        msg: 'database pool error',
        error: err.message,
      }),
    );
  });

  const attempts = Number(env.DB_WAIT_ATTEMPTS || 30);
  const delayMs = Number(env.DB_WAIT_DELAY_MS || 2000);
  await waitForDatabase(pool, attempts, delayMs);
  await migrate(pool);

  const app = createApp(pool, env);
  const port = Number(env.PORT || 3000);
  const server = await new Promise((resolve) => {
    const listening = app.listen(port, '0.0.0.0', () => resolve(listening));
  });

  console.log(JSON.stringify({ level: 'info', msg: 'listening', port }));
  return { server, pool };
}

function failStartup(err) {
  console.error(
    JSON.stringify({
      level: 'error',
      msg: 'startup failed',
      error: err.message,
    }),
  );
  process.exit(1);
}

/* v8 ignore next 3 */
if (require.main === module) {
  start().catch(failStartup);
}

module.exports = { buildPoolConfig, start, failStartup };

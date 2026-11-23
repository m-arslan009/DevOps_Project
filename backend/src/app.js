const express = require('express');
const helmet = require('helmet');
const { errorHandler } = require('./errors');
const { normalizeTitle, parseDone, parseTaskId } = require('./validate');

function asyncRoute(handler) {
  return function route(req, res, next) {
    Promise.resolve(handler(req, res, next)).catch(next);
  };
}

async function query(pool, text, params) {
  try {
    return await pool.query(text, params);
  } catch (err) {
    console.error(
      JSON.stringify({
        level: 'error',
        msg: 'database',
        error: err.message,
      }),
    );
    const wrapped = new Error('Database unavailable. Please try again.');
    wrapped.status = 503;
    throw wrapped;
  }
}

function createApp(pool, env = process.env) {
  const app = express();
  app.disable('x-powered-by');
  app.use(helmet());
  app.use(express.json({ limit: '16kb' }));

  app.use((req, res, next) => {
    const started = Date.now();
    res.on('finish', () => {
      console.log(
        JSON.stringify({
          level: 'info',
          msg: 'request',
          method: req.method,
          path: req.path,
          status: res.statusCode,
          ms: Date.now() - started,
        }),
      );
    });
    next();
  });

  function sendHealth(_req, res) {
    res.status(200).json({ status: 'ok', service: 'backend' });
  }

  app.get('/health', sendHealth);
  app.get('/api/health', sendHealth);

  app.get('/version', (_req, res) => {
    res.status(200).json({
      service: 'backend',
      version: env.APP_VERSION || 'dev',
      commit: env.GIT_SHA || 'dev',
    });
  });
  app.get('/api/version', (_req, res) => {
    res.status(200).json({
      service: 'backend',
      version: env.APP_VERSION || 'dev',
      commit: env.GIT_SHA || 'dev',
    });
  });

  app.get(
    '/ready',
    asyncRoute(async (_req, res) => {
      await query(pool, 'SELECT 1');
      res.status(200).json({ status: 'ok' });
    }),
  );

  app.get(
    '/api/tasks',
    asyncRoute(async (_req, res) => {
      const result = await query(
        pool,
        'SELECT id, title, done, created_at FROM tasks ORDER BY id',
      );
      res.status(200).json(result.rows);
    }),
  );

  app.post(
    '/api/tasks',
    asyncRoute(async (req, res) => {
      const title = normalizeTitle(req.body && req.body.title);
      if (!title.ok) {
        res.status(400).json({ error: title.error });
        return;
      }
      const result = await query(
        pool,
        'INSERT INTO tasks (title) VALUES ($1) RETURNING id, title, done, created_at',
        [title.title],
      );
      res.status(201).json(result.rows[0]);
    }),
  );

  app.patch(
    '/api/tasks/:id',
    asyncRoute(async (req, res) => {
      const id = parseTaskId(req.params.id);
      if (id === null) {
        res.status(400).json({ error: 'Invalid task id.' });
        return;
      }
      const done = parseDone(req.body && req.body.done);
      if (!done.ok) {
        res.status(400).json({ error: done.error });
        return;
      }
      const result = await query(
        pool,
        'UPDATE tasks SET done = $1 WHERE id = $2 RETURNING id, title, done, created_at',
        [done.done, id],
      );
      if (result.rowCount === 0) {
        res.status(404).json({ error: 'Task not found.' });
        return;
      }
      res.status(200).json(result.rows[0]);
    }),
  );

  app.delete(
    '/api/tasks/:id',
    asyncRoute(async (req, res) => {
      const id = parseTaskId(req.params.id);
      if (id === null) {
        res.status(400).json({ error: 'Invalid task id.' });
        return;
      }
      const result = await query(pool, 'DELETE FROM tasks WHERE id = $1', [id]);
      if (result.rowCount === 0) {
        res.status(404).json({ error: 'Task not found.' });
        return;
      }
      res.status(204).send();
    }),
  );

  app.use((_req, res) => {
    res.status(404).json({ error: 'Not found.' });
  });

  app.use(errorHandler);
  return app;
}

module.exports = { createApp, query };

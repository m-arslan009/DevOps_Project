const request = require('supertest');
const { createApp } = require('../src/app');

function appWith(query) {
  return createApp({ query }, { APP_VERSION: '1.0.0', GIT_SHA: 'abc123' });
}

describe('health and version', () => {
  const app = appWith(jest.fn());

  test('GET /health and /api/health do not touch the database', async () => {
    const health = await request(app).get('/health').expect(200);
    const apiHealth = await request(app).get('/api/health').expect(200);
    expect(health.body).toEqual({ status: 'ok', service: 'backend' });
    expect(apiHealth.body.service).toBe('backend');
  });

  test('GET /version uses dev when metadata is unset', async () => {
    const bare = createApp({ query: jest.fn() });
    const response = await request(bare).get('/version').expect(200);
    expect(response.body).toEqual({ service: 'backend', version: 'dev', commit: 'dev' });
  });

  test('GET /ready reports ok when the database answers', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [{ ok: 1 }], rowCount: 1 });
    const ready = await request(appWith(query)).get('/ready').expect(200);
    expect(ready.body).toEqual({ status: 'ok' });
  });

  test('GET /api/version reports the image metadata', async () => {
    const response = await request(app).get('/api/version').expect(200);
    expect(response.body).toEqual({
      service: 'backend',
      version: '1.0.0',
      commit: 'abc123',
    });
  });

  test('unknown routes return 404', async () => {
    const response = await request(app).get('/missing').expect(404);
    expect(response.body.error).toBe('Not found.');
  });
});

describe('tasks', () => {
  test('lists tasks', async () => {
    const rows = [{ id: 1, title: 'Write tests', done: false, created_at: 'now' }];
    const app = appWith(jest.fn().mockResolvedValue({ rows, rowCount: 1 }));
    const response = await request(app).get('/api/tasks').expect(200);
    expect(response.body).toEqual(rows);
  });

  test('creates a task', async () => {
    const created = { id: 3, title: 'Ship it', done: false, created_at: 'now' };
    const query = jest.fn().mockResolvedValue({ rows: [created], rowCount: 1 });
    const app = appWith(query);
    const response = await request(app)
      .post('/api/tasks')
      .send({ title: '  Ship it  ' })
      .expect(201);
    expect(response.body).toEqual(created);
    expect(query.mock.calls[0][1]).toEqual(['Ship it']);
  });

  test('rejects a missing title and a bad JSON body', async () => {
    const app = appWith(jest.fn());
    const missing = await request(app).post('/api/tasks').send({}).expect(400);
    expect(missing.body.error).toMatch(/Title/);

    const badJson = await request(app)
      .post('/api/tasks')
      .set('Content-Type', 'application/json')
      .send('{"title":')
      .expect(400);
    expect(badJson.body.error).toBe('Request body must be JSON.');
  });

  test('updates and deletes a task', async () => {
    const updated = { id: 4, title: 'Review', done: true, created_at: 'now' };
    const query = jest
      .fn()
      .mockResolvedValueOnce({ rows: [updated], rowCount: 1 })
      .mockResolvedValueOnce({ rows: [], rowCount: 1 });
    const app = appWith(query);

    const patched = await request(app)
      .patch('/api/tasks/4')
      .send({ done: true })
      .expect(200);
    expect(patched.body.done).toBe(true);

    await request(app).delete('/api/tasks/4').expect(204);
  });

  test('returns 400 for a bad id and 404 when the row is gone', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [], rowCount: 0 });
    const app = appWith(query);
    await request(app).patch('/api/tasks/nope').send({ done: true }).expect(400);
    await request(app).patch('/api/tasks/9').send({ done: 'yes' }).expect(400);
    await request(app).patch('/api/tasks/9').send({ done: false }).expect(404);
    await request(app).delete('/api/tasks/0').expect(400);
    await request(app).delete('/api/tasks/9').expect(404);
  });

  test('reports a database outage on the ready and task routes', async () => {
    const query = jest.fn().mockRejectedValue(new Error('connection refused'));
    const app = appWith(query);
    const ready = await request(app).get('/ready').expect(503);
    const listed = await request(app).get('/api/tasks').expect(503);
    expect(ready.body.error).toMatch(/Database unavailable/);
    expect(listed.body.error).toMatch(/Database unavailable/);
  });
});

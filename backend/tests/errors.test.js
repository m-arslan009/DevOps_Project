const { errorHandler } = require('../src/errors');

function mockResponse() {
  return {
    headersSent: false,
    statusCode: 0,
    body: null,
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
  };
}

describe('errorHandler', () => {
  test('hides unexpected failures', () => {
    const res = mockResponse();
    errorHandler(new Error('disk full'), {}, res, jest.fn());
    expect(res.statusCode).toBe(500);
    expect(res.body.error).toBe('Unexpected error.');
  });

  test('does nothing after headers are sent', () => {
    const res = mockResponse();
    res.headersSent = true;
    errorHandler(new Error('late'), {}, res, jest.fn());
    expect(res.statusCode).toBe(0);
  });

  test('passes a client error through unchanged', () => {
    const res = mockResponse();
    const err = new Error('Invalid task id.');
    err.status = 400;
    errorHandler(err, {}, res, jest.fn());
    expect(res.statusCode).toBe(400);
    expect(res.body.error).toBe('Invalid task id.');
  });

  test('passes through an explicit status', () => {
    const res = mockResponse();
    const err = new Error('Database unavailable. Please try again.');
    err.status = 503;
    errorHandler(err, {}, res, jest.fn());
    expect(res.statusCode).toBe(503);
    expect(res.body.error).toMatch(/Database unavailable/);
  });
});

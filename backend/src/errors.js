function errorHandler(err, _req, res, _next) {
  if (res.headersSent) {
    return;
  }

  const isBadJson =
    err instanceof SyntaxError &&
    err.status === 400 &&
    Object.prototype.hasOwnProperty.call(err, 'body');

  if (isBadJson) {
    res.status(400).json({ error: 'Request body must be JSON.' });
    return;
  }

  const status = Number.isInteger(err.status) ? err.status : 500;
  if (status >= 500) {
    console.error(
      JSON.stringify({
        level: 'error',
        msg: 'request failed',
        error: err.message,
      }),
    );
  }

  const message = status >= 500 && status !== 503 ? 'Unexpected error.' : err.message;
  res.status(status).json({ error: message });
}

module.exports = { errorHandler };

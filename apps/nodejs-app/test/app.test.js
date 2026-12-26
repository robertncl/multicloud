const request = require('supertest');
const app = require('../app');

describe('Node.js App Endpoints', () => {
  test('GET / should return application info', async () => {
    const response = await request(app).get('/');
    expect(response.statusCode).toBe(200);
    expect(response.body).toHaveProperty('message');
    expect(response.body).toHaveProperty('timestamp');
    expect(response.body).toHaveProperty('environment');
    expect(response.body).toHaveProperty('version');
    expect(response.body).toHaveProperty('platform');
  });

  test('GET /health should return health status', async () => {
    const response = await request(app).get('/health');
    expect(response.statusCode).toBe(200);
    expect(response.body).toHaveProperty('status', 'healthy');
    expect(response.body).toHaveProperty('timestamp');
    expect(response.body).toHaveProperty('environment');
    expect(response.body).toHaveProperty('version');
  });

  test('GET /api/info should return detailed info', async () => {
    const response = await request(app).get('/api/info');
    expect(response.statusCode).toBe(200);
    expect(response.body).toHaveProperty('app', 'multicloud-nodejs-app');
    expect(response.body).toHaveProperty('version');
    expect(response.body).toHaveProperty('environment');
    expect(response.body).toHaveProperty('platform');
    expect(response.body).not.toHaveProperty('region');
    expect(response.body).not.toHaveProperty('cluster');
  });

  test('GET /nonexistent should return 404', async () => {
    const response = await request(app).get('/nonexistent');
    expect(response.statusCode).toBe(404);
    expect(response.body).toHaveProperty('error');
  });

  test('cross-origin requests are not allowed by default', async () => {
    const response = await request(app).get('/').set('Origin', 'https://evil.example');
    expect(response.headers).not.toHaveProperty('access-control-allow-origin');
  });

  test('only configured origins are allowed', async () => {
    process.env.CORS_ORIGINS = 'https://good.example,*';
    let configured;
    jest.isolateModules(() => { configured = require('../app'); });
    delete process.env.CORS_ORIGINS;

    const good = await request(configured).get('/').set('Origin', 'https://good.example');
    expect(good.headers['access-control-allow-origin']).toBe('https://good.example');
    const evil = await request(configured).get('/').set('Origin', 'https://evil.example');
    expect(evil.headers).not.toHaveProperty('access-control-allow-origin');
  });

  test('error responses do not leak internals', async () => {
    const spy = jest.spyOn(console, 'error').mockImplementation(() => {});
    const response = await request(app).get('/%E0%A4%A');
    spy.mockRestore();
    expect(response.statusCode).toBeGreaterThanOrEqual(400);
    expect(response.body).not.toHaveProperty('message');
  });

  test('requests are rate limited but health checks are not', async () => {
    process.env.RATE_LIMIT_MAX = '2';
    let limited;
    jest.isolateModules(() => { limited = require('../app'); });
    delete process.env.RATE_LIMIT_MAX;

    await request(limited).get('/');
    await request(limited).get('/');
    expect((await request(limited).get('/')).statusCode).toBe(429);
    expect((await request(limited).get('/health')).statusCode).toBe(200);
  });
});

const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const morgan = require('morgan');
const { rateLimit } = require('express-rate-limit');

const app = express();
const PORT = process.env.PORT || 3000;

// Cross-origin access is denied unless origins are listed explicitly.
const allowedOrigins = (process.env.CORS_ORIGINS || '')
  .split(',')
  .map((origin) => origin.trim())
  .filter((origin) => origin && origin !== '*');

// Exactly one proxy (the ingress controller or OpenShift router) sits in front
// of the app; NetworkPolicy blocks every other path to it.
app.set('trust proxy', 1);

app.use(helmet());
app.use(cors({ origin: allowedOrigins.length > 0 ? allowedOrigins : false }));
app.use(morgan('combined'));

// Registered before the rate limiter so kubelet probes are never throttled.
app.get('/health', (req, res) => {
  res.status(200).json({
    status: 'healthy',
    timestamp: new Date().toISOString(),
    environment: process.env.NODE_ENV || 'development',
    version: process.env.APP_VERSION || '1.0.0'
  });
});

app.use(rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: Number(process.env.RATE_LIMIT_MAX) || 100,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: 'Too many requests' }
}));

// Main application endpoint
app.get('/', (req, res) => {
  res.json({
    message: 'Welcome to MultiCloud Node.js Application!',
    timestamp: new Date().toISOString(),
    environment: process.env.NODE_ENV || 'development',
    version: process.env.APP_VERSION || '1.0.0',
    platform: process.env.CLOUD_PLATFORM || 'unknown'
  });
});

// Public endpoint: must not reveal cluster names, regions or other topology.
app.get('/api/info', (req, res) => {
  res.json({
    app: 'multicloud-nodejs-app',
    version: process.env.APP_VERSION || '1.0.0',
    environment: process.env.NODE_ENV || 'development',
    platform: process.env.CLOUD_PLATFORM || 'unknown'
  });
});

// 404 handler
app.use((req, res) => {
  res.status(404).json({ error: 'Route not found' });
});

// Error details go to the log only, never to the client.
app.use((err, req, res, next) => {
  console.error(err.stack);
  if (res.headersSent) {
    return next(err);
  }
  const status = err.status >= 400 && err.status < 500 ? err.status : 500;
  return res.status(status).json({
    error: status === 500 ? 'Internal server error' : 'Bad request'
  });
});

if (require.main === module) {
  app.listen(PORT, () => {
    console.log(`MultiCloud Node.js app listening on port ${PORT}`);
  });
}

module.exports = app;

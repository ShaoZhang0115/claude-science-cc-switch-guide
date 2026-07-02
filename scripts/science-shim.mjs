#!/usr/bin/env node
import http from 'node:http';

const listenHost = process.env.SCIENCE_SHIM_HOST || '127.0.0.1';
const listenPort = Number(process.env.SCIENCE_SHIM_PORT || '15722');
const target = new URL(process.env.SCIENCE_SHIM_TARGET || 'http://127.0.0.1:15721');

function hasToolChoice(requestJson) {
  return Boolean(requestJson && typeof requestJson === 'object' && requestJson.tool_choice);
}

function normalizeThinking(requestJson) {
  if (!requestJson || typeof requestJson !== 'object') {
    return false;
  }

  let changed = false;
  if (requestJson.thinking && typeof requestJson.thinking === 'object') {
    if (requestJson.thinking.type === 'auto') {
      requestJson.thinking.type = 'adaptive';
      changed = true;
    }

    if (hasToolChoice(requestJson)) {
      requestJson.thinking = { type: 'disabled' };
      changed = true;
    }
  }

  for (const key of ['effort', 'reasoning_effort', 'reasoningEffort']) {
    if (Object.prototype.hasOwnProperty.call(requestJson, key)) {
      delete requestJson[key];
      changed = true;
    }
  }

  return changed;
}

function rewriteBetaHeader(value, disableThinking) {
  if (!value || !disableThinking) {
    return value;
  }
  const kept = String(value)
    .split(',')
    .map((item) => item.trim())
    .filter((item) => item && !item.toLowerCase().includes('thinking'));
  return kept.join(',');
}

function rewriteJsonBody(body, headers) {
  const contentType = String(headers['content-type'] || '');
  if (!body.length || !contentType.includes('application/json')) {
    return { body, headers, changed: false };
  }

  let json;
  try {
    json = JSON.parse(body.toString('utf8'));
  } catch {
    return { body, headers, changed: false };
  }

  const hadToolChoice = hasToolChoice(json);
  const changed = normalizeThinking(json);
  if (!changed) {
    return { body, headers, changed: false };
  }

  const nextBody = Buffer.from(JSON.stringify(json));
  const nextHeaders = { ...headers };
  nextHeaders['content-length'] = String(nextBody.length);
  const beta = rewriteBetaHeader(nextHeaders['anthropic-beta'], hadToolChoice);
  if (beta) {
    nextHeaders['anthropic-beta'] = beta;
  } else {
    delete nextHeaders['anthropic-beta'];
  }

  return { body: nextBody, headers: nextHeaders, changed: true };
}

function collectBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on('data', (chunk) => chunks.push(chunk));
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function proxyRequest(req, res, body, headers) {
  const targetUrl = new URL(req.url || '/', target);
  const proxyReq = http.request(
    {
      protocol: target.protocol,
      hostname: target.hostname,
      port: target.port,
      method: req.method,
      path: `${targetUrl.pathname}${targetUrl.search}`,
      headers: {
        ...headers,
        host: target.host,
      },
    },
    (proxyRes) => {
      res.writeHead(proxyRes.statusCode || 502, proxyRes.headers);
      proxyRes.pipe(res);
    },
  );

  proxyReq.on('error', (error) => {
    res.writeHead(502, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: `science shim upstream error: ${error.message}` }));
  });

  if (body.length) {
    proxyReq.write(body);
  }
  proxyReq.end();
}

const server = http.createServer(async (req, res) => {
  try {
    const originalBody = await collectBody(req);
    const rewritten = rewriteJsonBody(originalBody, req.headers);
    if (rewritten.changed) {
      console.error(`[science-shim] normalized request ${req.method} ${req.url}`);
    }
    proxyRequest(req, res, rewritten.body, rewritten.headers);
  } catch (error) {
    res.writeHead(500, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: `science shim error: ${error.message}` }));
  }
});

server.listen(listenPort, listenHost, () => {
  console.error(`[science-shim] listening on http://${listenHost}:${listenPort} -> ${target.href}`);
});

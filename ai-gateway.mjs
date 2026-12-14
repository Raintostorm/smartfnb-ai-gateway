import { timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import { appendFileSync } from 'node:fs';
import { join } from 'node:path';

const key = process.env.AI_API_KEY;
if (!key || key.length < 32) throw new Error('AI_API_KEY must have at least 32 characters');

const authorization = Buffer.from(`Bearer ${key}`);
const model = process.env.AI_MODEL?.trim() || 'qwen3.5:4b';
const ollama = (process.env.OLLAMA_BASE_URL?.trim() || 'http://127.0.0.1:11434').replace(/\/$/, '');
const port = Number(process.env.AI_PORT || 11435);
const bodyLimit = Number(process.env.AI_BODY_LIMIT_BYTES || 16 * 1024 * 1024);
const timeoutMs = Number(process.env.AI_TIMEOUT_MS || 180_000);
const maxOutputTokens = Number(process.env.AI_MAX_OUTPUT_TOKENS || 16384);
if (!Number.isInteger(port) || port < 1 || port > 65_535) throw new Error('AI_PORT is invalid');
if (!Number.isInteger(bodyLimit) || bodyLimit < 1024) throw new Error('AI_BODY_LIMIT_BYTES is invalid');
if (!Number.isInteger(timeoutMs) || timeoutMs < 1000) throw new Error('AI_TIMEOUT_MS is invalid');
if (!Number.isInteger(maxOutputTokens) || maxOutputTokens < 1) throw new Error('AI_MAX_OUTPUT_TOKENS is invalid');
let queueTail = Promise.resolve();
const diagnosticPath = process.env.LOCALAPPDATA
  ? join(process.env.LOCALAPPDATA, 'SelfHostAI', 'gateway-diagnostics.jsonl')
  : null;

function logCompletion(fields) {
  const line = JSON.stringify({ timestamp: new Date().toISOString(), ...fields });
  try {
    if (diagnosticPath) appendFileSync(diagnosticPath, line + '\n', 'utf8');
    else console.log(line);
  } catch {
    console.error(line);
  }
}

async function acquireSlot() {
  let release;
  const lock = new Promise(resolve => { release = resolve; });
  const previous = queueTail;
  queueTail = previous.then(() => lock);
  await previous;
  return release;
}

function json(res, status, body, headers = {}) {
  res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers });
  res.end(JSON.stringify(body));
}

function error(res, status, code, message, headers) {
  json(res, status, { error: { code, message } }, headers);
}

function validMessage(message) {
  if (!['system', 'user', 'assistant'].includes(message?.role)) return false;
  if (typeof message.content === 'string') return true;
  return Array.isArray(message.content) && message.content.length > 0 &&
    message.content.every(part =>
      (part?.type === 'text' && typeof part.text === 'string') ||
      (part?.type === 'image_url' && message.role === 'user' &&
        typeof part.image_url?.url === 'string' &&
        /^data:image\/(?:jpeg|png|webp);base64,[A-Za-z0-9+/]+={0,2}$/.test(part.image_url.url))
    );
}

async function chat(req, res) {
  if (req.headers['content-type']?.split(';')[0].trim() !== 'application/json') {
    return error(res, 415, 'invalid_content_type', 'Send application/json');
  }
  const releaseSlot = await acquireSlot();
  if (res.destroyed) {
    releaseSlot();
    return;
  }
  const disconnect = new AbortController();
  res.once('close', () => disconnect.abort());

  try {
    const chunks = [];
    let size = 0;
    for await (const chunk of req.iterator({ destroyOnReturn: false })) {
      size += chunk.length;
      if (size > bodyLimit) {
        return error(res, 413, 'body_too_large', `Request limit is ${bodyLimit} bytes`, { Connection: 'close' });
      }
      chunks.push(chunk);
    }

    let input;
    try {
      input = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    } catch {
      return error(res, 400, 'invalid_json', 'Send a JSON object');
    }

    if (input?.model !== model) return error(res, 400, 'invalid_model', `Use ${model}`);
    if (input.stream) return error(res, 400, 'unsupported_stream', 'Use stream: false');
    if (!Array.isArray(input.messages) || !input.messages.length || !input.messages.every(validMessage)) {
      return error(res, 400, 'invalid_messages', 'Send text or inline base64 images in messages');
    }

    const maxTokens = input.max_tokens ?? input.max_completion_tokens ?? 512;
    if (!Number.isInteger(maxTokens) || maxTokens < 1 || maxTokens > maxOutputTokens) {
      return error(res, 400, 'invalid_max_tokens', `Use a token limit between 1 and ${maxOutputTokens}`);
    }

    const timeout = AbortSignal.timeout(timeoutMs);
    const stage = input.messages.some(message =>
      Array.isArray(message.content) && message.content.some(part => part.type === 'image_url'))
      ? 'ocr' : input.response_format?.json_schema?.name === 'menu_import_draft'
        ? 'menu_draft' : 'chat';
    const started = Date.now();
    const record = fields => logCompletion({ stage, maxTokens, elapsedMs: Date.now() - started, ...fields });
    try {
      const upstream = await fetch(`${ollama}/v1/chat/completions`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model,
          messages: input.messages,
          stream: false,
          max_tokens: maxTokens,
          reasoning_effort: input.reasoning_effort ?? 'none',
          temperature: input.temperature,
          response_format: input.response_format,
        }),
        signal: AbortSignal.any([timeout, disconnect.signal]),
      });
      if (upstream.status >= 500) {
        record({ status: upstream.status, outcome: 'upstream_error' });
        return error(res, 502, 'ollama_error', 'Ollama could not complete the request');
      }
      const body = await upstream.json();
      const choice = body.choices?.[0];
      const finishReason = choice?.finish_reason;
      record({
        status: upstream.status,
        finishReason: ['stop', 'length', 'tool_calls', 'content_filter'].includes(finishReason) ? finishReason : null,
        promptTokens: Number.isInteger(body.usage?.prompt_tokens) ? body.usage.prompt_tokens : null,
        completionTokens: Number.isInteger(body.usage?.completion_tokens) ? body.usage.completion_tokens : null,
      });
      json(res, upstream.status, body);
    } catch {
      record({ outcome: disconnect.signal.aborted ? 'client_disconnected' : timeout.aborted ? 'timeout' : 'upstream_error' });
      if (disconnect.signal.aborted) return;
      if (timeout.aborted) return error(res, 504, 'timeout', 'Model timed out');
      error(res, 502, 'ollama_unavailable', 'Ollama is unavailable');
    }
  } finally {
    releaseSlot();
  }
}

const server = createServer({ requestTimeout: 20_000, headersTimeout: 10_000, connectionsCheckingInterval: 1000 }, async (req, res) => {
  const supplied = Buffer.from(req.headers.authorization ?? '');
  if (supplied.length !== authorization.length || !timingSafeEqual(supplied, authorization)) {
    return error(res, 401, 'unauthorized', 'Bearer key required', { 'WWW-Authenticate': 'Bearer' });
  }

  try {
    if (req.method === 'POST' && req.url === '/v1/chat/completions') return await chat(req, res);
    if (req.method === 'GET' && ['/health', '/v1/models'].includes(req.url)) {
      const upstream = await fetch(`${ollama}/v1/models`, { signal: AbortSignal.timeout(3000) });
      const models = await upstream.json();
      const entry = models.data?.find(item => item.id === model);
      if (!upstream.ok || !entry) return error(res, 503, 'model_unavailable', `${model} is unavailable`);
      if (req.url === '/health') return json(res, 200, { ready: true, model });
      return json(res, 200, { object: 'list', data: [entry] });
    }
    error(res, 404, 'not_found', 'Endpoint not available');
  } catch {
    if (!res.headersSent && !res.destroyed) error(res, 503, 'unavailable', 'Gateway could not complete the request');
  }
});

server.listen(port, '127.0.0.1', () => console.log(`AI gateway listening on http://127.0.0.1:${port}`));

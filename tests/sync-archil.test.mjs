import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import http from 'node:http';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

// Regression tests for scripts/sync-archil.mjs (the Archil auto-sync).
//
// The transport stub is a loopback HTTP server, like in
// tests/archil-storage.test.mjs: the real disk SDK talks to it through
// ARCHIL_BASE_URL / ARCHIL_S3_BASE_URL, so no SDK internals are touched.

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const scriptPath = join(root, 'scripts', 'sync-archil.mjs');
const DISK_ID = 'dsk-sync-test';
const API_KEY = 'key-synthetic-sync-test';

async function startTransportStub() {
  const requests = [];
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', (chunk) => chunks.push(chunk));
    req.on('end', () => {
      const body = Buffer.concat(chunks);
      requests.push({ method: req.method, url: req.url ?? '', body });
      res.setHeader('Connection', 'close');
      const control = /^\/api\/disks\/([^/?]+)/.exec(req.url ?? '');
      if (control) {
        const id = decodeURIComponent(control[1]);
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ success: true, data: { id, name: id } }));
        return;
      }
      res.writeHead(200, { ETag: 'test-etag' });
      res.end();
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  return {
    origin: 'http://127.0.0.1:' + port,
    requests,
    async close() {
      server.closeAllConnections?.();
      await new Promise((resolve) => server.close(resolve));
    },
  };
}

function releaseFiles() {
  return readFileSync(join(root, 'release-files.txt'), 'utf8')
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith('#'));
}

// Async on purpose: the stub server lives in this process, so a blocking
// spawnSync would stall its event loop and the child could never get a reply.
function runSync(env, args = []) {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [scriptPath, ...args], {
      cwd: root,
      env: { ...process.env, ...env },
    });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (chunk) => {
      stdout += chunk;
    });
    child.stderr.on('data', (chunk) => {
      stderr += chunk;
    });
    child.on('error', reject);
    child.on('close', (status) => resolve({ status, stdout, stderr }));
  });
}

test('uploads every release file and update-bundle.sha256 under the prefix', async (t) => {
  const stub = await startTransportStub();
  t.after(() => stub.close());

  const result = await runSync(
    {
      ARCHIL_API_KEY: API_KEY,
      ARCHIL_DISK_ID: DISK_ID,
      ARCHIL_REGION: 'aws-us-east-1',
      ARCHIL_BASE_URL: stub.origin,
      ARCHIL_S3_BASE_URL: stub.origin,
    },
    ['--prefix', 'mirror/main'],
  );
  assert.equal(result.status, 0, result.stderr);

  const files = releaseFiles();
  const puts = stub.requests.filter((r) => r.method === 'PUT');
  assert.equal(puts.length, files.length + 1);

  const byKey = new Map();
  for (const request of puts) {
    const pathname = new URL(request.url, stub.origin).pathname;
    assert.equal(pathname.split('/')[1], DISK_ID, 'the disk id is the first path segment');
    byKey.set(pathname, request.body);
  }

  for (const name of files) {
    const expected = readFileSync(join(root, name));
    const uploaded = byKey.get(`/${DISK_ID}/mirror/main/${name}`);
    assert.ok(uploaded, `missing upload for ${name}`);
    assert.deepEqual(uploaded, expected, `${name} body must match the repo file`);
  }

  const manifestBody = byKey.get(`/${DISK_ID}/mirror/main/update-bundle.sha256`).toString('utf8');
  for (const name of files) {
    const hash = createHash('sha256').update(readFileSync(join(root, name))).digest('hex');
    assert.ok(manifestBody.includes(`${hash}  ${name}\n`), `manifest must list ${name}`);
  }
});

test('defaults to the main prefix', async (t) => {
  const stub = await startTransportStub();
  t.after(() => stub.close());

  const result = await runSync({
    ARCHIL_API_KEY: API_KEY,
    ARCHIL_DISK_ID: DISK_ID,
    ARCHIL_BASE_URL: stub.origin,
    ARCHIL_S3_BASE_URL: stub.origin,
  });
  assert.equal(result.status, 0, result.stderr);
  const keys = stub.requests
    .filter((r) => r.method === 'PUT')
    .map((r) => new URL(r.url, stub.origin).pathname);
  assert.ok(keys.every((key) => key.startsWith(`/${DISK_ID}/main/`)));
  assert.ok(keys.some((key) => key.endsWith('/main/mumu-menu.ps1')));
});

test('fails with a clear message when the Archil secrets are missing', async () => {
  const env = {
    ARCHIL_API_KEY: '',
    ARCHIL_DISK_ID: '',
  };
  const result = await runSync(env);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /ARCHIL_API_KEY and ARCHIL_DISK_ID are required/);
});

test('rejects a parent-directory prefix before any upload', async (t) => {
  const stub = await startTransportStub();
  t.after(() => stub.close());

  const result = await runSync(
    {
      ARCHIL_API_KEY: API_KEY,
      ARCHIL_DISK_ID: DISK_ID,
      ARCHIL_BASE_URL: stub.origin,
      ARCHIL_S3_BASE_URL: stub.origin,
    },
    ['--prefix', 'mirror/../other'],
  );
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /parent-directory/);
  assert.equal(stub.requests.length, 0);
});

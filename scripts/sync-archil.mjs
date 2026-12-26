#!/usr/bin/env node
/**
 * Auto-sync the shipped files to Archil disk storage.
 *
 * Reads release-files.txt (the same list the release ZIP ships), writes every
 * file to the Archil disk from ARCHIL_DISK_ID under "<prefix>/<file>" (default
 * prefix: "main"), and uploads "<prefix>/update-bundle.sha256" with the SHA-256
 * of each file.
 *
 * Environment:
 *   ARCHIL_API_KEY  required, Archil API key ("key-...")
 *   ARCHIL_DISK_ID  required, target disk id ("dsk-...")
 *   ARCHIL_REGION   optional, default aws-us-east-1 (see archil-storage.mjs)
 *
 * Run locally:  npm run sync:archil
 * CI:           .github/workflows/sync-archil.yml (push to main / Release / manual)
 */
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { writeFile } from '../archil-storage.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

/** File names from release-files.txt, in order, without comments or blanks. */
export function readReleaseFiles(repoRoot = root) {
  const files = readFileSync(join(repoRoot, 'release-files.txt'), 'utf8')
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith('#'));
  if (files.length === 0) {
    throw new Error('release-files.txt lists no files');
  }
  return files;
}

/** update-bundle.sha256 body: "<sha256>  <file>" per line, like the Layero build. */
export function buildManifest(repoRoot, files) {
  return files
    .map((name) => {
      const hash = createHash('sha256')
        .update(readFileSync(join(repoRoot, name)))
        .digest('hex');
      return `${hash}  ${name}`;
    })
    .join('\n') + '\n';
}

/** Destination prefix from --prefix, default "main". Rejects ".." segments. */
export function readPrefix(argv, fallback = 'main') {
  const index = argv.indexOf('--prefix');
  const raw = index >= 0 && argv[index + 1] ? argv[index + 1] : fallback;
  const prefix = raw.trim().replace(/^\/+|\/+$/g, '');
  if (!prefix) return fallback;
  if (prefix.split('/').includes('..')) {
    throw new Error('--prefix must not contain parent-directory ("..") segments.');
  }
  return prefix;
}

/** Write every shipped file plus the checksum manifest to the Archil disk. */
export async function syncArchil({ repoRoot = root, prefix = 'main' } = {}) {
  const files = readReleaseFiles(repoRoot);
  for (const name of files) {
    const body = readFileSync(join(repoRoot, name));
    await writeFile(`${prefix}/${name}`, body);
    console.log(`  OK: ${prefix}/${name} (${body.length} bytes)`);
  }
  const manifest = buildManifest(repoRoot, files);
  await writeFile(`${prefix}/update-bundle.sha256`, manifest);
  console.log(`  OK: ${prefix}/update-bundle.sha256`);
  console.log(`Synced ${files.length} file(s) + update-bundle.sha256 to Archil under ${prefix}/`);
  return { files: files.length, prefix };
}

async function main() {
  if (!process.env.ARCHIL_API_KEY || !process.env.ARCHIL_DISK_ID) {
    console.error(
      'ARCHIL_API_KEY and ARCHIL_DISK_ID are required. The API key starts with "key-" ' +
        '(https://console.archil.com/api-keys), the disk id with "dsk-".',
    );
    return 1;
  }
  const prefix = readPrefix(process.argv.slice(2));
  await syncArchil({ prefix });
  return 0;
}

const invokedPath = process.argv[1] ? pathToFileURL(process.argv[1]).href : '';
if (invokedPath && invokedPath === import.meta.url) {
  main()
    .then((code) => {
      process.exitCode = code;
    })
    .catch((error) => {
      console.error(`FAIL: ${error instanceof Error ? error.message : String(error)}`);
      process.exitCode = 1;
    });
}

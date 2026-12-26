// Regenerates update-bundle.sha256 from the files listed in package.json's
// "files" field, so a published npm bundle always carries a correct manifest.
//
// Run via: npm run prepack  (also runs automatically before `npm publish`
// and `npm pack`).
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'));
const listed = Array.isArray(pkg.files) ? pkg.files : [];

// update-bundle.sha256 is the manifest itself; never hash it into itself.
const targets = listed.filter((name) => name && name !== 'update-bundle.sha256');

const lines = [];
for (const name of targets) {
  const full = join(root, name);
  if (!existsSync(full)) {
    // Skip entries that are not present on disk (e.g. directories or
    // optional files). npm itself would warn; we just keep going.
    continue;
  }
  const hash = createHash('sha256').update(readFileSync(full)).digest('hex');
  lines.push(`${hash}  ${name}`);
}

const body = lines.join('\n') + (lines.length ? '\n' : '');
writeFileSync(join(root, 'update-bundle.sha256'), body, 'utf8');
console.log(`update-bundle.sha256 regenerated: ${lines.length} file(s)`);

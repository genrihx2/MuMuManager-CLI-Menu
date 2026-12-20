// Builds the static site that Layero publishes for the update source "layero.ru".
//
// Layero runs `npm run build` with framework "generic" (see layero.json) and
// serves the outputDirectory ("dist") as static files. The folder gets:
//   - every file listed in release-files.txt (the same set a release ZIP ships),
//   - update-bundle.sha256 (sha256 of each file, read by bootstrap-update.ps1
//     to verify a bundle fetched from the site),
//   - index.html (Layero requires one in the root of the output folder).
//
// Run locally: npm run build
import { createHash } from 'node:crypto';
import { copyFileSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const dist = join(root, 'dist');

const files = readFileSync(join(root, 'release-files.txt'), 'utf8')
  .split(/\r?\n/)
  .map((line) => line.trim())
  .filter((line) => line && !line.startsWith('#'));

if (files.length === 0) {
  throw new Error('release-files.txt lists no files');
}

rmSync(dist, { recursive: true, force: true });
mkdirSync(dist, { recursive: true });

const manifest = [];
for (const name of files) {
  const src = join(root, name);
  const dest = join(dist, name);
  mkdirSync(dirname(dest), { recursive: true });
  copyFileSync(src, dest);
  const hash = createHash('sha256').update(readFileSync(src)).digest('hex');
  manifest.push(`${hash}  ${name}`);
}
writeFileSync(join(dist, 'update-bundle.sha256'), `${manifest.join('\n')}\n`);

const rows = files
  .map((name) => `    <li><a href="${name}">${name}</a></li>`)
  .join('\n');
const html = `<!DOCTYPE html>
<html lang="ru">
<head>
  <meta charset="utf-8">
  <title>MuMuManager-CLI-Menu - файлы обновлений</title>
</head>
<body>
  <h1>MuMuManager-CLI-Menu</h1>
  <p>Файлы обновлений (источник обновлений layero.ru).</p>
  <ul>
${rows}
  </ul>
</body>
</html>
`;
writeFileSync(join(dist, 'index.html'), html);

console.log(`Layero build OK: ${files.length} file(s) -> dist/`);

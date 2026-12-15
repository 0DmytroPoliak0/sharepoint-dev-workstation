const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

// Build a single-component pilot in its own project directory. Never swap the
// normal extension's config, copy its feature XML, or write its package.
const repo = path.resolve(__dirname, '..');
const temp = path.join(repo, 'temp');
const solution = require('../config/page-footer-solution.json');
// Heft accepts names that the App Catalog later rejects in AppManifest.xml.
// Use the portable subset of SharePoint's NameDefinition (not the display title).
if (typeof solution.solution.name !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(solution.solution.name)) {
  throw new Error('Invalid internal SharePoint app name. Use 1–64 ASCII letters, digits, hyphens or underscores, starting with a letter or digit.');
}
const destination = path.join(repo, 'sharepoint', 'solution', 'candidates', 'page-flow-test',
  solution.solution.version, path.basename(solution.paths.zippedPackage));
const modules = path.join(repo, 'node_modules');
const pinned = require('../package-lock.json').packages;
for (const name of ['@microsoft/sp-webpart-base', '@microsoft/spfx-web-build-rig', '@rushstack/heft', 'react', 'react-dom', 'typescript']) {
  const info = path.join(modules, name, 'package.json');
  if (!fs.existsSync(info) || require(info).version !== pinned['node_modules/' + name].version) {
    throw new Error('Missing or mismatched ' + name + '; install the pinned dependencies with npm ci.');
  }
}
if (fs.existsSync(destination)) throw new Error('Pilot package already exists: ' + destination);

fs.mkdirSync(temp, { recursive: true });
const stage = fs.mkdtempSync(path.join(temp, 'page-footer-pilot-build-'));
const copy = (from, to = from) => {
  const target = path.join(stage, to);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.copyFileSync(path.join(repo, from), target);
};
for (const file of ['package.json', '.eslintrc.js', 'config/rig.json', 'config/sass.json', 'src/typings.d.ts',
  'src/webparts/pulsePageFooter/PulsePageFooterWebPart.ts', 'src/webparts/pulsePageFooter/PulsePageFooterWebPart.manifest.json',
  'src/extensions/pulseFooter/components/AppFooter.tsx', 'src/extensions/pulseFooter/components/AppFooter.module.scss',
  'src/extensions/pulseFooter/components/footerData.ts']) copy(file);
copy('config/page-footer-bundle.json', 'config/config.json');
copy('config/page-footer-solution.json', 'config/package-solution.json');
copy('config/page-footer-tsconfig.json', 'tsconfig.json');
fs.symlinkSync(modules, path.join(stage, 'node_modules'), process.platform === 'win32' ? 'junction' : 'dir');

const heft = path.join(modules, '@rushstack', 'heft', 'bin', 'heft');
for (const args of [['build', '--production'], ['package-solution', '--production']]) {
  const result = spawnSync(process.execPath, [heft, ...args], { cwd: stage, stdio: 'inherit', windowsHide: true });
  if (result.error) throw result.error;
  if (result.status !== 0) process.exit(result.status || 1);
}
fs.mkdirSync(path.dirname(destination), { recursive: true });
fs.copyFileSync(path.join(stage, 'sharepoint', solution.paths.zippedPackage), destination, fs.constants.COPYFILE_EXCL);
console.log('Test pilot package: ' + destination);

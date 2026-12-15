const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

// Promote the already-tested client assets without recompiling them. Stage
// each environment separately and keep prior artifacts available for rollback.
const target = process.argv[2];
if (target !== 'test' && target !== 'prod') throw new Error('Specify a footer package target: test or prod.');
const repo = path.resolve(__dirname, '..');
const config = require('../config/package-solution.json');
if (target === 'test') config.paths.zippedPackage = 'solution/sl-pulse-footer.sppkg';
const destination = path.join(repo, 'sharepoint', 'solution', 'candidates',
  config.solution.version, target, path.basename(config.paths.zippedPackage));
if (fs.existsSync(destination)) throw new Error('Package already exists: ' + destination);
const temp = path.join(repo, 'temp');
fs.mkdirSync(temp, { recursive: true });
let approvedStage;
if (target === 'prod') {
  if (!process.argv[3]) throw new Error('Pass the approved test staging directory from build:footer-test.');
  approvedStage = fs.realpathSync(path.resolve(repo, process.argv[3]));
  if (path.dirname(approvedStage) !== fs.realpathSync(temp) ||
      !path.basename(approvedStage).startsWith('footer-test-build-')) {
    throw new Error('Expected an isolated test build directory under the repository temp folder.');
  }
  const approvedConfig = require(path.join(approvedStage, 'config/package-solution.json'));
  if (approvedConfig.solution.id !== config.solution.id ||
      approvedConfig.solution.version !== config.solution.version ||
      approvedConfig.paths.zippedPackage !== 'solution/sl-pulse-footer.sppkg') {
    throw new Error('The selected test stage is not this app and version.');
  }
}
const stage = fs.mkdtempSync(path.join(temp, `footer-${target}-build-`));
const modules = path.join(repo, 'node_modules');
const copy = (source, target = source) => {
  const targetPath = path.join(stage, target);
  fs.mkdirSync(path.dirname(targetPath), { recursive: true });
  fs.copyFileSync(path.join(repo, source), targetPath);
};
for (const file of ['package.json', '.eslintrc.js', 'config/rig.json', 'config/sass.json', 'config/typescript.json',
  'config/config.json', 'src/typings.d.ts']) copy(file);
const sourceBase = 'src/extensions/pulseFooter';
if (approvedStage) {
  for (const folder of ['release/assets', 'release/manifests']) {
    fs.cpSync(path.join(approvedStage, folder), path.join(stage, folder),
      { recursive: true, force: false, errorOnExist: true });
  }
} else {
  for (const file of fs.readdirSync(path.join(repo, sourceBase), { recursive: true, withFileTypes: true })) {
    if (!file.isFile() || /\.scss\.ts$/.test(file.name)) continue;
    copy(path.relative(repo, path.join(file.parentPath, file.name)));
  }
}
copy('config/page-footer-tsconfig.json', 'tsconfig.json');
const registration = 'sharepoint/assets/AppExtension.Footer.xml';
copy(target === 'test' ? 'config/test-assets/AppExtension.Footer.xml' : registration, registration);
fs.writeFileSync(path.join(stage, 'config/package-solution.json'), JSON.stringify(config, null, 2) + '\n');
fs.symlinkSync(modules, path.join(stage, 'node_modules'), process.platform === 'win32' ? 'junction' : 'dir');
console.log(`Building ${target} extension in ${stage}`);
const phases = approvedStage ? ['package-solution'] : ['build', 'package-solution'];
for (const phase of phases) {
  const args = [phase, '--production'];
  const result = spawnSync(process.execPath, [path.join(modules, '@rushstack', 'heft', 'bin', 'heft'), ...args],
    { cwd: stage, stdio: 'inherit', windowsHide: true });
  if (result.error) throw result.error;
  if (result.status !== 0) process.exit(result.status || 1);
}
fs.mkdirSync(path.dirname(destination), { recursive: true });
fs.copyFileSync(path.join(stage, 'sharepoint', config.paths.zippedPackage), destination, fs.constants.COPYFILE_EXCL);
console.log(`Footer ${target} extension upgrade: ${destination}`);

import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile, mkdir, rm, writeFile, copyFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const output = resolve(process.argv[2] || join(root, 'dist'));
const version = (await readFile(join(root, 'VERSION'), 'utf8')).trim();
const metadata = JSON.parse(await readFile(join(root, 'package.json'), 'utf8'));
if (!/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(version) || version.length > 17) {
  throw new Error('VERSION must contain X.Y.Z.');
}
if (metadata.version !== version) throw new Error('package.json and VERSION must agree.');
if (process.env.GITHUB_REF_TYPE === 'tag' && process.env.GITHUB_REF_NAME !== 'v' + version) {
  throw new Error('The Git tag must match VERSION.');
}
const files = {
  VERSION: 'VERSION',
  'owner.sh': 'router-app/owner.sh',
  'discover.sh': 'router-app/discover.sh',
  'collector.sh': 'router-app/collector.sh',
  'z2r-maintenance.sh': 'router-app/z2r-maintenance.sh',
  'telegram.sh': 'router-app/telegram.sh',
  'availability.sh': 'router-app/availability.sh',
  'install.sh': 'install.sh',
  'init.d/S82keenetic-monitor': 'router-app/init.d/S82keenetic-monitor',
  'www/cgi-bin/api.sh': 'router-app/cgi-bin/api.sh',
  'www/index.html': 'router-app/www/index.html',
  'www/app.js': 'router-app/www/app.js',
  'www/styles.css': 'router-app/www/styles.css',
};
const staging = await mkdtemp(join(tmpdir(), 'keenetic-control-release-'));
try {
  await mkdir(output, { recursive: true });
  for (const [member, source] of Object.entries(files)) {
    const destination = join(staging, member);
    await mkdir(dirname(destination), { recursive: true });
    const contents = await readFile(join(root, source), 'utf8');
    await writeFile(destination, contents.replace(/\r\n/g, '\n'), 'utf8');
  }
  // Seal the original payload, including the CGI with the manifest placeholder.
  const integrity=[];
  for(const name of Object.keys(files)){
    const bytes=await readFile(join(staging,name));
    integrity.push(createHash('sha256').update(bytes).digest('hex')+'  '+name);
  }
  const api=join(staging,'www/cgi-bin/api.sh');
  const template=await readFile(api,'utf8');
  if(!template.includes('\n#KC_MANIFEST\n'))throw Error('Missing integrity placeholder');
  await writeFile(api,template.replace('\n#KC_MANIFEST\n','\n'+integrity.join('\n')+'\n'));
  const names = ['keenetic-control.tar.gz', 'install.sh'];
  execFileSync('tar', ['-czf', join(output, names[0]), '-C', staging, ...Object.keys(files)], { stdio: 'inherit' });
  await copyFile(join(staging, names[1]), join(output, names[1]));
  const sums = [];
  for (const name of names) {
    const digest = createHash('sha256').update(await readFile(join(output, name))).digest('hex');
    sums.push(digest + '  ' + name);
  }
  await writeFile(join(output, 'SHA256SUMS'), sums.join('\n') + '\n');
  console.log('Keenetic Control ' + version + ' — ' + output);
} finally {
  await rm(staging, { recursive: true, force: true });
}

import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import assert from 'node:assert/strict';
const run=(bin,...args)=>execFileSync(bin,args,{maxBuffer:8*1024*1024});
const entries=run('git','ls-files','-z').toString().split('\0').filter(Boolean);
const allowed=/^(?:[.]github\/workflows\/release[.]yml|[.]gitignore|[.]gitattributes|VERSION|README.md|CHANGELOG.md|SECURITY.md|package.json|install.sh|scripts\/(?:test-[\w-]+\.(?:sh|mjs|ps1)|release-notes.mjs|build-release.mjs|check-release.mjs)|router-app\/(?:[\w-]+\.sh|init.d\/S82keenetic-monitor|www\/(?:index.html|app.js|styles.css)|cgi-bin\/api.sh))$/;
function inspect(name,bytes){
 const data=bytes.toString('utf8');
 const sensitive=[
   /\b\d{6,}:[\w-]{25,}/, /(?:gh[pousr]_|github_pat_)[a-zA-Z0-9_]{24,}/,
   /-----BEGIN (?:OPENSSH |RSA |EC |DSA |ENCRYPTED )?PRIVATE KEY-----/,
   /https?:\/\/[^\s/:]+:[^\s/@]+@/i, /[a-z0-9-]+\.keenetic\.name\b/i,
   /(?:^|[\s"'])\d{11,15}(?!\d)/m, /[A-Za-z]:\\Users\\/i,
   /(?:password|private_key|secret|token)\s*[:=]\s*["']?[\w+/=-]{18,}/i,
   /\b(?:AKIA|ASIA)[A-Z0-9]{16}\b/, /https:\/\/t\.me\/[A-Za-z0-9_]+\?start=[a-zA-Z0-9_-]+/
 ];
 if(data.includes('\0')||sensitive.some(re=>re.test(data)))throw Error('Review possible credential or binary in '+name);
}
for (const name of entries){
 assert(allowed.test(name),'Unexpected path '+name);
 const bytes=run('git','show',':'+name);
 if(!bytes.equals(readFileSync(name))) throw Error('Index mismatch '+name);
 inspect(name,bytes);
}
const archive='dist/keenetic-control.tar.gz';
for(const row of readFileSync('dist/SHA256SUMS','utf8').trim().split('\n')){
 const [hash,name]=row.split('  ');
 assert.equal(createHash('sha256').update(readFileSync('dist/'+name)).digest('hex'),hash);
}
const members=run('tar','-tzf',archive).toString().trim().split(/\r?\n/);
assert.equal(new Set(members).size,13);
assert.equal(members.length,13);
for(const member of members){
 const path=['VERSION','install.sh'].includes(member)?member:'router-app/'+member.replace(/^www\/cgi-bin/,'cgi-bin');
 assert(entries.includes(path),'Unknown archive path '+member);
 const bytes=run('tar','-xOzf',archive,member);
 inspect(member,bytes);
 if(member==='www/cgi-bin/api.sh'){
   const hashes=members.map(file=>{
     const src=['VERSION','install.sh'].includes(file)?file:'router-app/'+file.replace(/^www\/cgi-bin/,'cgi-bin');
     return createHash('sha256').update(readFileSync(src)).digest('hex')+'  '+file;
   });
   assert.equal(bytes.toString(),readFileSync(path,'utf8').replace('#KC_MANIFEST',hashes.join('\n')));
   continue;
 }
 if(!bytes.equals(readFileSync(path)))throw Error('Mismatched archive member '+path);
}
assert(readFileSync('dist/install.sh').equals(readFileSync('install.sh')));
console.log('PASS',entries.length,'indexed files,',members.length,'verified archive members and installer');

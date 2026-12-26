import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import assert from 'node:assert/strict';
const src=readFileSync('router-app/www/app.js','utf8');
const release={version:'2.0.2',latest:'2.0.3',repo:'Example/Panel',available:true,notes:'<img onerror=alert(1)>'};
const node={classList:{toggle(){}},open:true};
const calls=[];
const ctx={panelRelease:release,panelReleaseBusy:false,panelReleaseError:'',fileState:{},
  $:()=>node,showToast(){},confirm:()=>true,setTimeout:fn=>fn(),api:async (action,body)=>{
    calls.push({action,body});
    if(calls.length===2) throw Error('restart');
    if(calls.length===3) return {...release,busy:true};
    return {...release,available:false,version:'2.0.3'};
  }};
runInNewContext(src.match(/function esc\(.*$/m)[0]+'\n'+src.slice(src.indexOf('let panelInstalling'),src.indexOf('let nextQuick')),ctx);
assert.match(ctx.releaseLabel(release),/2\.0\.2.*2\.0\.3/);
assert.match(ctx.panelReleaseMarkup(),/Установить 2\.0\.3/);
assert.match(ctx.panelReleaseMarkup(),/&lt;img/);
assert.doesNotMatch(ctx.panelReleaseMarkup(),/<img/);
assert.doesNotMatch(ctx.panelReleaseMarkup(),/--authorize|name="key"|SSH/);
const event={preventDefault(){}};
ctx.confirm=()=>false;
await ctx.installPanelRelease(event);
assert.equal(calls.length,0);
ctx.confirm=()=>true;
await ctx.installPanelRelease(event);
assert.equal(calls[0].action,'release-install');
assert.deepEqual(Object.keys(calls[0].body).sort(),['repo','version']);
assert.equal(calls[0].body.version,release.latest);
assert.equal(calls[0].body.repo,release.repo);
assert.equal(calls.length,4);
assert.match(ctx.panelReleaseMarkup(),/Установлена версия 2\.0\.3/);
assert.doesNotMatch(ctx.panelReleaseMarkup(),/id="panelInstall"/);
console.log('PASS release notification, escaped notes, confirmation, restart and version verification');

const ownerCode=src.slice(src.indexOf('function ownerCard()'),src.indexOf('function maintenanceView()'));
assert.doesNotMatch(ownerCode,/--authorize|name="key"|f\.key\b|Одноразовый код/);
runInNewContext(ownerCode.slice(ownerCode.indexOf('function confirmedOwnerChange'),ownerCode.indexOf("document.addEventListener('submit'")),ctx);
const fields={repo:'Example/Other',mode:'apply',lan:'192.168.1.1',remote:'',group:'',port:'',token:'testBotValue',rciToken:'testRciValue'};
for(const op of ['settings','rci','ndmc','bot','pair','disable']) {
  const request=()=>ctx.confirmedOwnerChange(op,fields,{configured:true},release);
  ctx.confirm=()=>false;
  assert.equal(request(),null);
  ctx.confirm=message=>{
    assert.doesNotMatch(message,/testBotValue|testRciValue/);
    if(op==='settings') assert.match(message,/Example\/Other.*root/);
    return true;
  };
  const data=request();
  assert.equal(data.confirmed,true);
  assert.equal(data.op,op);
  assert.equal(data.token,op==='bot'?fields.token:op==='rci'?fields.rciToken:undefined);
  assert(!('key' in data || 'rciToken' in data));
}
console.log('PASS browser confirmation and cancellation for all owner operations');

import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import assert from 'node:assert/strict';
const source=readFileSync(new URL('../router-app/www/app.js',import.meta.url),'utf8');
const part=(start,end)=>{
  const i=source.indexOf(start), j=source.indexOf(end,i+1);
  assert(i>=0 && j>i);
  return source.slice(i,j);
};
const state={view:'overview',busy:false,disclosures:{},data:{now:10,zatorUpdate:{checkedAt:9,latest:'1.7.2'}}};
const context={state,render(){},showToast(){},api:async action=>{
  if(action==='z2r-status') return {installed:'2026-12-16 09:14:08 UTC',latest:'2026-12-20 12:32:43 UTC',available:true};
  if(action==='release-notes') return {key:'demo',body:'<script>test</script>'};
  if(action==='service-probe') return {direct:{status:'ok',totalMs:15,checkedAt:1},mihomo:{status:'ok',route:'xkeen',delayMs:42,checkedAt:1}};
  throw Error(action);
}, $:()=>null};
runInNewContext([
  part('function esc(', '\n'),
  part('function versionLine(', 'function componentLine('),
  part('let nextQuick', 'function zatorUpdateMarkup('),
  part('const accessServices', 'function directProbeDetails('),
  part('async function runAccessTests(', 'let dnsBenchmark'),
].join('\n'),context);
await context.loadZ2r();
assert.match(context.configLine(),/2026-12-16.*2026-12-20/);
assert.match(context.maintenanceStrip(),/Применить с копией/);
assert.doesNotMatch(context.maintenanceStrip(),/Обновить Zator до/);
state.data.zatorUpdate.available=true;
assert.match(context.maintenanceStrip(),/Обновить Zator до 1.7.2/);
await context.getNotes('zator');
assert.match(context.maintenanceStrip(),/&lt;script&gt;/);
await context.runAccessTests('quick');
assert.equal(context.quickSites().match(/42 мс/g).length,4);
assert.equal(context.quickSites().match(/15 мс/g).length,4);
console.log('PASS config, program, escaped notes, cached site checks');

context.applySites({sites:[{id:'telegram',quick:true,route:'proxy'}],mihomo:true});
assert.doesNotMatch(context.quickSites(),/Напрямую/);
assert.match(context.quickSites(),/42 мс/);
context.applySites({sites:[{id:'web-example.org',quick:true,route:'direct'}],mihomo:false});
assert.doesNotMatch(context.quickSites(),/Mihomo/);
assert.match(context.quickSites(),/example[.]org/);

runInNewContext(part('function logLevelName(', 'let hiddenLogs'),context);
const logs=context.fullLogRows(['malicious request: /.git/config','malicious request: <script>', 'https-dns-proxy: curl response code: 413'].map(message=>({message,time:'12:00',level:'E'})));
assert.equal(logs.match(/log-cluster/g).length,2);
assert.equal(logs.match(/log-item/g).length,3);
assert.doesNotMatch(logs,/<script>/);
assert.match(logs,/HTTP 413/);
console.log('PASS site route visibility and log grouping');

context.location={protocol:'http:',hostname:'router'};
runInNewContext(part('let backupRows=', 'function drawCopies')+`
backupRows=[{id:'manual-example',stamp:['20261227','080102'].join(''),version:'2.2.0',bytes:1048576}];`,context);
const html=context.backupPanel();
assert.match(html,/27.12.2026 · 08:01:02/);
assert.match(html,/v2.2.0 · 1.00 МБ/);
assert.doesNotMatch(html,/МБ\/с|data-copy="full"/);
context.location.protocol='https:';
assert.match(context.backupPanel(),/data-copy="full"/);
console.log('PASS backup dates, sizes, versions and protected download');

const prefs={localStorage:{getItem(){throw Error('disabled')}}};
runInNewContext(part('const prefsKey=', 'function resourceCard('),prefs);
const services=['a','b','c','d','e'].map(id=>({id}));
assert.equal(prefs.overviewServices(services).length,4);
runInNewContext("dashboardPrefs.services=['b','e']",prefs);
assert.equal(prefs.overviewServices(services).map(s=>s.id).join(','),'b,e');
console.log('PASS automatic and custom dashboards with browser storage disabled');

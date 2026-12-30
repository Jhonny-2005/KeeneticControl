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
assert.match(html,/data-copy="check"/);
assert.doesNotMatch(html,/data-copy="keep"/);
runInNewContext("backupRows[0].id='kc-example'",context);
assert.match(context.backupPanel(),/data-copy="keep"/);
assert.match(context.previewText({ok:true,current:'2.7.0',version:'2.6.0',changes:[{action:'remove',group:'telegram'}]}),/Будут удалены · Telegram/);
assert.match(context.previewText({ok:false,reason:'integrity'}),/не пройдена/);
console.log('PASS backup dates, sizes, versions and protected download');

const prefs={localStorage:{getItem(){throw Error('disabled')}}};
runInNewContext(part('const prefsKey=', 'function resourceCard('),prefs);
const services=['a','b','c','d','e'].map(id=>({id}));
assert.equal(prefs.overviewServices(services).length,4);
runInNewContext("dashboardPrefs.services=['b','e']",prefs);
assert.equal(prefs.overviewServices(services).map(s=>s.id).join(','),'b,e');
prefs.localStorage={getItem:()=>JSON.stringify({widgets:['sites','sites','__proto__','resources'],poll:9,tone:'bad',services:['d','a']})};
runInNewContext('dashboardPrefs=readDashboardPrefs()',prefs);
assert.equal(prefs.readDashboardPrefs().widgets.join(','),'sites,resources');
assert.equal(prefs.readDashboardPrefs().poll,20);
assert.equal(prefs.readDashboardPrefs().tone,'mint');
assert.equal(prefs.overviewServices(services).map(s=>s.id).join(','),'d,a');
assert.equal(prefs.overviewServices([{id:'pin',mode:'pinned'},...services]).map(s=>s.id).join(','),'pin,d,a');
console.log('PASS automatic and custom dashboards with browser storage disabled');

{
  const ctx={location:{protocol:'http:',hostname:'router.test'},serviceGroupMeta:[]};
  runInNewContext(part('const profiles=', 'function normalize('),ctx);
  const item={id:'custom-example',name:'Demo',detail:'',group:'other',process:'demo',mode:'pinned',scheme:'https',port:4242};
  const d={services:[{id:'one'}],processes:[{name:'demo'}],listeners:[{protocol:'TCP',process:'demo',port:4242}],
    registry:{revision:1,profile:'eco',items:[item,{...item,id:'one',mode:'hidden',process:''}]}};
  ctx.resolveRegistry(d);
  ctx.resolveRegistry(d);
  assert.equal(d.services.length,1);
  assert.equal(d.services[0].href,'https://router.test:4242/');
  assert.equal(d.services[0].status,'up');
  assert.equal(d.services[0].controllable,false);
  d.listeners[0].process='other';
  ctx.resolveRegistry(d);
  assert.equal(d.services[0].status,'unknown');
  d.registry.items=[null];
  ctx.resolveRegistry(d);
  assert.equal(d.services[0].id,'one');
  assert.equal(d.profile,'standard');
  let calls=0;
  ctx.requestApi=async()=>++calls;
  runInNewContext(part('const pendingReads=', 'async function requestApi('),ctx);
  await Promise.all([ctx.api('snapshot'),ctx.api('snapshot')]);
  assert.equal(calls,1);
  await Promise.all([ctx.api('snapshot'),ctx.api('snapshot',null,'fresh=1'),ctx.api('save',{}),ctx.api('save',{})]);
  assert.equal(calls,5);
}

{
  const ctx={quickIds:[],state:{data:{now:50000,logs:[]}}};
  runInNewContext([part('function esc(', '\n'),part('const accessServices', 'function directProbeDetails('),
    part('function pathResult(', 'async function probeNetwork(')].join('\n'),ctx);
  const ok={checkedAt:50000,status:'ok'};
  const classify=status=>ctx.pairDiagnosis({...ok,status},ok,50000);
  assert.equal(classify('dns'),'Ошибка DNS');
  assert.equal(classify('restricted'),'Ответ HTTP');
  assert.equal(classify('tls'),'Ошибка TLS');
  assert.equal(classify('connect'),'Только через Mihomo');
  assert.equal(ctx.pairDiagnosis(ok,null,50000),'Доступно');
  assert.equal(ctx.pairDiagnosis(null,{...ok,status:'missing'},50000),'Проверить Mihomo');
  assert.equal(ctx.pairDiagnosis(ok,{...ok,checkedAt:49800},50000),'Разное время замеров');
  assert.equal(ctx.pairDiagnosis(ok,null,72000),'Обновите замер');
  assert.match(ctx.dnsAdvice({udp:ok,tcp:{status:'timeout'}}),/Только UDP/);
  assert.match(ctx.dnsAdvice({tcp:ok,udp:{status:'timeout'}}),/Только TCP/);
  assert.equal(ctx.dnsAdvice({udp:ok,tcp:ok}),'');
  assert.doesNotMatch(ctx.pathResult({device:'<img>',table:'<script>',target:'test'}),/<img>|<script>/);
  ctx.applySites({sites:[{id:'github',route:'proxy'},{id:'youtube',route:'direct'}]});
  assert.equal(runInNewContext('accessTests.dnsSite',ctx),'youtube');
  ctx.acceptPair({service:'youtube',direct:ok,mihomo:{status:'skipped'},checkedAt:50000});
  ctx.acceptPair({service:'youtube',direct:{status:'dns'},mihomo:{status:'skipped'},checkedAt:49000});
  assert.equal(runInNewContext("accessTests.comparisons.get('youtube').status",ctx),'ok');
  ctx.applySites({sites:[{id:'github',route:'proxy'}]});
  assert.equal(runInNewContext('accessTests.dnsSite',ctx),'');
  console.log('PASS network diagnosis, fresh pairs, DNS transports, proxy-only exclusions and path escaping');
}

const entries=['malicious request: /.git','Failed password for demo','https-dns-proxy: response code: 400','obsolete unauthenticated loopback RCI access','normal'].map((message,i)=>({message,source:i===1?'SSH':'OS',level:'E'}));
const index=context.logIndex(entries);
assert.equal(index.sources.get('OS'),4);
for(const key of ['scan','auth','dns','rci']) assert.equal(index.topics.get(key).length,1);
context.state={logTopic:'auth',search:' DEMO ',logLevel:'E',logSource:'SSH'};
assert.equal(context.selectedLogs(entries,index).length,1);
context.state.logLevel='W';
assert.equal(context.selectedLogs(entries,index).length,0);
for(const theme of ['classic','winter','glass','ocean','plum','aurora','graphite','contrast','constructor']){
  prefs.localStorage.getItem=()=>JSON.stringify({theme});
  assert.equal(prefs.readDashboardPrefs().theme,theme==='constructor'?'classic':theme);
}
console.log('PASS security categories, combined filters and theme preferences');

{
  const data={now:Date.parse('2027-01-01T00:02:00+03:00')/1000,time:'2027-01-01 00:02:00 +0300',uptimeSeconds:900};
  const ctx={state:{data},views:{ports:['Порты']},document:{querySelectorAll:()=>[]}};
  runInNewContext(part('function esc(', 'function fmtBytes(')+part('const recentLogWindowSeconds','function buildAlerts(')+part('function logLevelName(', 'let hiddenLogs'),ctx);
  const ts=t=>ctx.parseLogEpoch(t,data);
  assert.equal(ts('Дек 31 23:59:59'),data.now-121);
  assert.equal(ts('Jan  1 00:00:00'),data.now-120);
  assert.equal(ts('2026/12/31 23:59:59'),ts('2026-12-31T20:59:59Z'));
  assert.equal(ts('T+[  780.00'),data.now-120);
  assert.equal(ts('2026-12-31T18:00:00-03:00'),data.now-120);
  assert.equal(ts('2026-02-31 13:15:00'),null);
  assert.equal(ts('[123]'),null);
  assert.equal(ts('2027-01-01 01:00:00'),null);
  assert.equal(ctx.eventTime({message:'time="2026-12-31T21:00:00.123Z" warn',time:'2026-12-31T21:00:00Z'},data),data.now-119.877);
  const log=(time,source,message)=>({time,source,message,level:'E'});
  const rows=[
    log('Jan 1 00:01:59','Nginx','connect() failed (111: Connection refused) while connecting to upstream <script>'),
    log('Дек 31 23:59:59','DNS','https-dns-proxy: response code: 400'),
    log('Дек 31 23:59:58','DNS','https-dns-proxy: response code: 413'),
    log('Jan 1 00:00:00','Nginx','connect() failed (111: Connection refused) while connecting to upstream'),
    log('—','SSH','failed password'), log('—','custom','err'),log('—','custom','err')];
  const {timeline,issues,unknown}=ctx.eventAnalysis(rows,data);
  assert.equal(issues.length,5);
  assert.equal(unknown,3);
  assert.equal(issues[0].entries.length,2);
  assert.equal(ctx.eventContext(issues[0],timeline).length,1);
  assert.equal(ctx.eventContext(issues.find(g=>g.source==='SSH'),timeline).length,0);
  assert.match(ctx.analysisView(rows),/01\.01\.2027/);
  assert.doesNotMatch(ctx.analysisView(rows),/Nginx · Nginx/);
  assert.equal(ctx.eventContext(issues[0],timeline,30).length,0);
  assert.equal(ctx.eventContext(issues[0],timeline,300).length,2);
  assert.doesNotMatch(ctx.issueDetail(0),/<script>/);
  assert.match(ctx.issueDetail(0),/-120 с/);
  assert.equal(ctx.eventContext(issues[0],Array(10).fill(timeline[1])).length,8);
  console.log('PASS event analysis, year rollover, offsets, relative times, boundary and escaping');
}

{
  const data={now:Date.parse('2026-12-28T01:24:32+03:00')/1000,time:'2026-12-28 01:24:32 +0300'};
  const ctx={state:{data,networkInfo:{readAt:data.now,clients:[
    {mac:'02:00:00:00:00:01',ip:'192.0.2.1',interface:'br0'},
    {mac:'02:00:00:00:00:02',ip:'192.0.2.2',interface:'br0'}]}},
    panelRelease:{result:{state:'installed',stage:'complete',at:data.now}}};
  runInNewContext(part('const recentLogWindowSeconds','function buildAlerts(')+part('function logLevelName(', 'let hiddenLogs'),ctx);
  const event={source:'Nginx',time:'Dec 28 01:24:30',message:'connect() failed (111: Connection refused) while connecting to upstream, upstream: "http://127.0.0.1:4173/cgi-bin/api.sh?action=release-status"'};
  assert.equal(ctx.classifyEntry(event,data),'planned');
  assert.equal(ctx.classifyEntry({...event,message:event.message.replace('4173','4000')},data),'recent');
  const conflict={time:event.time,message:'"Bridge0": network conflict: hosts 02:00:00:00:00:01 and 02:00:00:00:00:02 have the same IPv4 address 192.0.2.1.'};
  assert.equal(ctx.classifyEntry(conflict,data),'resolved');
  ctx.state.networkInfo.readAt-=600;
  assert.equal(ctx.classifyEntry(conflict,data),'recent');
  console.log('PASS correlation and stale ARP');
}

import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import assert from 'node:assert/strict';
const source=readFileSync(new URL('../router-app/www/app.js',import.meta.url),'utf8');
function part(a,b) {
  const i=source.indexOf(a), j=source.indexOf(b,i+1);
  assert(i>=0 && j>i);
  return source.slice(i,j);
}
const context={state:{disclosures:{}},checkedTime:String};
runInNewContext([
  part('function esc(','\n'),
  part('const serviceLogSources','const longApiActions'),
  part('const serviceGuide','function appsView'),
  part('const quickIds',';')+';',
  part('const accessServices',';')+';',
  part('let telegramStatus','function updateBotDraft('),
].join('\n'),context);
assert.equal(context.telegramCard(),'');
context.statusData={mode:'linked',report:{at:1},queued:0,listening:true,scheduled:true,
  settings:{fast:true,alerts:true,updates:true,notes:false,sites:['youtube']}};
runInNewContext('telegramStatus=statusData',context);
const html=context.telegramCard();
assert.equal(html.match(/type="checkbox"/g).length,21);
assert.match(html,/dnsReport/);
assert.equal(html.match(/ checked/g).length,4);
assert.match(html,/Быстрый ответ активен/);
assert.match(html,/quietFrom/);
assert.match(html,/digestHour/);
assert.match(html,/alertScope/);
assert.match(html,/\/events/);
for(const cmd of ['/network','/vpn','/issues'])assert.ok(html.includes(cmd));
assert.match(context.botSchedule({digestHour:0,dnsReport:'daily',dnsHour:9,quietFrom:22,quietTo:7}),/00:11.*09:11.*22:00.*07:00/);
assert.equal(context.botSchedule({digestHour:-1,dnsReport:'off',quietFrom:0,quietTo:0}),'Плановые сводки отключены');
const data={logs:[],services:[{id:'monitor',name:'Control'}],processes:[{name:'ndnproxy'}],listeners:[]};
assert.match(context.serviceDirectory(data),/Нет порта/);
data.listeners.push({process:'ndnproxy',port:53,protocol:'UDP'});
const directory=context.serviceDirectory(data);
assert.match(directory,/Порт открыт/);
assert.match(directory,/data-source-link="Telegram Bot"/);
console.log('PASS Telegram settings and service directory');

context.state.data=data;
context.fmtClock=String;
context.availabilityDraft={services:['monitor','dns'],target:'1.1.1.1',autoRestart:true};
const checkedAt=Math.floor(Date.now()/1000);
context.availability={states:[
  {service:'monitor',status:'up',detail:'HTTP',checkedAt},
  {service:'dns',status:'down',detail:'<bad>',checkedAt,incident:true}
],events:[]};
runInNewContext(part('function availabilityMarkup','async function loadAvailability'),context);
const services=context.availabilityMarkup();
assert.match(services,/Проверка пройдена/);
assert.match(services,/сбой у DNS/);
assert.match(services,/&lt;bad&gt;/);
assert.doesNotMatch(services,/<bad>/);
assert.match(services,/availabilityRestart" type="checkbox" checked/);
console.log('PASS service health controls and incident summary');

const incidents=context.groupIncidents([
  {service:'xkeen',time:400,type:'restart',since:20,result:'up'},
  {service:'dns',time:350,type:'service',since:50,status:'up'},
  {service:'xkeen',time:300,type:'restart',since:20,result:'error'},
  {service:'dns',time:200,type:'service',since:50,status:'down'},
  {service:'xkeen',time:150,type:'service',since:20,status:'down'},
  {type:'network',time:100}
]);
assert.equal(incidents.length,2);
assert.equal(incidents[0].count,2);
assert.equal(incidents[0].end,'auto');
assert.equal(incidents[1].end,'up');
context.availability.states[0]={service:'monitor',checkedAt,incident:true,status:'down',blocked:3,failures:4,detail:'HTTP 000'};
assert.match(context.availabilityMarkup(),/Три попытки/);
context.availabilityDraft.observeOnly=['monitor'];
assert.match(context.availabilityMarkup(),/Только наблюдение/);
context.availability.states[0].checkedAt-=900;
assert.match(context.availabilityMarkup(),/Устаревшие результаты/);
console.log('PASS grouped incidents, stale status and automatic recovery limits');

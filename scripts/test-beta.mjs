import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import assert from 'node:assert/strict';
const src=readFileSync('router-app/www/app.js','utf8');
const part=(start,end)=>src.slice(src.indexOf(start),src.indexOf(end,src.indexOf(start)+1));
const ctx={themeNames:{winter:'demo'},profiles:{eco:{}},widgetTitles:{logs:'logs'},fastLinks:{owner:true},rssOptions:[4],builtinSites:[['telegram']]};
runInNewContext(part('function linkHealth(','function networkHealth(')+part('function deviceId(','let deviceQuery=')+
  part('function portableProfile(','function captureProfile(')+part('function profilePlan(','function profileView('),ctx);
const raw={format:'KeeneticControl',version:1,token:'EXCLUDED',rss:4,
  dashboard:{widgets:['logs'],theme:'winter',tone:'sky',density:'compact',layout:'auto',services:null,nic:'',links:['owner'],poll:60,owner:'EXCLUDED'},
  sites:[{id:'telegram',quick:true,route:'proxy',token:'EXCLUDED'}],
  registry:{profile:'eco',items:[{id:'custom-1',name:'EXCLUDED',detail:'EXCLUDED',mode:'auto',group:'other',process:'demo',scheme:'http',port:8080}]}};
const clean=ctx.portableProfile(raw);
assert.ok(!JSON.stringify(clean).includes('EXCLUDED'));
assert.equal(clean.sites[0].route,'proxy');
assert.equal(JSON.stringify(ctx.portableProfile(clean)),JSON.stringify(clean));
for(const bad of [{version:9},{dashboard:{...raw.dashboard,theme:'constructor'}},{sites:[...raw.sites,...raw.sites]},
  {registry:{...raw.registry,items:[{...raw.registry.items[0],scheme:'javascript'}]}},{rss:-1}])
  assert.throws(()=>ctx.portableProfile({...raw,...bad}));
const data={registry:{items:[{id:'keep'}]},processes:[],allServices:[]};
const plan=ctx.profilePlan(clean,data);
assert.equal(plan.items.length,2);
assert.equal(plan.items[1].name,'demo');
assert.equal(data.registry.items.length,1);
const clients=['br0','br0','br1'].map((iface,i)=>({ip:'192.0.2.'+i,interface:iface,mac:'02:00:00:00:00:01'}));
const rows=ctx.deviceRows(clients,new Set([ctx.deviceId(clients[0])]));
assert.equal(rows.length,2);
assert.equal(rows[0].fresh,true);
assert.equal(rows[1].ips.length,2);
const e={type:'network',address:'test',ok:true,time:1000};
const paths=ctx.linkHealth([e,{...e,ok:false,time:1300},{...e,time:99999}],1400);
assert.equal(paths[0].replies,1);
assert.equal(paths[0].total,2);
assert.equal(paths[0].ok,false);
assert.ok(ctx.linkHealth([e],2000)[0].stale);
console.log('PASS profile allowlist and migration, device identity, cached network events');

import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import assert from 'node:assert/strict';
const src=readFileSync('router-app/www/app.js','utf8');
const lib=src.slice(src.indexOf('const rssOptions='),src.indexOf('const PROCESS_PAGE_SIZE'));
const ctx={localStorage:{getItem(){throw Error('disabled')}}};
runInNewContext(lib,ctx);
const processRow=(rssKb,pid=19,start='120')=>({name:'worker',pid,start,rssKb,state:'S'});
const sample=(t,rows,uptimeSeconds=t)=>ctx.measureRss({now:t,model:'fixture',uptimeSeconds,processes:rows});
const frame=(t,...rows)=>sample(t,rows);
const restart=()=>runInNewContext('rssSession=null',ctx);
const testSignal=fn=>{
  restart();
  return Array.from({length:22},(_,i)=>frame(i*60,processRow(fn(i)*1024)));
};
const growth=testSignal(i=>10+i);
assert.equal(growth[10].warnings.length,0);
assert.equal(growth[11].warnings.length,1);
assert.equal(growth[11].warnings[0].delta,11264);
assert.equal(frame(1260,processRow(100)).rows[0].samples,22);
assert.match(ctx.rssTrace(growth.at(-1).rows[0]),/polyline/);
assert.doesNotMatch(ctx.rssTrace(growth.at(-1).rows[0]),/Infinity|NaN/);
assert.equal(frame(1320,processRow(90000,19,'121')).rows[0].samples,1);
assert.equal(sample(1380,[processRow(91000,19,'121')],5).rows[0].samples,1);
assert.equal(frame(1700,processRow(91000,19,'121')).rows[0].samples,1);
assert.equal(frame(1760).rows.length,0);
assert.equal(frame(1820,processRow(91000,19,'121')).rows[0].samples,1);
for(const signal of [i=>i>3?60:8,i=>i>1?60+i*.1:8,i=>8+Math.min(i,4),i=>10+(i%2)*8,i=>200+i,i=>20+i*.1]){
  assert.ok(testSignal(signal).every(r=>!r.warnings.length));
}
assert.ok(!testSignal(i=>Math.min(20,8+i)).at(-1).warnings.length);
restart();
assert.equal(frame(1,{pid:1,rssKb:4000},processRow(0),{...processRow(1),state:'Z'}).rows.length,0);
for(let i=0;i<600;i++){
  const rows=Array.from({length:350},(_,j)=>processRow(1000+j+i,j+1));
  assert.equal(sample(i*60,rows).rows.length,256);
}
assert.equal(runInNewContext('rssSession.tracks.size',ctx),256);
assert.equal(runInNewContext('Math.max(...Array.from(rssSession.tracks.values(),t=>t.points.length))',ctx),31);
runInNewContext('rssLimit=0',ctx);
assert.equal(frame(36000,processRow(9999)).rows.length,0);
assert.equal(runInNewContext('rssSession',ctx),null);
console.log('PASS RSS growth, spike, plateau, noise, PID reuse, reboot, sampling limits and disabled state');

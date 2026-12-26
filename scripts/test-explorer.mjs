import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import assert from 'node:assert/strict';

const source = readFileSync(new URL('../router-app/www/app.js', import.meta.url), 'utf8');
const part = (from, to) => source.slice(source.indexOf(from), source.indexOf(to, source.indexOf(from)));
const events = {}, calls = [], downloads = [];
const fileState = {volume:'USB',path:'docs'};
const context = {
  state:{view:'files'}, fileState, crypto, btoa,
  document:{addEventListener:(type,fn)=>events[type]=fn,querySelectorAll:()=>[]},
  render(){}, showToast(){}, $:()=>null,
  loadFiles(){ fileState.loading=false; },
  downloadFile:name=>downloads.push(name),
  async api(action,body) {
    calls.push([action,body.path]);
    if (action === 'files-upload-chunk') {
      if (body.path.endsWith('broken')) throw Error('interrupted');
      return {offset:body.offset + Buffer.from(body.data,'base64').length};
    }
  }
};
runInNewContext(part('function filePath(', 'function canLeaveEditor(') +
  part('function encodeFile(', 'async function writeFile(') +
  part('let draggedFile =', 'let downloading ='), context);
const target = {closest:()=>({dataset:{folder:'папка',dragName:'test.txt'}})};
const dataTransfer = {types:['Files'],items:[],setData(){},files:[
  new File(['x'],'broken'), new File([new Uint8Array(524289)],'test.txt')
]};
const event = {target,dataTransfer,preventDefault(){}};
events.drop(event);
await new Promise(resolve=>setImmediate(resolve));
assert.deepEqual(calls.map(c=>c[0]), ['files-upload-start','files-upload-chunk','files-upload-abort',
  'files-upload-start','files-upload-chunk','files-upload-chunk','files-upload-finish']);
assert.equal(calls.at(-1)[1],'docs/папка/test.txt');
assert.equal(fileState.loading,false);
events.dragstart(event);
events.drop(event);
assert.deepEqual(downloads,['test.txt']);
console.log('PASS folder drop, chunking, abort, queue, download zone');

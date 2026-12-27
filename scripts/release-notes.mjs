import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

export function releaseNotes(markdown, version) {
  const lines=markdown.replace(/\r\n?/g,'\n').split('\n');
  const matches=lines.flatMap((line,i)=>line.trimEnd()==='## '+version?[i]:[]);
  if(matches.length!==1)throw Error('Missing or duplicate release heading for '+version);
  const start=matches[0]+1;
  const end=lines.findIndex((line,i)=>i>=start && /^#{1,2}\s/.test(line));
  const body=lines.slice(start,end<0?undefined:end).join('\n').trim();
  if(!body)throw Error('Empty release notes for '+version);
  return body;
}

if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
  const version=readFileSync('VERSION','utf8').trim();
  if(process.argv[2] && process.argv[2]!=='v'+version)throw Error('Tag and VERSION differ');
  console.log(releaseNotes(readFileSync('CHANGELOG.md','utf8'),version));
}

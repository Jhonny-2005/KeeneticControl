import {releaseNotes} from './release-notes.mjs';
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
const sample='# History\r\n## 3.0.0\r\n\r\nNew\r\n### Details\r\n- Newest\r\n## 2.9.0\r\nPrevious\r\n## 2.8.0\r\nOld';
assert.equal(releaseNotes(sample,'3.0.0'),'New\n### Details\n- Newest');
assert.equal(releaseNotes(sample,'2.9.0'),'Previous');
assert.equal(releaseNotes(sample,'2.8.0'),'Old');
assert.throws(()=>releaseNotes(sample,'2.9'));
assert.throws(()=>releaseNotes(sample+sample,'3.0.0'));
assert.throws(()=>releaseNotes('## 1.0.0\n\n## 0.1.0\nOld','1.0.0'));
const history=readFileSync('CHANGELOG.md','utf8');
for(const [,version] of history.matchAll(/^## (\d+\.\d+\.\d+)$/gm)){
  assert.doesNotMatch(releaseNotes(history,version),/^## /m);
}
assert.ok(releaseNotes(history,readFileSync('VERSION','utf8').trim()));
console.log('PASS isolated release notes, including older tags and invalid sections');

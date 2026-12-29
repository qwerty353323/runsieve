// Independent two-stage oracle for six display blocks, then assemble one offline HTML file.
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { compare_blocks } from '../_build/js/release/build/demo/demo.js';

function direct(a,b,w) {
  let rank = 0;
  return Array.from(a, (value,i) => {
    const dropped = value === 'D' ? 1 : b[i] === 'D' ? 2 : null;
    const forced = value === 'N' ? 1 : value !== 'D' && b[i] === 'N' ? 2 : null;
    return {source:i*w, output:dropped ? null : rank++ * w, forced, dropped, length:1};
  });
}

function check(masks,w) {
  const x = direct(masks[0],masks[1],w);
  const y = direct(masks[2],masks[3],w);
  const changed = x.filter((a,i) => a.forced !== y[i].forced || a.dropped !== y[i].dropped);
  const both = (i) => !x[i].dropped && !y[i].dropped;
  const survival = x.filter((a,i) => !!a.dropped !== !!y[i].dropped).length*w;
  const flag = x.filter((a,i) => both(i) && !!a.forced !== !!y[i].forced).length*w;
  const shifted = x.filter((a,i) => both(i) && a.output !== y[i].output).length*w;
  for (let block=0; block<6; block++) {
    for (const output of [false,true]) {
      const point = block*w + (w-1);
      const {left,right,...stats} = JSON.parse(compare_blocks(...masks,w,point,output));
      assert.deepEqual(stats,{same:!survival && !flag,changed:changed.length*w,
        survival,flag,shifted,first:changed[0]?.source ?? null});
      for (const [side,rows] of [[left,x],[right,y]]) {
        const live = rows.filter(r => !r.dropped);
        const r = (output ? live : rows)[block];
        const end = r ? {...r,source:r.source+(w-1), output:r.output === null ? null : r.output+(w-1)} : null;
        assert.deepEqual(side.point,end);
        assert.equal(side.rows,live.length*w);
        assert.equal(side.pieces,rows.filter((r,i) => !i || r.dropped !== rows[i-1].dropped ||
          r.forced !== rows[i-1].forced).length);
        const expanded = [];
        for (const s of side.output) {
          assert(s.length % w === 0 && s.length > 0 && s.length <= 6*w);
          for (let j=0; j<s.length; j+=w) expanded.push({...s,source:s.source+j,output:s.output+j,length:1});
        }
        assert.deepEqual(expanded,live);
      }
    }
  }
}
for (let code=0; code<81; code++) {
  const rows = [0,1,2,3].map(j => Array.from({length:6},(_,i) =>
    'KDN'[Math.floor(((code+i*17)%81) / (3**j)) % 3]).join(''));
  check(rows,1);
  check(rows,357913941);
}
console.log('Verified 1,944 block queries in both coordinate systems.');
const read = name => readFile(new URL(name,import.meta.url),'utf8');
const binary = await readFile(new URL('../_build/js/release/build/demo/demo.js',import.meta.url));
const app = (await read('app.mjs')).replace('__ENGINE__',() =>
  'data:text/javascript;base64,' + binary.toString('base64'));
assert(!/<\/script/i.test(app));
const css = await read('style.css');
const html = (await read('index.html')).replace('/*__STYLE__*/',() => css).replace('/*__APP__*/',() => app);
assert(!/__ENGINE__|\/\*__(STYLE|APP)__\*\//.test(html));
const output = new URL('../_build/demo/index.html',import.meta.url);
await mkdir(new URL('.',output),{recursive:true});
await writeFile(output,html,'utf8');
console.log('Offline demo:',fileURLToPath(output));

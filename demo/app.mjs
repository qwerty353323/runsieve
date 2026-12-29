import { compare_blocks } from '__ENGINE__';

const presets = [
  ['KNDKNK','KKKNDK','KKNNDK','KNDKKK'],
  ['DKKKKK','KKKKKK','KKKKKD','KKKKKK'],
  ['NKNKKN','DKDKKD','DKDKKD','KKKKKK'],
  ['KNDKNK','KKKNDK','KNDKNK','KKKNDK']
];
const $ = id => document.getElementById(id);
const number = n => n.toLocaleString('en-US');
const names = { K: '保留', N: '置空', D: '删除' };
const next = { K:'N', N:'D', D:'K' };
let selected = 0, masks, row = 1, width = 1, result;
const byOutput = () => $('axis').value === 'output';
const maximum = () => byOutput() ? Math.max(result.left.rows, result.right.rows) : width * 6;

function add(parent, tag, value, cls) {
  const node = document.createElement(tag);
  if (value !== undefined) node.textContent = value;
  if (cls) node.className = cls;
  parent.append(node);
  return node;
}

function jump(offset, output) {
  row = offset;
  $('axis').value = output ? 'output' : 'source';
  render();
}

function lane(side, index) {
  const data = index ? result.right : result.left;
  const first = masks[index], second = masks[index+1];
  const panel = add($('lanes'), 'section', undefined, 'lane');
  panel.dataset.side = side;
  const heading = add(panel, 'div', undefined, 'lane-title');
  add(heading, 'b', side, 'tag');
  add(heading, 'h3', index ? '对照方案' : '基准方案');
  add(heading, 'span', number(data.rows) + ' 行输出 · ' + data.pieces + ' 个历史段');
  const grid = add(panel, 'div', undefined, 'grid');
  add(grid, 'span', '源块', 'row-title');
  for (let i=0; i<6; i++) {
    const b = add(grid, 'button', i, 'source');
    b.setAttribute('aria-label', side + ' 源块 ' + i + '，追查源行 ' + i*width);
    b.setAttribute('aria-pressed', String(data.point !== null && Math.floor(data.point.source/width) === i));
    b.id = 's' + index + '-' + i;
    b.onclick = () => jump(i*width, false);
  }
  for (const [stage, flags] of [first, second].entries()) {
    const title = '第' + (stage+1) + '轮';
    add(grid, 'span', title, 'row-title');
    for (let j=0; j<6; j++) {
      const skipped = stage === 1 && first[j] === 'D';
      const value = flags[j];
      const b = add(grid, 'button', skipped ? '—' : names[value], skipped ? 'skipped' : value);
      b.id = 'm' + (index+stage) + '-' + j;
      const prefix = side + ' ' + title + ' 源块 ' + j;
      b.disabled = skipped;
      b.setAttribute('aria-label', prefix + (skipped ? ' 未进入' : ' ' + names[value] + '，点击改为' + names[next[value]]));
      b.onclick = () => {
        masks[index+stage] = flags.slice(0,j) + next[value] + flags.slice(j+1);
        render();
      };
    }
  }
  const strip = add(panel, 'div', undefined, 'strip');
  add(strip, 'span', '输出', 'row-title');
  if (!data.rows) add(strip, 'em', '全部删除');
  // Split only the six display blocks. A run of 357,913,941 rows is
  // still a single button; output ranges and events come from MoonBit.
  for (const span of data.output) {
    for (let i=0; i<span.length; i+=width) {
      const pos = span.output + i;
      const source = (span.source + i) / width;
      const b = add(strip, 'button', undefined, span.forced ? 'N' : 'K');
      b.id = 'o' + index + '-' + source;
      add(b, 'b', source);
      add(b, 'small', span.forced ? '空·' + span.forced : '原值');
      b.setAttribute('aria-label', side + ' 源块 ' + source + '，追查输出行 ' + pos);
      b.onclick = () => jump(pos,true);
    }
  }
}

function route(side, data, second) {
  const line = add($('path'), 'div', undefined, 'path-row');
  line.dataset.side = side;
  add(line, 'b', side, 'tag');
  const hit = data.point;
  if (!hit) {
    add(line, 'span', '没有这个输出行。');
    return;
  }
  const source = Math.floor(hit.source/width);
  add(line, 'span', '源行 ' + number(hit.source));
  for (let stage=1; stage<=2; stage++) {
    add(line, 'i', '→');
    const event = '第 ' + stage + ' 轮';
    if (hit.dropped === stage) {
      add(line, 'span', event + '删除', 'D');
      return;
    }
    if (hit.forced === stage) {
      add(line, 'span', event + '首次置空', 'N');
    } else if (stage === 2 && second[source] === 'N') {
      // Repeated forces are visible in the controls, not stored in AuditTrail.
      add(line, 'span', event + '再次置空', 'N');
    } else {
      add(line, 'span', event + '保留', 'K');
    }
  }
  add(line, 'i', '→');
  add(line, 'span', '输出行 ' + number(hit.output));
}

function render() {
  const focus = document.activeElement?.id;
  const out = byOutput();
  result = JSON.parse(compare_blocks(...masks, width, row, out));
  if ('error' in result) throw new Error(result.error);
  if (out && maximum() && row >= maximum()) return jump(0,true);
  const {same,changed,survival,flag,shifted,first,left,right} = result;
  for (const b of document.querySelectorAll('[data-case]')) {
    const i = Number(b.dataset.case);
    b.setAttribute('aria-pressed', String(i === selected && presets[i].every((x,j) => x === masks[j])));
  }
  $('label').textContent = same ? '合成计划相同' : '合成计划不同';
  $('headline').textContent = same ? (changed ? '输出相同，历史不同' : '去留与首次置空历史一致') :
    (survival ? '两种方案保留的源行不同' : '保留同一批行，置空标记不同');
  $('detail').textContent = changed ? '首个差异在源行 ' + number(first) + '。共同保留的行中，' +
    number(flag) + ' 行的最终置空标记不同。' : '试着改变任意一格，再对照两条路径。';
  $('changed').textContent = number(changed);
  $('survival').textContent = number(survival);
  $('shifted').textContent = number(shifted);
  $('unit').textContent = '每块 ' + number(width) + ' 行 · 空·1 / 空·2 表示首次置空轮次';
  $('lanes').replaceChildren();
  lane('A',0);
  lane('B',2);
  $('first').disabled = first === null;
  $('row').value = row;
  $('row').removeAttribute('aria-invalid');
  $('hint').removeAttribute('role');
  const limit = maximum();
  $('hint').textContent = limit ? '从 0 开始，本次可查 0 至 ' + number(limit-1) +
    (out ? '。两边的输出行号不一定对应同一源行。' : '。也可以点上方的源块编号或输出块。') : '两边都没有输出，请改查源行。';
  $('path').replaceChildren();
  route('A',left,masks[1]);
  route('B',right,masks[3]);
  if (focus && $(focus) && document.activeElement.id !== focus) $(focus).focus({preventScroll:true});
}

function preset(i) {
  selected = i;
  masks = presets[i].slice();
  jump([1,1,0,1][i] * width,false);
}
for (const b of document.querySelectorAll('[data-case]')) b.onclick = () => preset(Number(b.dataset.case));
$('reset').onclick = () => preset(selected);
$('scale').onchange = () => {
  const block = Math.floor(row/width);
  width = Number($('scale').value);
  row = block * width;
  render();
};
$('axis').onchange = () => { row = 0; render(); };
$('first').onclick = () => jump(result.first,false);
$('search').onsubmit = e => {
  e.preventDefault();
  const text = $('row').value.trim();
  if (!/^[0-9]+$/.test(text) || Number(text) >= maximum()) {
    $('hint').setAttribute('role','alert');
    $('hint').textContent = maximum() ? '请输入 0 到 ' + number(maximum()-1) + ' 之间的整数。' : '两边都没有输出，请改查源行。';
    $('row').setAttribute('aria-invalid','true');
    $('row').focus();
    $('path').replaceChildren();
    return;
  }
  row = Number(text);
  render();
};
preset(0);

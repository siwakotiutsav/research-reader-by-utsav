// Input is baseline-ordered, in fractional page coordinates.
export function regions(rows) {
  let found = false;
  function split(lines, depth = 0) {
    if (depth >= 2 || lines.length < 6) return lines;
    const prose = lines.filter(l => l.right-l.left >= .10 && l.text.length >= 5 && !l.text.includes('|'));
    let cut, score = 0;
    for (let k=18; k<=82; k++) {
      const x=k/100;
      if (lines.some(l=>l.left<x-.002 && l.right>x+.002)) continue;
      const a=prose.filter(l=>l.right<=x+.002), b=prose.filter(l=>l.left>=x-.002);
      const support=Math.min(a.length,b.length);
      if (support<3 || support<=score) continue;
      if (Math.min(a.at(-1).bottom,b.at(-1).bottom)-Math.max(a[0].top,b[0].top)<.035) continue;
      cut=x;
      score=support;
    }
    if (!cut) return lines;
    found=true;
    const left=split(lines.filter(l=>l.right<=cut+.002),depth+1);
    const right=split(lines.filter(l=>l.left>=cut-.002),depth+1);
    const offset=1+Math.max(...left.map(l=>l.col??0));
    return [...left.map(l=>({...l,col:l.col??0})), ...right.map(l=>({...l,col:offset+(l.col??0)}))];
  }
  const out=[], band=[];
  for (const l of rows) {
    const detached=band.length && l.top-band.at(-1).bottom>1.25*(l.bottom-l.top) &&
      /^(fig(?:ure)?\.?\s*\d|table\s*\d)/i.test(l.text) &&
      !rows.some(other=>other!==l&&Math.abs(other.top-l.top)<(l.bottom-l.top)*.6);
    const hasRowSibling = rows.some(
      (other) => other !== l && Math.abs(other.top - l.top) < (l.bottom - l.top) * 0.6,
    );
    const spansCenter =
      !hasRowSibling &&
      l.left < 0.45 &&
      l.right > 0.55 &&
      l.right - l.left > 0.52 &&
      Math.abs((l.left + l.right) / 2 - 0.5) < 0.12;
    if (detached || spansCenter || l.right-l.left>.69 || (l.left<.39 && l.right>.61 && /^(fig(?:ure)?\.?\s*\d|table\s*\d|\|)/i.test(l.text))) {
      out.push(...split(band),l);
      band.length=0;
    } else band.push(l);
  }
  out.push(...split(band));
  return found ? out : null;
}

export function gridRows(rows) {
  const result=[];
  let table=false;
  for(let i=0;i<rows.length;i++){
    const first=rows[i];
    const caption=/^(?:table|tab\.?)\s*\d+[a-z]?\s*[:.\-—–]/i;
    if(caption.test(first.text)) table=true;
    else if(table){
      const h=first.bottom-first.top;
      let end=i+1;
      while(end<rows.length && Math.abs(rows[end].top-first.top)<h*.55 && rows[end].left>=rows[end-1].right) end++;
      const cells=rows.slice(i,end);
      const numeric=c=>/^[+-]?\d/.test(c.text);
      if(cells.length>=2 && cells.every(c=>c.text.length<=42) && first.top-result.at(-1).bottom<h*2.5 &&
        (cells.slice(1).some(numeric) || (caption.test(result.at(-1).text) && rows.slice(end,end+cells.length).some(numeric)))){
        result.push({...first,right:cells.at(-1).right,bottom:Math.max(...cells.map(c=>c.bottom)),text:'|'+cells.map(c=>c.text).join('|')+'|'});
        i=end-1;
        continue;
      }
      table=first.text.includes('|');
    }
    result.push(first);
  }
  return result;
}

export function tableRange(rows){
  if(rows.length<3)return '';
  const grid=rows.map(r=>r.replace(/^\||\|$/g,'').split('|').map(s=>s.trim()));
  const header=grid[0];
  if(grid.some(r=>r.length!==header.length||r.includes('')))return '';
  for(let col=1;col<header.length;col++){
    const label=header[col];
    if(!/[A-Za-z]/.test(label)||label.length>48)continue;
    const values=grid.slice(1).map(r=>r[col]);
    if(!values.every(v=>/^[+-]?\d+(?:\.\d+)?%?$/.test(v)&&v.endsWith('%')===values[0].endsWith('%')))continue;
    values.sort((a,b)=>parseFloat(a)-parseFloat(b));
    return ' Across '+values.length+' rows, '+label+' ranges from '+values[0]+' to '+values.at(-1)+'.';
  }
  return '';
}

export function explainEquation(text){
  const number=text.match(/\(\s*(\d+(?:\.\d+)?[a-z]?)\s*\)$/);
  const core=(number?text.slice(0,number.index):text).trim();
  if(/^(p|n|r|CI)\s*[<>=≤≥]\s*[\d.]+[%.]?$/i.test(core))return null;
  const compact=core.replace(/\s+/g,'');
  if(/^E=mc(²|\^2)$/.test(compact))return 'Energy equals mass times the speed of light squared.';
  if(compact==='F=ma')return 'Force equals mass times acceleration.';
  if(!/^(\$\$|\\\[)/.test(core) && (!/[=≈∑∫∝]|\\(sum|int|frac)\b/.test(core)||/\b[A-Za-z]{4,}\b/.test(core.replace(/\\[a-z]+/gi,''))))return null;
  if(/^[a-z]=[a-z]\/[a-z]$/i.test(compact))return compact[0]+' is the ratio of '+compact[2]+' to '+compact[4]+'.';
  if(/^[a-z]=[a-z0-9](?:[+*/×-][a-z0-9]|²|³|\^[23])?$/i.test(compact))
    return compact.replace('=',' equals ').replace('+',' plus ').replace('-',' minus ').replace(/[×*]/,' times ').replace('/',' divided by ').replace(/²|\^2/,' squared').replace(/³|\^3/,' cubed')+'.';
  const label=number?'Equation '+number[1]:'This equation';
  if(/∑|\\sum\b/.test(core))return label+' contains a sum.';
  if(/∫|\\int\b/.test(core))return label+' contains an integral.';
  return number?'See equation '+number[1]+' in the paper.':'See the equation in the paper.';
}

// Compare baselines in page coordinates before PDF.js items become lines.
export function cleanRaisedSpans(items) {
  const supMap={'⁰':'0','¹':'1','²':'2','³':'3','⁴':'4','⁵':'5','⁶':'6','⁷':'7','⁸':'8','⁹':'9','⁻':'-','⁺':'+'};
  const normSup=s=>[...s].map(c=>supMap[c]??c).join('');
  const removed=new Set(), powers=new Map();
  for (const mark of items) {
    const t=normSup(mark.text.trim());
    if(!/^[+−-]?\d+(?:\s*[,–—−-]\s*\d+)*$/.test(t))continue;
    let base;
    for(const candidate of items){
      const h=candidate.bottom-candidate.top, gap=mark.left-candidate.right;
      const rise=candidate.bottom-mark.bottom;
      if(mark.fontSize>=.78*candidate.fontSize || gap<-.15*h || gap>h || rise<h*.15 || rise>h*.85)continue;
      if(!base||candidate.right>base.right)base=candidate;
    }
    if(!base)continue;
    if(/(?:\b(?:[a-zA-Z]|cm|mm|km|nm|µm|μm|kg|mol)|\d|\))$/.test(base.text.trimEnd())&&/^[+−-]?\d+$/.test(t))powers.set(base,'^'+t);
    removed.add(mark);
  }
  return items.filter(i=>!removed.has(i)).map(i=>powers.has(i)?{...i,text:i.text.trimEnd()+powers.get(i)}:i);
}

// Unit symbols are case sensitive and only expanded after a measurement.
const units = {
  Hz:'hertz', kHz:'kilohertz', MHz:'megahertz', GHz:'gigahertz',
  m:'meters', cm:'centimeters', mm:'millimeters', µm:'micrometers', μm:'micrometers', nm:'nanometers',
  s:'seconds', ms:'milliseconds', µs:'microseconds', μs:'microseconds',
  eV:'electron volts', keV:'kilo electron volts', MeV:'mega electron volts', GeV:'giga electron volts',
  Gy:'gray', mGy:'milligray', Sv:'sieverts', mSv:'millisieverts', T:'tesla', mT:'millitesla',
  kg:'kilograms', mg:'milligrams', mL:'milliliters', dB:'decibels', µV:'microvolts', μV:'microvolts',
};
const measurement = new RegExp('(\\d)\\s*('+Object.keys(units).join('|')+')(?![a-zA-Z])','g');
const digits = s => [...s].map(c=>'⁰¹²³⁴⁵⁶⁷⁸⁹'.indexOf(c)).join('');
function integer(n){
  const small='zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen'.split(' ');
  if(n<20)return small[n];
  if(n<100)return 'zero ten twenty thirty forty fifty sixty seventy eighty ninety'.split(' ')[Math.floor(n/10)]+(n%10?'-'+small[n%10]:'');
  return small[Math.floor(n/100)]+' hundred'+(n%100?' '+integer(n%100):'');
}

export function science(text) {
  return text
    .replace(/(\d+(?:\.\d+)?)\s*×\s*10⁻([¹²³⁴⁵⁶⁷⁸⁹⁰]+)/g,(_,n,e)=>n+' times ten to the negative '+digits(e))
    .replace(/\b(EEG|EOG|EMG|ECG|MRI|CT|CNN|RNN|LSTM|AUC|ROC|SNR|FFT|DFT|PSD|DNA|RNA|GPU|CPU|TPU)\b/g,s=>[...s].join(' '))
    .replace(/\bPET(?=\s+(?:scan|imaging|data|images?)\b)/gi,'P E T')
    .replace(/([⁰¹²³⁴⁵⁶⁷⁸⁹]+)(?=(?:C|H|F|I|O|N|U|Co|Cs|Tc)\b)/g,s=>digits(s)+' ')
    .replace(/(\d)⁻?([⁰¹²³⁴⁵⁶⁷⁸⁹]+)/g,(s,d,n)=>d+'^'+(s.includes('⁻')?'-':'')+digits(n))
    .replace(/([₀-₉]+)/g,s=>' subscript '+[...s].map(c=>c.charCodeAt(0)-8320).join('')+' ')
    .replace(/(\d)\s*×\s*10\^/g,'$1 times 10^')
    .replace(/\b(\d+(?:\.\d+)?)[eE]([+-]?\d+)\b/g,'$1 times 10^$2')
    .replace(/(\d)\s*(m|cm|mm|kg|mg|Gy)\/(s|kg|mL|m|cm|mm)(?![a-z])/g,(_,n,a,b)=>n+' '+units[a]+' per '+units[b].replace(/s$/,''))
    .replace(/(?<![\d.−—–-])\b([1-9]\d{2})\s*Hz\b/g,(_,n)=>integer(Number(n))+' hertz')
    .replace(measurement,(_,n,u)=>n+' '+units[u])
    .replace(/\b(seconds|meters|centimeters|millimeters|kilograms)⁻([¹²³])/g,(_,unit,e)=>unit+' to the power of minus '+digits(e))
    .replace(/([pPrRβχ]|[\d²])\s*(<=|>=|≤|≥|<|>|=|±|×)\s*(?=[−-]?[\d.])/g,(_,a,o)=>a+' '+({'<':'less than','>':'greater than','=':'equals','±':'plus or minus','×':'times','≤':'less than or equal to','≥':'greater than or equal to','<=':'less than or equal to','>=':'greater than or equal to'})[o]+' ')
    .replace(/(^|[\s([=])[-−](?=\d)/g,'$1minus ')
    .replace(/(\d)%/g,'$1 percent')
    .replace(/(\d)[:](?=\d)/g,'$1 to ')
    .replace(/(\d)\/(?=\d)/g,'$1 over ')
    .replace(/[θσδεηκνρτφχψωΣΓ]/g,c=>' '+['theta','sigma','delta','epsilon','eta','kappa','nu','rho','tau','phi','chi','psi','omega','sigma','gamma']['θσδεηκνρτφχψωΣΓ'.indexOf(c)]+' ');
}

export function dictionary(raw) {
  const terms = new Map();
  for(const line of raw.split('\n').slice(0,200)){
    const at=line.indexOf('=');
    const term=line.slice(0,at).trim(), value=line.slice(at+1).trim();
    if(at>0 && term && value) terms.set(term,value);
  }
  if(!terms.size)return text=>text;
  const choices=[...terms.keys()].sort((a,b)=>b.length-a.length).map(s=>s.replace(/[.*+?^$()|[\]\\{}]/g,'\\$&'));
  const re=new RegExp('(?<![\\p{L}\\d])('+choices.join('|')+')(?![\\p{L}\\d])','gu');
  return text=>text.replace(re,key=>terms.get(key));
}

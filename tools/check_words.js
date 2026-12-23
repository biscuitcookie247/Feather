// node check_words.js words.json out.json  (needs npm: nspell dictionary-en)
const fs=require('fs'),nspell=require('nspell');
const dir=require('path').dirname(require.resolve('dictionary-en'));
const sp=nspell(fs.readFileSync(dir+'/index.aff'),fs.readFileSync(dir+'/index.dic'));
const out={};for(const w of JSON.parse(fs.readFileSync(process.argv[2]))){
 if(sp.correct(w))out[w]='lower';else if(sp.correct(w[0].toUpperCase()+w.slice(1)))out[w]='Cap';}
fs.writeFileSync(process.argv[3],JSON.stringify(out));

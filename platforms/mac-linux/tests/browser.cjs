// Run with node tests/browser.cjs /path/to/chromium. Uses an isolated browser profile.
const fs=require('node:fs'), os=require('node:os'), path=require('node:path');
const {spawnSync}=require('node:child_process'), {pathToFileURL}=require('node:url');
const assert=require('node:assert/strict');
const browser=process.argv[2];
if(!browser)throw Error('Provide a Chromium executable');
const fixture=fs.mkdtempSync(path.join(os.tmpdir(),'aretha-browser-'));
const source=path.resolve(__dirname,'../src');
try {
  for(const name of ['main','preview']){
    const page=name==='main'?'index':'preview';
    const script=name==='main'?'renderer':'preview';
    for(const f of [script+'.js','styles.css'])fs.copyFileSync(path.join(source,f),path.join(fixture,f));
    const html=fs.readFileSync(path.join(source,page+'.html'),'utf8')
      .replace('<script src=', '<script src="bridge.js"></script><script src=')
      .replace('</body>','<script src="exercise.js"></script></body>');
    fs.writeFileSync(path.join(fixture,'page.html'),html);
    fs.writeFileSync(path.join(fixture,'bridge.js'), `
      let statusListener,previewListener,copied,closed=false;
      const errors=[];window.addEventListener('error', e=>errors.push(e.message));
      window.arethaVoice={
        state:async()=>({state:'idle',message:'Pronto.',autoPaste:false,selectedDevice:'mic'}),
        devices:async()=>({devices:['mic']}),selectDevice:async()=>{},setAutoPaste:async()=>{},
        onStatus:fn=>statusListener=fn,onPreviewText:fn=>previewListener=fn,
        previewReady:()=>previewListener('Olá!'),copy:async v=>copied=v,previewClose:()=>closed=true,
        toggle:()=>statusListener({state:'recording',message:'Gravando'}),cancel:()=>statusListener({state:'idle',message:'Cancelado'})
      };`);
    const exercise=name==='main'?`
      if(document.querySelector('#device').value!=='mic')throw Error('device');
      document.querySelector('#toggle').click();
      if(!document.querySelector('#status-dot').classList.contains('active'))throw Error('recording');
      document.querySelector('#cancel').click();
      if(document.querySelector('#status').textContent!=='Cancelado')throw Error('cancel');
    `:`
      const editor=document.querySelector('#transcript');
      if(editor.value!=='Olá!')throw Error('preview');
      editor.value='Texto revisado';document.querySelector('#copy').click();await Promise.resolve();
      if(copied!==editor.value || !closed)throw Error('copy');
    `;
    fs.writeFileSync(path.join(fixture,'exercise.js'),`setTimeout(async()=>{try{${exercise}
      if(errors.length)throw Error(errors.join(', '));
      if(document.documentElement.scrollWidth>window.innerWidth)throw Error('horizontal overflow');
      document.body.dataset.qa='pass';}catch(e){document.body.dataset.qa=e.message}},20);`);
    const result=spawnSync(browser,['--headless','--in-process-gpu','--disable-gpu','--disable-background-networking','--no-first-run',
      '--user-data-dir='+path.join(fixture,'profile'),'--window-size=540,420','--virtual-time-budget=700',
      '--dump-dom',pathToFileURL(path.join(fixture,'page.html')).href],{timeout:20000,encoding:'utf8',windowsHide:true});
    assert.ok(result.stdout?.includes('data-qa="pass"'),result.error?.message || (result.stderr||'') .slice(-500) + (result.stdout||'').slice(-800));
    console.log(page+' rendered and passed');
  }
}finally{fs.rmSync(fixture,{recursive:true,force:true,maxRetries:3});}

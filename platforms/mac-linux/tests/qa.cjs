const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const {EventEmitter} = require('node:events');
const {PassThrough} = require('node:stream');
const {setTimeout: delay} = require('node:timers/promises');
const src = path.resolve(__dirname, '../src');

function sample(silent) {
  const wav = Buffer.alloc(44+32000);
  wav.write('RIFF'); wav.writeUInt32LE(wav.length-8,4); wav.write('WAVEfmt ',8);
  wav.writeUInt32LE(16,16); wav.writeUInt16LE(1,20); wav.writeUInt16LE(1,22);
  wav.writeUInt32LE(16000,24); wav.writeUInt32LE(32000,28); wav.writeUInt16LE(2,32); wav.writeUInt16LE(16,34);
  wav.write('data',36); wav.writeUInt32LE(32000,40); if(!silent)wav.writeInt16LE(1,44);
  return wav;
}

async function until(check) {
  for (let i = 0; i < 250; i++) { if (check()) return; await delay(4); }
  throw Error('Timeout');
}

async function desktop(t, opts = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'qa-aretha-'));
  t.after(() => fs.rmSync(root, {recursive:true,force:true}));
  const platform = opts.platform || 'linux';
  const runtime = path.join(root, platform === 'linux' ? 'aretha-voice-pt/runtime' : 'Library/Application Support/Aretha Voice PT/runtime');
  for (const file of ['bin/whisper-cli','models/ggml-base.bin']) {
    const dest = path.join(runtime,file);
    fs.mkdirSync(path.dirname(dest),{recursive:true}); fs.writeFileSync(dest,'fixture');
  }
  fs.writeFileSync(path.join(root,'ffmpeg'),'fixture');
  fs.writeFileSync(path.join(root,'config.json'),opts.config || JSON.stringify({device:'0',autoPaste:true}));
  const sessions = path.join(root,'recordings');
  for(const d of ['session-aBC123','other']) fs.mkdirSync(path.join(sessions,d),{recursive:true});
  const calls=[], windows=[], copied=[], hotkeys=new Map(), ipc=new Map();
  let focus = '123', recognition, ready, finished, hotkeyOK = opts.hotkeys !== false;
  const app = Object.assign(new EventEmitter(), {
    isPackaged:false, requestSingleInstanceLock:()=>true, setDesktopName(){},setName(){},
    whenReady:async()=>{}, getPath:()=>root,getLoginItemSettings:()=>({}),quit(){}
  });
  class Window extends EventEmitter {
    static getFocusedWindow(){return null}
    constructor(){super();windows.push(this);this.webContents={send(){}};}
    show(){} focus(){} hide(){this.hidden=true} showInactive(){} isDestroyed(){return false}
    loadFile(){} close(){this.emit('closed')}
  }
  const electron = {app,BrowserWindow:Window, clipboard:{writeText:v=>copied.push(v)},
    globalShortcut:{register:(key,fn)=>{hotkeys.set(key,fn);return hotkeyOK},unregister(){},unregisterAll(){}},
    ipcMain:{handle:(name,fn)=>ipc.set(name,fn)},Menu:{buildFromTemplate(){},setApplicationMenu(){}},
    Notification:{isSupported:()=>false},systemPreferences:{askForMediaAccess:async()=> opts.allowed !== false}};
  function spawn(file,args){
    calls.push({file,args});
    const child=Object.assign(new EventEmitter(),{stdout:new PassThrough(),stderr:new PassThrough(),exitCode:null,signalCode:null});
    function end(code){if(child.exitCode!==null)return;child.exitCode=code;child.emit('close',code,null)}
    child.kill=()=>{setImmediate(()=>end(255));return true};
    setImmediate(()=>{
      child.emit('spawn');
      if(args.includes('-list_devices')){child.stderr.write('AVFoundation video devices:\n[0] Webcam\nAVFoundation audio devices:\n[0] Microphone\n');end(1)}
      else if(file==='pactl'){child.stdout.write('1\tmicrofone\tpulse\n2\tsaida.monitor\tpulse\n');end(0)}
      else if(args.includes('-of')){
        recognition=()=>{if(args.includes('-otxt')) fs.writeFileSync(args[args.indexOf('-of')+1]+'.txt',opts.empty?'':'Olá, mundo.');end(opts.fail?1:0)};
        if(!opts.pause)recognition();
      } else if(args.includes('-ar')){fs.writeFileSync(args.at(-1),sample(opts.silent));ready=true}
      else if(opts.pasteError && (args.includes('key') || args.includes('keystroke "v" using {command down}')))end(1);
      else {child.stdout.write(focus);end(0)}
    });
    return child;
  }
  const mocks={'./audio':require('../src/audio'),electron,'node:os':{homedir:()=>root,tmpdir:()=>root},'node:child_process':{spawn}};
  vm.runInNewContext(fs.readFileSync(path.join(src,'main.js'),'utf8'),{require:id=>mocks[id]||require(id),console,
    process:{platform,env:{PATH:root,XDG_DATA_HOME:root,XDG_SESSION_TYPE:opts.wayland?'wayland':'x11'},argv:[]},
    __dirname:src,setTimeout,clearTimeout});
  await until(()=>hotkeys.size>0);
  const invoke=(name,...args)=>ipc.get('voice:'+name)({},...args);
  const state=()=>invoke('state').state;
  async function record(byKey=true){
    if(byKey)hotkeys.get('Alt+A')();else void invoke('toggle');
    await until(()=>ready && state()==='recording');
  }
  function stop(){finished=invoke('toggle');return finished}
  return {calls,windows,copied,root,sessions,invoke,state,record,stop,focus:v=>focus=v,
    recognizing:()=>Boolean(recognition),hotkeys,finished:()=>finished};
}

test('startup removes only old sessions in the private recordings folder',async t=>{
  const d=await desktop(t);assert.deepEqual(fs.readdirSync(d.sessions),['other']);
});
test('invalid JSON shape can start and defaults to manual review',async t=>{
  const d=await desktop(t,{config:'null'});assert.equal(d.invoke('state').autoPaste,false);
});
for(const platform of ['linux','darwin']) test('enumeration filters non-microphone sources on '+platform,async t=>{
  const d=await desktop(t,{platform});const devices=(await d.invoke('devices')).devices;
  assert.equal(devices.length,1);assert.equal(platform==='linux'?devices[0]:devices[0].name,platform==='linux'?'microfone':'Microphone');
});
for(const [name,opts] of Object.entries({button:{},wayland:{wayland:true},conflict:{hotkeys:false},focusChanged:{}}))
  test('manual delivery on '+name,async t=>{
    const d=await desktop(t,opts);await d.record(!['button','conflict'].includes(name));if(name==='focusChanged')d.focus('456');
    await d.stop();assert.equal(d.state(),'preview');assert.deepEqual(d.copied,[]);
    d.invoke('preview-close');await until(()=>fs.readdirSync(d.sessions).length===1);
  });
for(const platform of ['darwin','linux'])test('capture, TXT export and auto-paste on '+platform,async t=>{
  const d=await desktop(t,{platform});await d.record();await d.stop();
  assert.equal(d.state(),'idle');assert.deepEqual(d.copied,['Olá, mundo.']);
  const args=d.calls.find(c=>c.args.includes('-ar')).args;
  assert.equal(args[args.indexOf('-f')+1],platform==='linux'?'pulse':'avfoundation');
  assert.equal(args[args.indexOf('-ar')+1],'16000');
  assert.ok(d.calls.some(c=>c.args.includes('-otxt') && c.args.includes('pt')));
  assert.deepEqual(fs.readdirSync(d.sessions),['other']);
});
test('cancel capture and repeat cancel do not deliver text',async t=>{
  const d=await desktop(t);await d.record();await Promise.all([d.invoke('cancel'),d.invoke('cancel')]);
  assert.equal(d.state(),'idle');assert.deepEqual(d.copied,[]);assert.equal(d.recognizing(),false);
});
test('cancel during recognition removes session and suppresses delivery',async t=>{
  const d=await desktop(t,{pause:true});await d.record();const completion=d.stop();
  await until(d.recognizing);await d.invoke('cancel');await completion;
  assert.equal(d.state(),'idle');assert.deepEqual(d.copied,[]);assert.deepEqual(fs.readdirSync(d.sessions),['other']);
});
for(const opts of [{empty:true},{fail:true}])test('recognition failure '+JSON.stringify(opts),async t=>{
  const d=await desktop(t,opts);await d.record();await d.stop();
  assert.equal(d.state(),'idle');assert.deepEqual(d.copied,[]);assert.deepEqual(fs.readdirSync(d.sessions),['other']);
});
test('microphone permission refusal leaves no session',async t=>{
  const d=await desktop(t,{platform:'darwin',allowed:false});await d.invoke('toggle');
  assert.equal(d.state(),'idle');assert.deepEqual(fs.readdirSync(d.sessions),['other']);
});
test('development launcher rejects autostart changes',async t=>{
  const d=await desktop(t);await assert.rejects(d.invoke('start-at-login',true));assert.equal(d.invoke('state').startAtLogin,false);
});
for(const platform of ['linux','darwin'])test('paste refusal opens editable preview on '+platform,async t=>{
  const d=await desktop(t,{platform,pasteError:true});await d.record();await d.stop();
  assert.equal(d.state(),'preview');assert.deepEqual(d.copied,['Olá, mundo.']);
  d.invoke('copy','Texto editado');assert.equal(d.copied.at(-1),'Texto editado');
  await d.invoke('cancel');assert.deepEqual(fs.readdirSync(d.sessions),['other']);
});
test('parallel preference updates leave parseable and current JSON',async t=>{
  const d=await desktop(t);await Promise.all([d.invoke('auto-paste',false),d.invoke('select-device','mic2')]);
  const saved=JSON.parse(fs.readFileSync(path.join(d.root,'config.json'),'utf8'));
  assert.equal(saved.autoPaste,false);assert.equal(saved.device,'mic2');
});
test('renderer bridge invokes only channels registered in main',()=>{
  const main=fs.readFileSync(path.join(src,'main.js'),'utf8'),bridge=fs.readFileSync(path.join(src,'preload.js'),'utf8');
  for(const [,channel] of bridge.matchAll(/ipcRenderer\.invoke\('([^']+)'/g))assert.ok(main.includes("ipcMain.handle('"+channel+"'"));
});
test('all renderer controls and scripts resolve in both HTML documents',()=>{
  for(const [html,js] of [['index','renderer'],['preview','preview']]){
    const page=fs.readFileSync(path.join(src,html+'.html'),'utf8'),code=fs.readFileSync(path.join(src,js+'.js'),'utf8');
    for(const [,id] of code.matchAll(/getElementById\('([^']+)'\)/g))assert.ok(page.includes('id="'+id+'"'));
    for(const [,asset] of page.matchAll(/(?:src|href)="([^"]+)"/g))assert.ok(fs.existsSync(path.join(src,asset)));
    assert.ok(page.includes('Content-Security-Policy'));
  }
});
test('digital silence never reaches Whisper or clipboard',async t=>{
  const d=await desktop(t,{silent:true});await d.record();await d.stop();
  assert.equal(d.state(),'idle');assert.equal(d.recognizing(),false);assert.deepEqual(d.copied,[]);
});
test('audio parser rejects short and truncated recordings',async t=>{
  const d=await desktop(t),file=path.join(d.root,'fixture.wav');
  const {checkRecording}=require('../src/audio');
  const short=sample(false).subarray(0,100);short.writeUInt32LE(56,40);fs.writeFileSync(file,short);
  await assert.rejects(checkRecording(file),/curta/);
  const broken=sample(false).subarray(0,100);fs.writeFileSync(file,broken);
  await assert.rejects(checkRecording(file),/incompleta/);
});

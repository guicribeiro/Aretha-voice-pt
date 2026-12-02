const {
  app,
  BrowserWindow,
  clipboard,
  globalShortcut,
  ipcMain,
  Notification,
  systemPreferences
} = require('electron');
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const { checkRecording } = require('./audio');

const APP_ID = 'com.aretha.voicept';
const HOTKEY_TOGGLE = 'Alt+A';
const HOTKEY_CANCEL = 'Alt+X';
const SAMPLE_RATE = 16000;
const CHANNELS = 1;

const hasSingleInstance = app.requestSingleInstanceLock();
if (!hasSingleInstance) app.quit();

let mainWindow;
let previewWindow;
let recorder;
let whisperProcess;
let captureClosed;
let state = 'idle';
let activeRun = 0;
let activeDirectory;
let pendingPreviewText = '';
let selectedDevice = '';
let config = {};
let pendingSave = Promise.resolve();
let lastMessage = 'Pronto.';
let ffmpeg;
let whisper;
let model;
let quitting = false;
let shutdownInProgress = false;
let cleanupComplete = false;
let shortcutsReady = false;
let startingTarget;
let cancellation;
let openedAtLogin = false;

function runtimeRoot() {
  if (process.platform === 'darwin') {
 return path.join(os.homedir(), 'Library', 'Application Support', 'Aretha Voice PT', 'runtime');
  }
  const dataHome = process.env.XDG_DATA_HOME || path.join(os.homedir(), '.local', 'share');
  return path.join(dataHome, 'aretha-voice-pt', 'runtime');
}

function findFfmpeg() {
  const names = process.platform === 'win32' ? ['ffmpeg.exe'] : ['ffmpeg'];
  const candidates = [
    ...((process.env.PATH || '').split(path.delimiter).map(directory => path.join(directory, names[0]))),
    '/opt/homebrew/bin/ffmpeg',
    '/usr/local/bin/ffmpeg',
    '/usr/bin/ffmpeg'
  ];
  return candidates.find(candidate => fs.existsSync(candidate)) || names[0];
}

function updateStatus(message) {
  lastMessage = message;
  const value = { state, message };
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('voice:status', value);
  }
}

function loadConfig() {
  const configPath = path.join(app.getPath('userData'), 'config.json');
  try {
    config = JSON.parse(fs.readFileSync(configPath, 'utf8'));
  } catch {
    config = {};
  }
  if (!config || typeof config !== 'object' || Array.isArray(config)) config = {};
  if (typeof config.device === 'string') selectedDevice = config.device;
  if (typeof config.autoPaste !== 'boolean') config.autoPaste = false;
  if (typeof config.startAtLogin !== 'boolean') config.startAtLogin = false;
}

async function saveConfig() {
  const configPath = path.join(app.getPath('userData'), 'config.json');
  const contents = JSON.stringify(config, null, 2) + '\n';
  pendingSave = pendingSave.catch(() => {}).then(async () => {
    await fs.promises.mkdir(path.dirname(configPath), { recursive: true });
    await fs.promises.writeFile(configPath + '.tmp', contents, { mode: 0o600 });
    await fs.promises.rename(configPath + '.tmp', configPath);
  });
  return pendingSave;
}

function runCommand(file, args, { allowNonZero = false } = {}) {
  return new Promise((resolve, reject) => {
    let child;
    try {
      child = spawn(file, args, { windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    } catch (error) {
      reject(error);
      return;
    }
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', chunk => { stdout += chunk.toString(); });
    child.stderr.on('data', chunk => { stderr = (stderr + chunk.toString()).slice(-16384); });
    child.once('error', reject);
    child.once('close', code => {
      if (code === 0 || allowNonZero) resolve({ stdout, stderr, code });
      else reject(new Error(stderr.trim() || `${path.basename(file)} encerrou com código ${code}.`));
    });
  });
}

async function listDevices() {
  if (process.platform === 'linux') {
    const { stdout } = await runCommand('pactl', ['list', 'short', 'sources']);
    const devices = stdout.split(/\r?\n/)
      .filter(Boolean)
      .map(line => line.split('\t')[1])
      .filter(name => name && !name.endsWith('.monitor'));
    return { platform: 'linux', devices };
  }

  if (process.platform === 'darwin') {
    const { stderr } = await runCommand(ffmpeg, [
      '-hide_banner', '-f', 'avfoundation', '-list_devices', 'true', '-i', ''
    ], { allowNonZero: true });
    const audioSection = stderr.split('AVFoundation audio devices:')[1] || '';
    const devices = [...audioSection.matchAll(/\[(\d+)\]\s+(.+?)\s*$/gm)]
      .map(match => ({ id: match[1], name: match[2] }));
    return { platform: 'darwin', devices };
  }

  return { platform: process.platform, devices: [] };
}

function captureArguments(destination) {
  const args = ['-hide_banner', '-loglevel', 'error', '-y'];
  if (process.platform === 'darwin') {
    if (!selectedDevice || selectedDevice === 'default') {
      throw new Error('Escolha o microfone na janela antes de iniciar o ditado.');
    }
    args.push('-f', 'avfoundation', '-i', `:${selectedDevice}`);
  } else if (process.platform === 'linux') {
    if (!selectedDevice || selectedDevice === 'default') {
      throw new Error('Escolha o microfone na janela antes de iniciar o ditado.');
    }
    args.push('-f', 'pulse', '-i', selectedDevice);
  } else {
    throw new Error('Este protótipo executa somente em macOS e Linux.');
  }
  args.push('-t', '180', '-ac', String(CHANNELS), '-ar', String(SAMPLE_RATE), '-c:a', 'pcm_s16le', destination);
  return args;
}

function showMainWindow() {
  if (!mainWindow || mainWindow.isDestroyed()) createMainWindow();
  mainWindow.show();
  mainWindow.focus();
}

function linuxAutostartPath() {
  const configHome = process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config');
  return path.join(configHome, 'autostart', 'aretha-voice-pt.desktop');
}

function quoteDesktopArgument(value) {
  if (/[\r\n\0]/.test(value)) throw new Error('O caminho do executável contém caracteres inválidos.');
  const quoted = value.replace(/["\x60$\\]/g, char => '\\' + char).replace(/%/g, '%%');
  return '"' + quoted.replace(/\\/g, '\\\\') + '"';
}

async function setStartAtLogin(enabled) {
  if (!app.isPackaged) throw new Error('A inicialização automática fica disponível no aplicativo empacotado.');
  if (process.platform === 'darwin') {
    app.setLoginItemSettings({ openAtLogin: enabled });
    if (app.getLoginItemSettings().openAtLogin !== enabled) throw new Error('Confira a autorização em Itens de Início no macOS.');
  } else if (process.platform === 'linux') {
    const entryPath = linuxAutostartPath();
    if (enabled) {
      await fs.promises.mkdir(path.dirname(entryPath), { recursive: true });
      const launcher = process.env.APPIMAGE || process.execPath;
      const contents = [
        '[Desktop Entry]',
        'Type=Application',
        'Name=Aretha Voice Universal',
        'Comment=Ditado local em português',
        `Exec=${quoteDesktopArgument(launcher)} --hidden`,
        'Terminal=false',
        'X-GNOME-Autostart-enabled=true',
        ''
      ].join('\n');
      await fs.promises.writeFile(entryPath, contents, { encoding: 'utf8', mode: 0o644 });
    } else {
      await fs.promises.rm(entryPath, { force: true });
    }
  }
  config.startAtLogin = enabled;
  await saveConfig();
  return config.startAtLogin;
}

function createMainWindow() {
  mainWindow = new BrowserWindow({
    width: 540,
    height: 420,
    minWidth: 460,
    minHeight: 360,
    title: 'Aretha Voice Universal',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });
  mainWindow.loadFile(path.join(__dirname, 'index.html'));
  mainWindow.on('close', event => {
    if (!quitting && state !== 'idle') {
      event.preventDefault();
      if (shortcutsReady && !isWayland()) mainWindow.hide();
    }
  });
  mainWindow.on('closed', () => { mainWindow = null; });
}

async function startRecording(fromShortcut = false) {
  if (state !== 'idle' || quitting) return;
  state = 'starting';
  updateStatus('Preparando microfone…');
  const run = ++activeRun;

  try {
    if (!fs.existsSync(ffmpeg)) throw new Error('FFmpeg não foi encontrado. Instale-o e execute o script de preparação do runtime.');
    if (!fs.existsSync(whisper) || !fs.existsSync(model)) {
      throw new Error('O Whisper ou o modelo local ainda não está instalado. Execute o script de preparação do runtime indicado no README.');
    }
    if (process.platform === 'darwin') {
      const allowed = await systemPreferences.askForMediaAccess('microphone');
      if (!allowed) throw new Error('O macOS não autorizou o microfone. Libere o acesso nas configurações de privacidade.');
    }
    if (run !== activeRun) return;

    const target = fromShortcut && config.autoPaste && !BrowserWindow.getFocusedWindow() ? await focusedTarget() : '';
    if (run !== activeRun) return;
    startingTarget = target;
    const directory = await fs.promises.mkdtemp(path.join(recordingsRoot(), 'session-'));
    if (run !== activeRun) {
      await fs.promises.rm(directory, { recursive: true, force: true });
      return;
    }
    activeDirectory = directory;
    const wavPath = path.join(activeDirectory, 'recording.wav');
    const child = spawn(ffmpeg, captureArguments(wavPath), {
      windowsHide: true,
      stdio: ['ignore', 'ignore', 'pipe']
    });
    recorder = child;
    let stderr = '';
    child.stderr.on('data', chunk => { stderr = (stderr + chunk.toString()).slice(-16384); });
    captureClosed = new Promise(resolve => {
      child.once('close', (code, signal) => resolve({ code, signal, stderr }));
    });

    await new Promise((resolve, reject) => {
      child.once('spawn', resolve);
      child.once('error', reject);
    });
    if (run !== activeRun) return;

    state = 'recording';
    updateStatus('Gravando. Pressione Alt+A para transcrever ou Alt+X para cancelar.');
    if (mainWindow && !mainWindow.isDestroyed()) {
      if (isWayland()) {
        mainWindow.showInactive();
      } else if (shortcutsReady) {
        mainWindow.hide();
      }
    }

    const closeResult = await captureClosed;
    if (run === activeRun && state === 'recording') {
      if (closeResult.code === 0) {
        await finishRecording();
        return;
      }
      state = 'idle';
      const details = closeResult.stderr.trim().slice(-700);
      updateStatus(details || 'A captura de áudio parou inesperadamente. Tente novamente.');
      await cleanActiveDirectory();
      showMainWindow();
    }
  } catch (error) {
    if (run === activeRun) {
      state = 'idle';
      updateStatus(error.message);
      await cleanActiveDirectory();
      showMainWindow();
    }
  }
}

function stopCapture() {
  const child = recorder;
  if (!child) return Promise.resolve();
  return new Promise(resolve => {
    const timeout = setTimeout(() => {
      if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
    }, 3000);
    child.once('close', () => {
      clearTimeout(timeout);
      resolve();
    });
    if (child.exitCode === null && child.signalCode === null) child.kill('SIGINT');
    else {
      clearTimeout(timeout);
      resolve();
    }
  });
}

async function finishRecording() {
  if (state !== 'recording') return;
  const run = activeRun;
  state = 'stopping';
  updateStatus('Finalizando a gravação…');
  await stopCapture();
  recorder = null;
  if (run !== activeRun || quitting) return;

  try {
    const result = await captureClosed;
    if (result.code !== 0 && !result.signal && result.code !== 255) {
      throw new Error(result.stderr.trim().slice(-700) || `FFmpeg encerrou com código ${result.code}.`);
    }
    await transcribe(run);
  } catch (error) {
    if (run === activeRun) {
      state = 'idle';
      updateStatus(error.message);
      await cleanActiveDirectory();
      showMainWindow();
    }
  }
}

async function transcribe(run) {
  if (run !== activeRun) return;
  state = 'transcribing';
  updateStatus('Transcrevendo localmente…');
  const wavPath = path.join(activeDirectory, 'recording.wav');
  const outputBase = path.join(activeDirectory, 'transcript');
  await checkRecording(wavPath);
  if (run !== activeRun || quitting) return;
  const child = spawn(whisper, [
    '-m', model, '-f', wavPath, '-l', 'pt', '-nt', '-np', '-otxt', '-of', outputBase
  ], { windowsHide: true, stdio: ['ignore', 'ignore', 'pipe'] });
  whisperProcess = child;
  let stderr = '';
  child.stderr.on('data', chunk => { stderr = (stderr + chunk.toString()).slice(-16384); });
  const code = await new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('close', resolve);
  });
  if (whisperProcess === child) whisperProcess = null;
  if (run !== activeRun || quitting) return;
  if (code !== 0) throw new Error(stderr.trim().slice(-700) || `Whisper encerrou com código ${code}.`);
  const text = (await fs.promises.readFile(`${outputBase}.txt`, 'utf8')).trim();
  if (run !== activeRun || quitting) return;
  if (!text) throw new Error('A transcrição ficou vazia. Verifique o áudio e tente novamente.');
  if (await tryAutoPaste(text, run) || run !== activeRun || quitting) return;
  showPreview(text);
}

function isWayland() {
  return process.platform === 'linux' && (Boolean(process.env.WAYLAND_DISPLAY) || process.env.XDG_SESSION_TYPE === 'wayland');
}

async function focusedTarget() {
  if (isWayland()) return '';
  try {
    const result = process.platform === 'darwin'
      ? await runCommand('osascript', ['-e', 'tell application "System Events" to get unix id of first application process whose frontmost is true'])
      : await runCommand('xdotool', ['getactivewindow']);
    const id = result.stdout.trim();
    return /^[1-9][0-9]*$/.test(id) ? id : '';
  } catch { return ''; }
}

async function tryAutoPaste(text, run) {
  if (!startingTarget || !config.autoPaste || !shortcutsReady || startingTarget !== await focusedTarget() || run !== activeRun || quitting) {
    return false;
  }

  clipboard.writeText(text);
  try {
    // Dispatch immediately after checking focus and cancellation.
    if (process.platform === 'darwin') {
      await runCommand('osascript', [
        '-e', 'tell application "System Events"',
        '-e', `if (unix id of first application process whose frontmost is true) is not ${startingTarget} then error "Foco alterado"`,
        '-e', 'keystroke "v" using {command down}', '-e', 'end tell'
      ]);
    } else if (process.platform === 'linux') {
      await runCommand('xdotool', ['key', '--window', startingTarget, '--clearmodifiers', 'ctrl+v']);
    } else {
      return false;
    }
  } catch (error) {
    updateStatus(`A colagem automática não foi autorizada; o texto ficou na área de transferência. ${error.message}`);
    return false;
  }

  if (run !== activeRun || quitting) return true;
  state = 'idle';
  updateStatus('Texto colado no aplicativo que estava ativo.');
  if (Notification.isSupported()) {
    new Notification({ title: 'Aretha Voice Universal', body: 'Transcrição inserida.' }).show();
  }
  await cleanActiveDirectory();
  return true;
}

async function cleanActiveDirectory() {
  if (!activeDirectory) return;
  const directory = activeDirectory;
  activeDirectory = null;
  await fs.promises.rm(directory, { recursive: true, force: true });
}

function recordingsRoot() { return path.join(app.getPath('userData'), 'recordings'); }

async function cleanStaleRecordings() {
  const root = recordingsRoot();
  await fs.promises.mkdir(root, { recursive: true, mode: 0o700 });
  const entries = await fs.promises.readdir(root, { withFileTypes: true });
  const stale = entries
    .filter(entry => entry.isDirectory() && /^session-[a-zA-Z0-9]{6}$/.test(entry.name))
    .map(entry => fs.promises.rm(path.join(root, entry.name), { recursive: true, force: true }));
  await Promise.all(stale);
}

function cancelRecording() {
  if (!cancellation) cancellation = performCancel().finally(() => { cancellation = null; });
  return cancellation;
}

async function performCancel() {
  if (state === 'idle' && !activeDirectory) return;
  ++activeRun;
  state = 'cancelling';
  await stopCapture();
  recorder = null;
  if (whisperProcess && whisperProcess.exitCode === null) {
    const child = whisperProcess;
    const closed = new Promise(resolve => child.once('close', resolve));
    child.kill('SIGTERM');
    let timer;
    const didClose = await Promise.race([
      closed.then(() => true),
      new Promise(resolve => { timer = setTimeout(() => resolve(false), 1500); })
    ]);
    clearTimeout(timer);
    if (!didClose && child.exitCode === null && child.signalCode === null) {
      child.kill('SIGKILL');
      await closed;
    }
  }
  whisperProcess = null;
  if (previewWindow && !previewWindow.isDestroyed()) previewWindow.close();
  await cleanActiveDirectory();
  state = 'idle';
  if (!quitting) {
    updateStatus('Gravação cancelada.');
    showMainWindow();
  }
}

function showPreview(text) {
  state = 'preview';
  pendingPreviewText = text;
  previewWindow = new BrowserWindow({
    width: 620,
    height: 430,
    minWidth: 420,
    minHeight: 340,
    title: 'Revisar ditado - Aretha Voice Universal',
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });
  previewWindow.loadFile(path.join(__dirname, 'preview.html'));
  previewWindow.once('ready-to-show', () => {
    if (!previewWindow || previewWindow.isDestroyed()) return;
    previewWindow.show();
    previewWindow.focus();
  });
  previewWindow.once('closed', async () => {
    previewWindow = null;
    pendingPreviewText = '';
    if (state === 'cancelling') return;
    state = 'idle';
    await cleanActiveDirectory();
    if (!quitting) {
      updateStatus('Pronto.');
      showMainWindow();
    }
  });
  updateStatus('Revise o texto antes de copiar.');
}

function createApplicationMenu() {
  const { Menu } = require('electron');
  const template = [{
    label: 'Aretha Voice Universal',
    submenu: [
      { label: 'Mostrar Aretha Voice Universal', click: showMainWindow },
      { type: 'separator' },
      { role: 'quit', label: 'Sair' }
    ]
  }];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

function registerShortcuts() {
  if (!globalShortcut.register(HOTKEY_TOGGLE, () => {
    if (state === 'idle') startRecording(true);
    else if (state === 'recording') finishRecording();
  })) throw new Error(`Não foi possível registrar ${HOTKEY_TOGGLE}; outro aplicativo pode estar usando esse atalho.`);

  if (!globalShortcut.register(HOTKEY_CANCEL, cancelRecording)) {
    globalShortcut.unregister(HOTKEY_TOGGLE);
    throw new Error(`Não foi possível registrar ${HOTKEY_CANCEL}; outro aplicativo pode estar usando esse atalho.`);
  }
  shortcutsReady = true;
}

function registerIpc() {
  ipcMain.handle('voice:devices', listDevices);
  ipcMain.handle('voice:state', () => ({
    state,
    message: state !== 'idle' ? 'O ditado já está em andamento.'
      : (!fs.existsSync(ffmpeg) || !fs.existsSync(whisper) || !fs.existsSync(model))
        ? 'Instale os componentes locais seguindo o README para começar.'
        : lastMessage,
    selectedDevice,
    autoPaste: config.autoPaste !== false,
    startAtLogin: config.startAtLogin === true,
    startAtLoginAvailable: app.isPackaged && ['darwin', 'linux'].includes(process.platform)
  }));
  ipcMain.handle('voice:select-device', async (_event, name) => {
    selectedDevice = String(name);
    config.device = selectedDevice;
    await saveConfig();
    return selectedDevice;
  });
  ipcMain.handle('voice:auto-paste', async (_event, enabled) => {
    config.autoPaste = Boolean(enabled);
    await saveConfig();
    return config.autoPaste;
  });
  ipcMain.handle('voice:start-at-login', (_event, enabled) => setStartAtLogin(Boolean(enabled)));
  ipcMain.handle('voice:toggle', () => state === 'recording' ? finishRecording() : startRecording());
  ipcMain.handle('voice:cancel', cancelRecording);
  ipcMain.handle('voice:copy', (_event, text) => {
    clipboard.writeText(String(text));
    return true;
  });
  ipcMain.handle('voice:preview-ready', () => {
    if (pendingPreviewText && previewWindow && !previewWindow.isDestroyed()) {
      previewWindow.webContents.send('preview:text', pendingPreviewText);
    }
    return true;
  });
  ipcMain.handle('voice:preview-close', () => {
    if (previewWindow && !previewWindow.isDestroyed()) previewWindow.close();
  });
  ipcMain.handle('voice:show-window', showMainWindow);
}

async function startApp() {
  if (!hasSingleInstance) return;
  if (!['darwin', 'linux'].includes(process.platform)) {
    console.error('Este protótipo está preparado somente para macOS e Linux.');
    app.quit();
    return;
  }
  if (process.platform === 'linux') app.setDesktopName(`${APP_ID}.desktop`);
  if (process.platform === 'darwin') app.setName('Aretha Voice Universal');
  await app.whenReady();
  if (process.platform === 'darwin') {
    openedAtLogin = app.getLoginItemSettings().wasOpenedAtLogin === true;
  }
  await cleanStaleRecordings().catch(error => console.warn('Não foi possível remover gravações temporárias antigas:', error));
  loadConfig();
  ffmpeg = findFfmpeg();
  whisper = path.join(runtimeRoot(), 'bin', 'whisper-cli');
  model = path.join(runtimeRoot(), 'models', 'ggml-base.bin');
  registerIpc();
  createApplicationMenu();
  createMainWindow();
  try {
    registerShortcuts();
  } catch (error) {
    updateStatus(error.message);
  }
  if (process.argv.includes('--hidden') || openedAtLogin) {
    if (shortcutsReady && !isWayland()) {
      mainWindow.hide();
    }
  }
  app.on('activate', showMainWindow);
  app.on('second-instance', showMainWindow);
}

app.on('before-quit', event => {
  if (cleanupComplete) return;
  event.preventDefault();
  if (shutdownInProgress) return;
  shutdownInProgress = true;
  quitting = true;
  globalShortcut.unregisterAll();
  Promise.resolve(cancelRecording()).finally(() => {
    cleanupComplete = true;
    app.quit();
  }).catch(error => console.error('Falha ao limpar a gravação temporária:', error));
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});

startApp().catch(error => {
  console.error(error);
  app.quit();
});

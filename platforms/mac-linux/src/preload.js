const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('arethaVoice', {
  devices: () => ipcRenderer.invoke('voice:devices'),
  state: () => ipcRenderer.invoke('voice:state'),
  selectDevice: name => ipcRenderer.invoke('voice:select-device', name),
  setAutoPaste: enabled => ipcRenderer.invoke('voice:auto-paste', enabled),
  setStartAtLogin: enabled => ipcRenderer.invoke('voice:start-at-login', enabled),
  toggle: () => ipcRenderer.invoke('voice:toggle'),
  cancel: () => ipcRenderer.invoke('voice:cancel'),
  copy: text => ipcRenderer.invoke('voice:copy', text),
  previewReady: () => ipcRenderer.invoke('voice:preview-ready'),
  previewClose: () => ipcRenderer.invoke('voice:preview-close'),
  showWindow: () => ipcRenderer.invoke('voice:show-window'),
  onStatus: callback => ipcRenderer.on('voice:status', (_event, value) => callback(value)),
  onPreviewText: callback => ipcRenderer.on('preview:text', (_event, value) => callback(value))
});

const status = document.getElementById('status');
const dot = document.getElementById('status-dot');
const toggleButton = document.getElementById('toggle');
const cancelButton = document.getElementById('cancel');
const deviceSelect = document.getElementById('device');
const autoPasteCheckbox = document.getElementById('auto-paste');
const startAtLoginCheckbox = document.getElementById('start-at-login');
let deviceScanMessage = '';

async function refreshDevices() {
  deviceSelect.replaceChildren();
  const placeholder = document.createElement('option');
  placeholder.value = '';
  placeholder.textContent = 'Selecione um microfone';
  deviceSelect.append(placeholder);
  try {
    const result = await window.arethaVoice.devices();
    for (const item of result.devices) {
      const option = document.createElement('option');
      if (typeof item === 'string') {
        option.value = item;
        option.textContent = item;
      } else {
        option.value = item.id;
        option.textContent = item.name;
      }
      deviceSelect.append(option);
    }
    const saved = await window.arethaVoice.state();
    const usableOptions = [...deviceSelect.options].filter(option => option.value);
    const hasSavedDevice = usableOptions.some(option => option.value === saved.selectedDevice);
    deviceSelect.value = hasSavedDevice ? saved.selectedDevice : (usableOptions[0]?.value || '');
    if (deviceSelect.value && !hasSavedDevice) {
      await window.arethaVoice.selectDevice(deviceSelect.value);
    }
    if (result.devices.length === 0) {
      deviceScanMessage = result.platform === 'linux'
        ? 'Nenhum microfone encontrado. Verifique o serviço PulseAudio ou PipeWire.'
        : 'Nenhum microfone encontrado.';
      status.textContent = deviceScanMessage;
    }
  } catch (error) {
    deviceScanMessage = `Não consegui listar os microfones: ${error.message}`;
    status.textContent = deviceScanMessage;
  }
}

deviceSelect.addEventListener('change', () => {
  if (deviceSelect.value) window.arethaVoice.selectDevice(deviceSelect.value).catch(error => { status.textContent = error.message; });
});
autoPasteCheckbox.addEventListener('change', async () => {
  try {
    await window.arethaVoice.setAutoPaste(autoPasteCheckbox.checked);
  } catch (error) {
    autoPasteCheckbox.checked = !autoPasteCheckbox.checked;
    status.textContent = `Não consegui salvar essa preferência: ${error.message}`;
  }
});
startAtLoginCheckbox.addEventListener('change', async () => {
  try {
    await window.arethaVoice.setStartAtLogin(startAtLoginCheckbox.checked);
  } catch (error) {
    startAtLoginCheckbox.checked = !startAtLoginCheckbox.checked;
    status.textContent = error.message;
  }
});
toggleButton.addEventListener('click', async () => {
  try { await window.arethaVoice.toggle(); }
  catch (error) { status.textContent = error.message; }
});
cancelButton.addEventListener('click', () => window.arethaVoice.cancel());

window.arethaVoice.onStatus(value => {
  status.textContent = value.message;
  dot.classList.toggle('active', value.state === 'recording');
  toggleButton.querySelector('span').textContent = value.state === 'recording' ? 'Parar e transcrever' : 'Iniciar ditado';
  toggleButton.disabled = ['starting', 'cancelling', 'stopping', 'transcribing', 'preview'].includes(value.state);
  cancelButton.disabled = value.state === 'idle';
});

window.arethaVoice.state().then(value => {
  autoPasteCheckbox.checked = value.autoPaste;
  startAtLoginCheckbox.checked = value.startAtLogin;
  startAtLoginCheckbox.disabled = !value.startAtLoginAvailable;
  if (!deviceScanMessage) status.textContent = value.message;
});
refreshDevices();

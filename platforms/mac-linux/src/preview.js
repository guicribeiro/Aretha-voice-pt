const editor = document.getElementById('transcript');
document.getElementById('copy').addEventListener('click', async () => {
  await window.arethaVoice.copy(editor.value);
  window.arethaVoice.previewClose();
});
document.getElementById('discard').addEventListener('click', () => window.arethaVoice.previewClose());
window.arethaVoice.onPreviewText(value => { editor.value = value; editor.focus(); });
window.arethaVoice.previewReady();

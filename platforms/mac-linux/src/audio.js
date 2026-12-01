const fs = require('node:fs/promises');

async function checkRecording(file) {
  const size = (await fs.stat(file)).size;
  if (size > 6_000_000) throw Error('A gravação ultrapassou o limite de três minutos.');
  const wav = await fs.readFile(file);
  if (wav.toString('ascii',0,4) !== 'RIFF' || wav.toString('ascii',8,12) !== 'WAVE') throw Error('Arquivo WAV inválido.');
  let pcm = false;
  for (let pos = 12; pos + 8 <= wav.length;) {
    const kind = wav.toString('ascii',pos,pos+4);
    const len = wav.readUInt32LE(pos+4);
    const start = pos+8;
    if (start + len > wav.length) throw Error('Gravação incompleta.');
    if (kind === 'fmt ' && len >= 16) {
      pcm = wav.readUInt16LE(start) === 1 && wav.readUInt16LE(start+2) === 1 &&
        wav.readUInt32LE(start+4) === 16000 && wav.readUInt16LE(start+14) === 16;
    }
    if (kind === 'data' && pcm) {
      if (len < 22400) throw Error('Gravação muito curta. Fale por pelo menos 0,7 segundo.');
      if (len % 2) throw Error('Gravação incompleta.');
      // Reject digital silence. Do not discard quiet voices based on a volume threshold.
      if (!wav.subarray(start,start+len).some(byte => byte !== 0)) throw Error('O microfone captou apenas silêncio.');
      return;
    }
    pos = start + len + len % 2;
  }
  throw Error('Formato de áudio inesperado.');
}
module.exports = { checkRecording };

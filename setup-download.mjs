// Download + SHA-256 verification for local voice input (Windows).
// No secrets, no shell invocation. Re-running verifies existing files.
import { createHash } from "node:crypto";
import { createReadStream, createWriteStream } from "node:fs";
import { access, mkdir, rename, rm } from "node:fs/promises";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import path from "node:path";

const root = process.argv[2];
if (!root) throw new Error("usage: node setup-download.mjs <target-dir>");

const artifacts = [
  {
    name: "whisper-bin-x64.zip",
    url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-bin-x64.zip",
    sha256: "ecca07b277d943e9b9f4712856a144b857271a6b333104e511e1988e80db582b",
  },
  {
    name: "ggml-base.bin",
    url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin",
    sha256: "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe",
  },
];

async function digest(file) {
  const hash = createHash("sha256");
  for await (const chunk of createReadStream(file)) hash.update(chunk);
  return hash.digest("hex");
}

await mkdir(root, { recursive: true });
for (const artifact of artifacts) {
  const target = path.join(root, artifact.name);
  if (await access(target).then(() => true, () => false)) {
    const actual = await digest(target);
    if (actual !== artifact.sha256) throw new Error(`SHA-256 mismatch for existing ${artifact.name}: ${actual}`);
    console.log(`VERIFIED ${artifact.name}`);
    continue;
  }
  const partial = `${target}.part`;
  console.log(`DOWNLOADING ${artifact.name}`);
  const response = await fetch(artifact.url, {
    signal: AbortSignal.timeout(900000),
    headers: { "User-Agent": "aretha-voice-universal-setup/1.0" },
  });
  if (!response.ok || !response.body) throw new Error(`HTTP ${response.status} for ${artifact.name}`);
  await pipeline(Readable.fromWeb(response.body), createWriteStream(partial, { flags: "wx", mode: 0o600 }));
  const actual = await digest(partial);
  if (actual !== artifact.sha256) {
    await rm(partial, { force: true });
    throw new Error(`SHA-256 mismatch for ${artifact.name}: ${actual}`);
  }
  await rename(partial, target);
  console.log(`VERIFIED ${artifact.name}`);
}

const crypto = require('node:crypto');
const fs = require('node:fs');

function signaturePayload(version, digest) {
  if (!/^\d+\.\d+\.\d+$/.test(version) || !/^[A-Za-z0-9+/]{86}==$/.test(digest)) throw new Error('Metadados de atualização inválidos.');
  return Buffer.from(`grupo-real-update-v1\n${version}\n${digest}\n`, 'utf8');
}

async function fileDigest(filename) {
  const hash = crypto.createHash('sha512');
  for await (const chunk of fs.createReadStream(filename)) hash.update(chunk);
  return hash.digest('base64');
}

function verifyManifest(info, publicKey) {
  const file = info?.files?.find(file => typeof file.url === 'string' && file.url.toLowerCase().endsWith('.exe'));
  if (!file || typeof info.grupoRealSignature !== 'string' || !/^[A-Za-z0-9+/]{86}==$/.test(info.grupoRealSignature)) throw new Error('A atualização não possui uma assinatura válida do Grupo Real.');
  if (!crypto.verify(null, signaturePayload(info.version, file.sha512), publicKey, Buffer.from(info.grupoRealSignature, 'base64'))) throw new Error('A assinatura desta atualização não confere.');
  return file.sha512;
}

async function verifyReleaseFile(filename, info, publicKey) {
  const expected = verifyManifest(info, publicKey);
  if (await fileDigest(filename) !== expected) throw new Error('O arquivo da atualização não confere com a versão assinada.');
}

module.exports = { signaturePayload, fileDigest, verifyManifest, verifyReleaseFile };

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const root = path.join(__dirname, '..');
const privatePath = path.join(root, '.release-keys', 'update-private.pem');
const publicPath = path.join(root, 'update-public-key.pem');
if (fs.existsSync(publicPath) && !fs.existsSync(privatePath)) throw new Error('A chave privada está ausente. Restaure o backup para manter a confiança dos programas já instalados.');
if (!fs.existsSync(privatePath)) {
  const keys = crypto.generateKeyPairSync('ed25519');
  fs.mkdirSync(path.dirname(privatePath), { recursive: true });
  fs.writeFileSync(privatePath, keys.privateKey.export({ type: 'pkcs8', format: 'pem' }), { flag: 'wx', mode: 0o600 });
  fs.writeFileSync(publicPath, keys.publicKey.export({ type: 'spki', format: 'pem' }), { flag: 'wx' });
}
const derived = crypto.createPublicKey(fs.readFileSync(privatePath)).export({ type: 'spki', format: 'pem' });
if (!fs.existsSync(publicPath) || fs.readFileSync(publicPath, 'utf8') !== derived) throw new Error('O par de chaves de atualização não confere.');
console.log('Chaves de atualização prontas; a chave privada fica fora do instalador e das publicações.');

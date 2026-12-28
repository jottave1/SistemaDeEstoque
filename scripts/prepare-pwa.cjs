// Run after every change to the mobile package, before publishing to the SAME project.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const folder = path.resolve(__dirname, '../../dist/Grupo-Real-Estoque-iPhone-PWA');
let html = fs.readFileSync(path.join(folder, 'index.html'), 'utf8')
  .replace(/\s*<meta name="app-version"[^>]*>/g, '')
  .replace(/\?v=[a-f0-9]{24}/g, '');
if (!html.includes('src="pwa-updates.js"')) html = html.replace('</head>', '  <link rel="stylesheet" href="pwa-updates.css" />\n    <script defer src="pwa-updates.js"></script>\n  </head>');
const files = ['app.js', 'styles.css', 'supabase-config.js', 'pwa-updates.js', 'pwa-updates.css', 'manifest.webmanifest', 'vercel.json', ...fs.readdirSync(path.join(folder, 'assets')).sort().map(f => 'assets/' + f)];
const hash = crypto.createHash('sha256').update(html);
for (const file of files) hash.update(file).update(fs.readFileSync(path.join(folder, file)));
const id = hash.digest('hex').slice(0, 24);
html = html.replace('<head>', `<head>\n    <meta name="app-version" content="${id}" />`)
  .replace(/((?:src|href)=")([^"?:]+\.(?:js|css|webmanifest|png|jpeg))"/g, (_, attr, file) => `${attr}${file}?v=${id}"`);
fs.writeFileSync(path.join(folder, 'index.html'), html);
fs.writeFileSync(path.join(folder, 'app-version.json'), JSON.stringify({id}, null, 2) + '\n');
console.log('Pacote móvel preparado: ' + id);

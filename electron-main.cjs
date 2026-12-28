const { app, BrowserWindow, shell, ipcMain, dialog } = require('electron');
const crypto = require('node:crypto');
const fs = require('node:fs/promises');
const path = require('node:path');
const { createDesktopUpdater } = require('./desktop-updates.cjs');
let mainWindow;
const ACCESS_PASSWORD_HASH = process.env.ESTOQUE_PASSWORD_HASH || "";

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1440,
    height: 920,
    minWidth: 960,
    minHeight: 640,
    title: 'Grupo Real - Estoque de Uniformes',
    autoHideMenuBar: true,
    backgroundColor: '#f5f6f4',
    webPreferences: {
      preload: path.join(__dirname, 'electron-preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      webSecurity: true,
    },
  });

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('https://')) shell.openExternal(url);
    return { action: 'deny' };
  });

  mainWindow.loadFile(path.join(__dirname, 'index.html'));
}

ipcMain.handle('save-stock-report-pdf', async (event, html, suggestedName) => {
  if (!mainWindow || event.sender !== mainWindow.webContents) throw new Error('Solicitação de PDF não autorizada.');
  if (typeof html !== 'string' || html.length > 5_000_000) throw new Error('O relatório é inválido ou muito grande.');

  const defaultName = path.basename(String(suggestedName || 'relatorio-estoque-grupo-real.pdf')).replace(/[^\w.-]/g, '-');
  const choice = await dialog.showSaveDialog(mainWindow, {
    title: 'Salvar relatório de estoque em PDF',
    defaultPath: path.join(app.getPath('documents'), defaultName.endsWith('.pdf') ? defaultName : `${defaultName}.pdf`),
    buttonLabel: 'Salvar PDF',
    filters: [{ name: 'Documento PDF', extensions: ['pdf'] }],
  });
  if (choice.canceled || !choice.filePath) return { canceled: true };

  const logo = await fs.readFile(path.join(__dirname, 'assets', 'logo-empresa.jpeg'));
  const reportHtml = html.replace('{{GRUPO_REAL_LOGO}}', `data:image/jpeg;base64,${logo.toString('base64')}`);
  const reportWindow = new BrowserWindow({
    show: false,
    webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true, webSecurity: true },
  });
  try {
    await reportWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(reportHtml)}`);
    const pdf = await reportWindow.webContents.printToPDF({ pageSize: 'A4', printBackground: true, preferCSSPageSize: true });
    await fs.writeFile(choice.filePath, pdf);
    return { saved: true };
  } finally {
    reportWindow.destroy();
  }
});

const hasInstanceLock = app.requestSingleInstanceLock();
if (!hasInstanceLock) app.quit();
app.on('second-instance', () => {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  if (mainWindow.isMinimized()) mainWindow.restore();
  mainWindow.focus();
});

if (hasInstanceLock) app.whenReady().then(async () => {
  if (app.isPackaged) createDesktopUpdater({
    app, updater: require('electron-updater').autoUpdater, ipcMain, dialog,
    getWindow: () => mainWindow,
    publicKey: await fs.readFile(path.join(__dirname, 'update-public-key.pem')),
  });
  createWindow();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});

ipcMain.handle('check-stock-password', (event, candidate) => {
  if (!mainWindow || event.sender !== mainWindow.webContents) return false;
  if (typeof candidate !== 'string' || candidate.length > 128) return false;
  const candidateHash = crypto.createHash('sha256').update(candidate, 'utf8').digest();
  if (!/^[a-f0-9]{64}$/i.test(ACCESS_PASSWORD_HASH)) return false;
  const expectedHash = Buffer.from(ACCESS_PASSWORD_HASH, 'hex');
  return crypto.timingSafeEqual(candidateHash, expectedHash);
});

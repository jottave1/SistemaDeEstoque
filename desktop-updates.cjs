const { verifyManifest, verifyReleaseFile } = require('./update-signature.cjs');

function createDesktopUpdater({ app, updater, ipcMain, dialog, getWindow, publicKey, platform = process.platform, schedule = setTimeout, repeat = setInterval }) {
  const enabled = app.isPackaged && platform === 'win32';
  let state = { status: enabled ? 'idle' : 'unavailable', currentVersion: app.getVersion(), version: '', percent: 0 };
  let verified = null;
  let checking = false;
  let installing = false;
  let generation = 0;
  let scheduled;
  let periodic;
  const snapshot = () => ({ ...state });
  function send(patch) {
    state = { ...state, ...patch };
    const win = getWindow();
    if (win && !win.isDestroyed() && !win.webContents.isDestroyed()) win.webContents.send('stock-update-status', snapshot());
  }
  function fail() {
    generation++;
    verified = null;
    installing = false;
    send({ status: 'error', percent: 0 });
  }
  function authorized(event) {
    const win = getWindow();
    if (!win || event.sender !== win.webContents || event.senderFrame !== win.webContents.mainFrame) throw new Error('Solicitação de atualização não autorizada.');
  }
  async function check() {
    if (!enabled || checking || ['downloading', 'verifying', 'ready', 'installing'].includes(state.status)) return snapshot();
    checking = true;
    send({ status: 'checking', version: '', percent: 0 });
    try {
      const result = await updater.checkForUpdates();
      result?.downloadPromise?.catch(fail);
    } catch { fail(); }
    finally { checking = false; }
    return snapshot();
  }
  async function install() {
    if (!verified || state.status !== 'ready' || installing) return snapshot();
    installing = true;
    const candidate = verified;
    try {
      const choice = await dialog.showMessageBox(getWindow(), {
        type: 'question', title: 'Atualizar Grupo Real',
        message: `A versão ${candidate.version} está pronta para instalar.`,
        detail: 'Conclua os cadastros e movimentações antes de continuar. O programa será fechado e reaberto após a atualização.',
        buttons: ['Atualizar e reiniciar', 'Mais tarde'], defaultId: 1, cancelId: 1, noLink: true,
      });
      if (choice.response !== 0) return snapshot();
      await verifyReleaseFile(candidate.downloadedFile, candidate, publicKey);
      if (candidate !== verified || state.status !== 'ready') return snapshot();
      send({ status: 'installing' });
      updater.quitAndInstall(true, true);
    } catch { fail(); }
    finally { installing = false; }
    return snapshot();
  }
  updater.autoDownload = false;
  updater.autoInstallOnAppQuit = false;
  updater.allowDowngrade = false;
  updater.allowPrerelease = false;
  updater.disableWebInstaller = true;
  updater.logger = null;
  updater.on('error', fail);
  updater.on('checking-for-update', () => { if (state.status !== 'ready') send({ status: 'checking' }); });
  updater.on('update-not-available', () => { if (!verified) send({ status: 'current', version: '', percent: 0 }); });
  updater.on('update-available', info => {
    try { verifyManifest(info, publicKey); }
    catch { fail(); return; }
    verified = null;
    send({ status: 'downloading', version: info.version, percent: 0 });
    updater.downloadUpdate().catch(fail);
  });
  updater.on('download-progress', progress => {
    if (state.status === 'downloading') send({ percent: Math.max(0, Math.min(100, Number(progress.percent) || 0)) });
  });
  updater.on('update-downloaded', async info => {
    const token = ++generation;
    send({ status: 'verifying', version: info.version, percent: 100 });
    try {
      await verifyReleaseFile(info.downloadedFile, info, publicKey);
      if (token !== generation) return;
      verified = { ...info };
      send({ status: 'ready' });
    } catch { if (token === generation) fail(); }
  });
  ipcMain.handle('stock-update-state', event => { authorized(event); return snapshot(); });
  ipcMain.handle('stock-update-check', event => { authorized(event); return check(); });
  ipcMain.handle('stock-update-install', event => { authorized(event); return install(); });
  if (enabled) {
    scheduled = schedule(() => { void check(); }, 15000);
    periodic = repeat(() => { void check(); }, 6 * 60 * 60 * 1000);
    scheduled.unref?.(); periodic.unref?.();
    app.once('before-quit', () => { clearTimeout(scheduled); clearInterval(periodic); });
  }
  return { snapshot, check, install };
}

module.exports = { createDesktopUpdater };

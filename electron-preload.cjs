const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('grupoRealDesktop', {
  savePdf: (html, suggestedName) => ipcRenderer.invoke('save-stock-report-pdf', html, suggestedName),
  checkAccess: (password) => ipcRenderer.invoke('check-stock-password', password),
  getUpdateState: () => ipcRenderer.invoke('stock-update-state'),
  checkForUpdates: () => ipcRenderer.invoke('stock-update-check'),
  installUpdate: () => ipcRenderer.invoke('stock-update-install'),
  onUpdateState: (callback) => {
    const listener = (_event, state) => callback(state);
    ipcRenderer.on('stock-update-status', listener);
    return () => ipcRenderer.removeListener('stock-update-status', listener);
  },
});

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('cebirciHost', {
  isWindowsStore: Boolean(process.windowsStore) || (process.platform === 'win32' && /[\\/]windowsapps[\\/]/i.test(process.execPath || '')),
  loadGlobalSettings: () => {
    try {
      return ipcRenderer.sendSync('cebirci:load-global-settings');
    } catch (e) {
      return null;
    }
  },
  saveGlobalSettings: (data) => {
    try {
      return ipcRenderer.sendSync('cebirci:save-global-settings', data);
    } catch (e) {
      return false;
    }
  }
});

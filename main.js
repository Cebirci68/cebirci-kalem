const APP_SLUG = "cebirci-kalem";
const APP_NAME = "Cebirci Kalem";
const MAIN_HTML = "kalem.html";
const { app, BrowserWindow, screen, shell, session, ipcMain } = require('electron');
const path = require('path');
const fs = require('fs');
const os = require('os');
const crypto = require('crypto');
const { exec } = require('child_process');

// GPU durumu terminalden incelenebilir.
app.on('gpu-info-update', () => {
    console.log('CEBİRCİ GPU:', app.getGPUFeatureStatus());
});

// --- ARÇELİK FAZ 3 TAHTA & PARDUS DONANIM HIZLANDIRMA OPTİMİZASYONLARI ---
// Linux/Pardus üzerinde Chromium GPU kara listesini yoksay ve Intel grafik yongasını tam güçte kullan
app.commandLine.appendSwitch('ignore-gpu-blocklist');
app.commandLine.appendSwitch('enable-gpu-rasterization');
if (process.platform !== 'linux' || process.env.XDG_SESSION_TYPE === 'wayland') {
    app.commandLine.appendSwitch('enable-zero-copy');
    app.commandLine.appendSwitch('enable-native-gpu-memory-buffers');
}
app.commandLine.appendSwitch('canvas-oop-rasterization');
app.commandLine.appendSwitch('enable-features', 'VaapiVideoDecoder,CanvasOopRasterization,UseSkiaRenderer');

// Dokunmatik tepki süresini (touch response time) en aza indiren bayraklar
app.commandLine.appendSwitch('touch-events', 'enabled');
app.commandLine.appendSwitch('disable-touch-adjustment');

function resolveStablePath(rawPath) {
    if (!rawPath || typeof rawPath !== 'string') return '';
    const trimmed = rawPath.trim();
    if (!trimmed) return '';
    try {
        return fs.realpathSync(trimmed);
    } catch (_) {
        return path.resolve(trimmed);
    }
}

function getLaunchLocationIdentity() {
    let candidate = '';
    if (process.env.APPIMAGE) {
        candidate = resolveStablePath(process.env.APPIMAGE);
    } else if (process.env.PORTABLE_EXECUTABLE_FILE) {
        candidate = resolveStablePath(process.env.PORTABLE_EXECUTABLE_FILE);
    } else if (process.env.PORTABLE_EXECUTABLE_DIR) {
        candidate = resolveStablePath(process.env.PORTABLE_EXECUTABLE_DIR);
    } else if (app.isPackaged) {
        candidate = resolveStablePath(process.execPath);
    } else {
        candidate = resolveStablePath(app.getAppPath());
    }
    if (!candidate) {
        candidate = resolveStablePath(process.execPath || __dirname);
    }
    if (process.platform === 'win32') {
        candidate = candidate.toLowerCase();
    }
    return candidate;
}

function ensureWritableDir(dirPath) {
    try {
        fs.mkdirSync(dirPath, { recursive: true });
        const probe = path.join(dirPath, `.write_probe_${process.pid}`);
        fs.writeFileSync(probe, 'ok');
        fs.unlinkSync(probe);
        return true;
    } catch (_) {
        return false;
    }
}

const isWindowsStoreApp = Boolean(process.windowsStore) || (process.platform === 'win32' && /[\\/]windowsapps[\\/]/i.test(process.execPath || ''));
const launchIdentity = getLaunchLocationIdentity();
const profileId = crypto.createHash('sha256').update(launchIdentity).digest('hex').slice(0, 12);
const profileFolderName = isWindowsStoreApp ? 'cebirci_kalem_store' : `cebirci_kalem_${profileId}`;

const appDataDir = app.getPath('appData');
let customUserData = path.join(appDataDir, profileFolderName);
if (!ensureWritableDir(customUserData)) {
    const fallbackDir = path.join(os.homedir(), `.${profileFolderName}`);
    if (ensureWritableDir(fallbackDir)) {
        customUserData = fallbackDir;
    }
}
app.setPath('userData', customUserData);

const globalSettingsFile = path.join(customUserData, 'cebirci-global-settings.json');
const globalSettingsBackupFile = path.join(customUserData, 'cebirci-global-settings.json.bak');

function readGlobalSettingsFromDisk() {
    for (const candidate of [globalSettingsFile, globalSettingsBackupFile]) {
        try {
            if (!fs.existsSync(candidate)) continue;
            const raw = fs.readFileSync(candidate, 'utf8');
            const parsed = JSON.parse(raw);
            if (parsed && typeof parsed === 'object') return parsed;
        } catch (err) {
            console.warn('Ayar dosyası okunamadı:', candidate, err);
        }
    }
    return null;
}

function writeGlobalSettingsToDisk(data) {
    if (!data || typeof data !== 'object') return false;
    const tmpFile = `${globalSettingsFile}.tmp.${process.pid}`;
    try {
        fs.mkdirSync(customUserData, { recursive: true });
        const payload = JSON.stringify(data);
        const fd = fs.openSync(tmpFile, 'w', 0o600);
        try {
            fs.writeFileSync(fd, payload, 'utf8');
            fs.fsyncSync(fd);
        } finally {
            fs.closeSync(fd);
        }
        fs.renameSync(tmpFile, globalSettingsFile);
        try { fs.copyFileSync(globalSettingsFile, globalSettingsBackupFile); } catch (_) {}
        return true;
    } catch (err) {
        try { if (fs.existsSync(tmpFile)) fs.unlinkSync(tmpFile); } catch (_) {}
        console.error('Ayar dosyası yazılamadı:', err);
        return false;
    }
}

ipcMain.on('cebirci:load-global-settings', (event) => {
    event.returnValue = readGlobalSettingsFromDisk();
});

ipcMain.on('cebirci:save-global-settings', (event, data) => {
    event.returnValue = writeGlobalSettingsToDisk(data);
});

function setupLinuxIntegration() {
    if (process.platform !== 'linux') return;
    try {
        const homeDir = os.homedir();
        const appName = APP_SLUG;
        const niceName = APP_NAME;
        let iconSource = path.join(__dirname, '../resources_extra/cebirci-kalem.png');
        if (!fs.existsSync(iconSource)) { iconSource = path.join(process.resourcesPath, 'resources_extra', 'cebirci-kalem.png'); }
        const iconDir = path.join(homeDir, '.local/share/icons/hicolor/512x512/apps');
        const desktopDir = path.join(homeDir, '.local/share/applications');
        const iconDest = path.join(iconDir, appName + '.png');
        const desktopDest = path.join(desktopDir, appName + '.desktop');
        if (!fs.existsSync(iconDir)) fs.mkdirSync(iconDir, { recursive: true });
        if (!fs.existsSync(desktopDir)) fs.mkdirSync(desktopDir, { recursive: true });
        if (fs.existsSync(iconSource)) {
            try {
                fs.copyFileSync(iconSource, iconDest);
                exec('gtk-update-icon-cache -f -t ' + path.join(homeDir, '.local/share/icons/hicolor'));
            } catch(err) {}
        }
        if (process.env.APPIMAGE) {
            const desktopContent = `[Desktop Entry]
Name=${niceName}
Exec="${process.env.APPIMAGE}" %U
Icon=${appName}
Type=Application
Categories=Education;
Terminal=false
StartupWMClass=${appName}
Comment=Akıllı Tahta Uygulaması`;
            try {
                fs.writeFileSync(desktopDest, desktopContent);
                fs.chmodSync(desktopDest, '755');
                exec('update-desktop-database ' + desktopDir);
                const iconUri = 'file://' + iconDest;
                exec(`gio set "${process.env.APPIMAGE}" metadata::custom-icon "${iconUri}"`, () => {});
            } catch(err) {}
        }
    } catch (e) { console.error("Linux hatasi:", e); }
}

app.on('browser-window-created', (event, window) => {
    window.maximize();
    window.setMenuBarVisibility(false);
    try { window.setIcon(runtimeIcon); } catch(e) {}
});

const installedIcon = path.join(process.resourcesPath, 'resources_extra', 'cebirci-kalem.png');
const runtimeIcon = fs.existsSync(installedIcon) ? installedIcon : path.join(__dirname, 'build', 'icon.png');

function createWindow() {
  const { width, height } = screen.getPrimaryDisplay().workAreaSize;
  const win = new BrowserWindow({
    width: width,
    height: height,
    icon: runtimeIcon,
    autoHideMenuBar: true,
    backgroundColor: '#333333',
    show: false, // Sayfa tam çizilmeden beyaz patlamayı önlemek için
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: true,
      webSecurity: true,
      allowRunningInsecureContent: false,
      backgroundThrottling: false, // Akıllı tahta çizim performansı: korunuyor.
      spellcheck: false
    }
  });

  // Harici HTTPS bağlantıları sistem tarayıcısında açılır; diğer protokoller ve yeni pencereler engellenir.
  function externalHTTPS(url) {
    try {
      const target = new URL(url);
      if (target.protocol !== 'https:') return false;
      shell.openExternal(target.href).catch(error => console.error('Dış bağlantı hatası:', error));
      return true;
    } catch (error) { return false; }
  }

  win.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('https:')) {
      externalHTTPS(url);
    }
    return { action: 'deny' };
  });

  // Güncelleme ve destek bağlantıları uygulamanın ana penceresini değiştirmesin.
  win.webContents.on('will-navigate', (event, targetUrl) => {
    if (targetUrl === win.webContents.getURL()) return;
    event.preventDefault();
    if (targetUrl.startsWith('https:')) externalHTTPS(targetUrl);
  });

  win.once('ready-to-show', () => {
    win.maximize();
    win.show();
  });

  win.on('close', (event) => {
    if (win.__cebirciClosing) return;
    event.preventDefault();
    win.__cebirciClosing = true;
    try { session.defaultSession.flushStorageData(); } catch (e) {}
    setTimeout(() => {
      if (!win.isDestroyed()) {
        win.destroy();
      }
    }, 80);
  });

  win.loadFile(MAIN_HTML);
}

for (const sig of ['SIGTERM', 'SIGINT', 'SIGHUP']) {
  process.on(sig, () => {
    try { session.defaultSession.flushStorageData(); } catch (e) {}
    app.quit();
  });
}

app.on('before-quit', () => {
  try { session.defaultSession.flushStorageData(); } catch (e) {}
});

app.on('window-all-closed', () => {
  try { session.defaultSession.flushStorageData(); } catch (e) {}
  if (process.platform !== 'darwin') {
    app.quit();
  }
});

app.whenReady().then(() => { setupLinuxIntegration(); createWindow(); });

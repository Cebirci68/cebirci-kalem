#!/usr/bin/env bash
# CachyOS KDE / Linux Mint / Pardus uyumlu paketleme
set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../env.sh"
APK_YAP_DIR="$APK_YAP_ROOT"
cd "$SCRIPT_DIR"

# NVM isteğe bağlıdır; yoksa sistemdeki Node.js kullanılır.
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [ -s "$NVM_DIR/nvm.sh" ]; then
    . "$NVM_DIR/nvm.sh"
    if nvm ls 24 2>/dev/null | grep -q 'v24\.'; then
        nvm use 24
    else
        echo "Bilgi: NVM Node 24 kurulu değil; mevcut Node.js kullanılacak."
    fi
fi

# --- KAPANIŞ BEKLEME ---
SDK_COMPAT_LINK=""

temizle_sdk_uyumluluk_baglantisi() {
    if [ -n "$SDK_COMPAT_LINK" ] && [ -L "$SDK_COMPAT_LINK" ] \
        && [ "$(readlink -f -- "$SDK_COMPAT_LINK")" = "${ANDROID_HOME:-}" ]; then
        rm -- "$SDK_COMPAT_LINK"
    fi
}

kapanis_bekle() {
    temizle_sdk_uyumluluk_baglantisi
    echo ""
    echo "----------------------------------------------------"
    echo "İşlem bitti. Pencereyi kapatmak için ENTER'a basın."
    echo "----------------------------------------------------"
    if [ -t 0 ]; then
        read -r || true
    else
        echo "Etkileşimli terminal bulunamadığından bekleme atlandı."
    fi
}
trap kapanis_bekle EXIT
# -----------------------



# --- AYARLAR ---
APP_NAME="Cebirci Kalem"
APP_SLUG="cebirci-kalem"
APP_ID="com.cebirci.kalemapk"
MAIN_HTML="kalem.html"
ICON_FILE="cebirci-kalem.png"
# Desteklenen sabit Electron sürümü; farklı bir sürüm için ELECTRON_VERSION=... ./full_paketle.sh
ELECTRON_VERSION="${ELECTRON_VERSION:-44.9.3}"
ELECTRON_BUILDER_VERSION="24.13.3"
BUILD_DIR="Cebirci_Derleme_Ofisi"
APK_DIR="Cebirci_Mobil_Fabrikasi"
FINAL_DIR="$OUT_KALEM_DIR"

# Renkler
GREEN='\033[0;32m'
RED='\033[0;31m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
NC='\033[0m'

# 0. ÖN KONTROLLER: Eski çıktılar kontrol başarısızsa silinmesin.
if [ ! -f "$MAIN_HTML" ]; then echo -e "${RED}HATA: $MAIN_HTML yok!${NC}"; exit 1; fi
if [ ! -f "$ICON_FILE" ]; then echo -e "${RED}HATA: $ICON_FILE yok!${NC}"; exit 1; fi

# Sürümü kalem.html içindeki window.CEBIRCI_VERSION tanımından otomatik oku
RAW_VERSION="$(grep -oE 'CEBIRCI_VERSION[[:space:]]*=[[:space:]]*["'\''][vV]?[0-9]+(\.[0-9]+)*["'\'']' "$MAIN_HTML" | head -n 1 | sed -E 's/.*["'\''][vV]?([^"'\'']+)["'\''].*/\1/' || true)"
if [ -z "$RAW_VERSION" ]; then
    echo -e "${RED}HATA: $MAIN_HTML içinde CEBIRCI_VERSION tanımı bulunamadı!${NC}"
    exit 1
fi
# Electron (package.json) ve Cordova (config.xml) için 3 basamaklı SemVer'e uyarla (ör. 6.10 -> 6.10.0)
if [[ "$RAW_VERSION" =~ ^[0-9]+$ ]]; then
    VERSION="${RAW_VERSION}.0.0"
elif [[ "$RAW_VERSION" =~ ^[0-9]+\.[0-9]+$ ]]; then
    VERSION="${RAW_VERSION}.0"
else
    VERSION="$RAW_VERSION"
fi

echo -e "${GREEN}### CEBİRCİ KALEM v${RAW_VERSION} (Paket Sürümü: ${VERSION}) - GÜNCEL KAYNAKLARLA PAKETLEME ###${NC}"
for komut in node npm rsync zip wine curl 7z; do
    if ! command -v "$komut" >/dev/null 2>&1; then
        echo -e "${RED}HATA: $komut bulunamadı. CachyOS için: sudo pacman -S --needed wine rsync zip curl p7zip${NC}"
        exit 1
    fi
done
# Güncel Electron'un npm kurulum araçları için Node 22.12+ gerekir.
if ! node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22 || (a===22 && b>=12) ? 0 : 1)' ; then
    echo -e "${RED}HATA: Node.js 22.12 veya üzeri gerekli. Kurulu sürüm: $(node -v)${NC}"
    echo "Node.js LTS güncellemesinden sonra yeniden çalıştırın."
    exit 1
fi
if command -v java >/dev/null 2>&1; then HAS_JAVA=1; else HAS_JAVA=0; fi

# Android SDK'yi önce ortam değişkenlerinde, sonra proje klasöründe ve
# komşu araç klasörlerinde ara.
SDK_CANDIDATES=(
    "${ANDROID_SDK_ROOT:-}"
    "${ANDROID_HOME:-}"
    "$SDK_ROOT_DIR/android-sdk"
    "$SCRIPT_DIR/android-sdk"
    "$SCRIPT_DIR/Android/Sdk"
    "$HOME/Android/Sdk"
)
ANDROID_HOME=""
SDKMANAGER=""
for sdk_candidate in "${SDK_CANDIDATES[@]}"; do
    if [ -n "$sdk_candidate" ] \
        && [ -d "$sdk_candidate/platforms" ] \
        && [ -d "$sdk_candidate/build-tools" ]; then
        ANDROID_HOME="$(cd -- "$sdk_candidate" && pwd)"
        break
    fi
done

if [ -z "$ANDROID_HOME" ]; then
    SDKMANAGER_PATH=$(find "$SCRIPT_DIR" -maxdepth 7 -type f \
        -path '*/cmdline-tools/*/bin/sdkmanager' -print -quit 2>/dev/null || true)
    if [ -z "$SDKMANAGER_PATH" ]; then
        SDKMANAGER_PATH=$(find "$SCRIPT_DIR/.." -maxdepth 7 -type f \
            -path '*/cmdline-tools/*/bin/sdkmanager' -print -quit 2>/dev/null || true)
    fi
    if [ -n "$SDKMANAGER_PATH" ]; then
        sdk_candidate="${SDKMANAGER_PATH%/cmdline-tools/*}"
        if [ -d "$sdk_candidate/platforms" ] && [ -d "$sdk_candidate/build-tools" ]; then
            ANDROID_HOME="$(cd -- "$sdk_candidate" && pwd)"
        fi
    fi
fi

if [ -n "$ANDROID_HOME" ]; then
    export ANDROID_HOME
    export ANDROID_SDK_ROOT="$ANDROID_HOME"
    APK_YAP_SDK="$(cd -- "$SDK_ROOT_DIR/android-sdk" 2>/dev/null && pwd || true)"
    LEGACY_SDK_PATH="$APK_YAP_ROOT/android-sdk"
    if [ -n "$APK_YAP_SDK" ] && [ "$ANDROID_HOME" = "$APK_YAP_SDK" ] \
        && [ ! -e "$LEGACY_SDK_PATH" ] && [ ! -L "$LEGACY_SDK_PATH" ]; then
        ln -s "$ANDROID_HOME" "$LEGACY_SDK_PATH"
        SDK_COMPAT_LINK="$LEGACY_SDK_PATH"
        echo "Gradle eski SDK yolunu kullanırsa diye geçici uyumluluk bağlantısı hazırlandı."
    fi
    SDKMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
    if [ ! -x "$SDKMANAGER" ]; then
        SDKMANAGER=$(find "$ANDROID_HOME/cmdline-tools" -type f -name sdkmanager \
            -print -quit 2>/dev/null || true)
    fi
    [ -d "$ANDROID_HOME/platform-tools" ] && PATH="$PATH:$ANDROID_HOME/platform-tools"
    [ -d "$ANDROID_HOME/cmdline-tools/latest/bin" ] && PATH="$PATH:$ANDROID_HOME/cmdline-tools/latest/bin"
    if [ -n "$SDKMANAGER" ]; then
        PATH="$PATH:$(dirname -- "$SDKMANAGER")"
    fi

    for gradle_bin in \
        "$GRADLE_STANDALONE_DIR/bin" \
        "$SDK_ROOT_DIR/gradle-8.9/bin" \
        "$HOME/Android/gradle/bin"; do
        if [ -x "$gradle_bin/gradle" ]; then
            PATH="$PATH:$gradle_bin"
            break
        fi
    done
    export PATH
fi

for kitaplik in pdf.min.js pdf.worker.min.js jspdf.umd.min.js; do
    if [ ! -f "$kitaplik" ]; then
        echo -e "${YELLOW}UYARI: $kitaplik eksik. PDF işlemleri çevrimdışı çalışmayabilir.${NC}"
    fi
done

# =========================================================
# BÖLÜM 1: MASAÜSTÜ (LINUX PARDUS / FAZ 3 OPTİMİZASYONLU + WINDOWS)
# =========================================================
echo -e "${GREEN}--- MASAÜSTÜ SÜRÜMLERİ HAZIRLANIYOR ---${NC}"

mkdir -p "$BUILD_DIR"
# Kaynak klasördeki güncel HTML/JS ve diğer uygulama dosyalarını aktar.
# node_modules ve eski derleme çıktıları pakete dahil edilmez.
rsync -a --delete \
    --exclude "$BUILD_DIR" --exclude "$APK_DIR" --exclude "$FINAL_DIR" \
    --exclude "full_paketle.sh" --exclude ".git" --exclude ".github" \
    --exclude "build" --exclude "store-builder.json" --exclude ".gitignore" \
    --exclude "node_modules" --exclude ".paketleme-araclari" \
    --exclude "dist" --exclude "*.AppImage" --exclude "*.exe" \
    --exclude "*.zip" --exclude "*.apk" . "$BUILD_DIR"

cd "$BUILD_DIR"

# --- İKON HAZIRLIĞI ---
mkdir -p build/icons
cp "$ICON_FILE" build/icon.png
cp "$ICON_FILE" build/icons/512x512.png
mkdir -p resources_extra
cp "$ICON_FILE" resources_extra/cebirci-kalem.png

# Windows simgesi PNG kaynaktan electron-builder tarafından ICO'ya dönüştürülür.
# icotool bağımlılığı ve eksik ICO yüzünden Windows derlemesi başarısız olmaz.

# --- PRELOAD.JS (ATOMİK AYAR KAYIT KÖPRÜSÜ) ---
cat > preload.js <<'EOF'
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
EOF

# --- MAIN.JS (FAZ 3 TAHTALAR & PARDUS İÇİN ÖZEL PERFORMANS MOTORU) ---
cat > main.js <<EOF
const APP_SLUG = "$APP_SLUG";
const APP_NAME = "$APP_NAME";
const MAIN_HTML = "$MAIN_HTML";
EOF
cat >> main.js <<'EOF'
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
      spellcheck: false,
      devTools: false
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
EOF

# --- AFTERPACK (GEREKSİZ DİL DOSYALARINI TEMİZLE) ---
mkdir -p scripts
cat > scripts/afterPack.js <<'EOF'
const fs = require('fs');
const path = require('path');

const KEEP_LOCALES = new Set(['tr.pak', 'en-US.pak']);

exports.default = async function afterPack(context) {
  const localesDir = path.join(context.appOutDir, 'locales');
  if (!fs.existsSync(localesDir)) {
    return;
  }

  let removedCount = 0;
  let removedBytes = 0;

  for (const entry of fs.readdirSync(localesDir)) {
    if (!entry.endsWith('.pak') || KEEP_LOCALES.has(entry)) {
      continue;
    }
    const fullPath = path.join(localesDir, entry);
    const stat = fs.statSync(fullPath);
    if (stat.isFile()) {
      fs.unlinkSync(fullPath);
      removedCount += 1;
      removedBytes += stat.size;
    }
  }

  const savedMb = (removedBytes / (1024 * 1024)).toFixed(2);
  console.log(
    `[afterPack] ${context.electronPlatformName}: ${removedCount} gereksiz dil dosyası silindi (${savedMb} MB ham alan kazanıldı).`
  );
};
EOF

# --- PACKAGE.JSON ---
cat > package.json <<EOF
{
  "name": "$APP_SLUG",
  "version": "$VERSION",
  "main": "main.js",
  "scripts": { "dist": "electron-builder --linux --x64" },
  "build": {
    "appId": "$APP_ID",
    "productName": "$APP_NAME",
    "asar": true,
    "afterPack": "scripts/afterPack.js",
    "files": [
      "**/*",
      "!.paketleme-araclari/**",
      "!build/**",
      "!resources_extra/**",
      "!scripts/**",
      "!package-lock.json",
      "!**/*.map",
      "!**/*.md"
    ],
    "extraResources": [ { "from": "resources_extra", "to": "resources_extra" } ],
    "directories": { "output": "dist" },
    "linux": { "target": ["AppImage"], "icon": "build/icons", "executableName": "$APP_SLUG", "category": "Education" },
    "win": { "target": ["dir"], "icon": "build/icon.png" }
  }
}
EOF

# --- TEMİZ KURULUM (HER SEFERİNDE YAPILACAK) ---
echo "-> Modüller sıfırdan kuruluyor (Clean Install)..."
npm install --save-dev --save-exact "electron@$ELECTRON_VERSION" "electron-builder@$ELECTRON_BUILDER_VERSION"
npm install --save-dev javascript-obfuscator

cat > scripts/obfuscate_bundle.js <<'OBSJS'
const fs = require('fs');
const path = require('path');
const JavaScriptObfuscator = require('javascript-obfuscator');

const SKIP_BASENAMES = new Set(['pdf.min.js', 'pdf.worker.min.js', 'jspdf.umd.min.js']);
const OPTIONS = {
  compact: true,
  controlFlowFlattening: false,
  deadCodeInjection: false,
  identifierNamesGenerator: 'hexadecimal',
  renameGlobals: false,
  selfDefending: false,
  stringArray: false,
  splitStrings: false
};

for (const filePath of process.argv.slice(2)) {
  if (!fs.existsSync(filePath)) continue;
  const base = path.basename(filePath);
  if (SKIP_BASENAMES.has(base)) continue;
  const content = fs.readFileSync(filePath, 'utf8');
  if (filePath.endsWith('.js')) {
    try {
      const obf = JavaScriptObfuscator.obfuscate(content, OPTIONS).getObfuscatedCode();
      fs.writeFileSync(filePath, obf, 'utf8');
    } catch (e) {
      console.warn('Obfuscate JS skip:', filePath, e.message);
    }
  } else if (filePath.endsWith('.html')) {
    const out = content.replace(/<script(?![^>]*\bsrc\s*=)([^>]*)>([\s\S]*?)<\/script>/gi, (m, attrs, body) => {
      if (!body || !body.trim()) return m;
      try {
        const obf = JavaScriptObfuscator.obfuscate(body, OPTIONS).getObfuscatedCode();
        return `<script${attrs}>${obf}</script>`;
      } catch (e) {
        console.warn('Obfuscate inline script skip:', filePath, e.message);
        return m;
      }
    });
    fs.writeFileSync(filePath, out, 'utf8');
  }
}
OBSJS

echo "-> Kaynak JS/HTML dosyaları koruma amaçlı karıştırılıyor..."
node scripts/obfuscate_bundle.js main.js preload.js "$MAIN_HTML"

echo "-> Masaüstü Paketleniyor..."
npm run dist
echo "-> Windows klasör paketi hazırlanıyor..."

# Linux'taki electron-builder Türkçe çalışma yolu sorunlarını önlemek için
# ASCII staging klasörü kullanılır.
WINDOWS_STAGING_DIR=$(mktemp -d "${TMPDIR:-/tmp}/cebirci-kalem-windows.XXXXXX")
cleanup_windows_build() {
    rm -rf -- "$WINDOWS_STAGING_DIR"
}
trap 'cleanup_windows_build; kapanis_bekle' EXIT
rsync -a --exclude dist "$PWD/" "$WINDOWS_STAGING_DIR/"
rm -rf -- "$WINDOWS_STAGING_DIR/node_modules"
(
    cd "$WINDOWS_STAGING_DIR"
    npm install --save-dev --save-exact "electron@$ELECTRON_VERSION" "electron-builder@$ELECTRON_BUILDER_VERSION"
    npx electron-builder --win dir --x64
)

python3 - "$WINDOWS_STAGING_DIR/dist/win-unpacked" <<'PY'
import array, glob, os, struct, sys

unpacked_dir = sys.argv[1]
for exe_path in sorted(glob.glob(os.path.join(unpacked_dir, "*.exe"))):
    with open(exe_path, "r+b") as f:
        hdr = f.read(4096)
        if len(hdr) < 0x40 or hdr[:2] != b"MZ":
            continue
        e_lfanew = struct.unpack_from("<I", hdr, 0x3C)[0]
        if e_lfanew + 92 > len(hdr):
            f.seek(0)
            hdr = f.read(e_lfanew + 96)
        if hdr[e_lfanew:e_lfanew + 4] != b"PE\x00\x00":
            continue
        opt_off = e_lfanew + 24
        magic = struct.unpack_from("<H", hdr, opt_off)[0]
        if magic not in (0x10B, 0x20B):
            continue
        checksum_off = opt_off + 64
        f.seek(checksum_off)
        f.write(b"\x00\x00\x00\x00")
        f.flush()

        file_len = os.path.getsize(exe_path)
        total = 0
        f.seek(0)
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            if len(chunk) % 2:
                chunk += b"\x00"
            arr = array.array("H")
            arr.frombytes(chunk)
            if sys.byteorder != "little":
                arr.byteswap()
            total += sum(arr)
            while total > 0xFFFF:
                total = (total & 0xFFFF) + (total >> 16)
        while total > 0xFFFF:
            total = (total & 0xFFFF) + (total >> 16)
        checksum = (total + file_len) & 0xFFFFFFFF
        f.seek(checksum_off)
        f.write(struct.pack("<I", checksum))
        print(f"[pe-checksum] {os.path.basename(exe_path)} -> 0x{checksum:08x}")
PY

rm -rf -- "$SCRIPT_DIR/$BUILD_DIR/dist/win-unpacked"
cp -a "$WINDOWS_STAGING_DIR/dist/win-unpacked" "$SCRIPT_DIR/$BUILD_DIR/dist/win-unpacked"
cleanup_windows_build
trap kapanis_bekle EXIT
echo -e "${GREEN}-> Masaüstü işlemi bitti.${NC}"
cd ..

# =========================================================
# BÖLÜM 2: MOBİL (ANDROID)
# =========================================================
ANDROID_BUILD_SUCCESS=0
if [ "$HAS_JAVA" -eq 1 ] && [ -n "$ANDROID_HOME" ]; then
    echo -e "${GREEN}--- ANDROID APK HAZIRLANIYOR (SIFIRDAN) ---${NC}"

    # Cordova Android 15 (API 36) için gerekli SDK bileşenlerini seçilen SDK'ya kur.
    if { [ ! -d "$ANDROID_HOME/platforms/android-36" ] \
        || [ ! -d "$ANDROID_HOME/build-tools/36.0.0" ]; } \
        && [ -x "$SDKMANAGER" ]; then
        echo "Android SDK 36 ve Build Tools 36.0.0 eksik; yerel SDK'ya kuruluyor..."
        if ! yes | "$SDKMANAGER" --sdk_root="$ANDROID_HOME" \
            "platforms;android-36" "build-tools;36.0.0"; then
            echo -e "${YELLOW}UYARI: Android SDK bileşenleri kurulamadı.${NC}"
        fi
    fi

    # Cordova Android 15 (Google Play API 36) için SDK 36 ve Build Tools 36.0.0 gerekir.
    if [ -d "$ANDROID_HOME/platforms/android-36" ] && [ -d "$ANDROID_HOME/build-tools/36.0.0" ]; then
        # Global npm bin dizinini PATH'e ekle (ör. ~/.npm-global/bin)
        NPM_GLOBAL_PREFIX="$(npm prefix -g 2>/dev/null || true)"
        if [ -n "$NPM_GLOBAL_PREFIX" ] && [ -d "$NPM_GLOBAL_PREFIX/bin" ] && [[ ":$PATH:" != *":$NPM_GLOBAL_PREFIX/bin:"* ]]; then
            export PATH="$NPM_GLOBAL_PREFIX/bin:$PATH"
        fi

        # Cordova kontrolü
        if ! command -v cordova &> /dev/null; then
            echo "Cordova yükleniyor..."
            npm install -g cordova
            NPM_GLOBAL_PREFIX="$(npm prefix -g 2>/dev/null || true)"
            if [ -n "$NPM_GLOBAL_PREFIX" ] && [ -d "$NPM_GLOBAL_PREFIX/bin" ] && [[ ":$PATH:" != *":$NPM_GLOBAL_PREFIX/bin:"* ]]; then
                export PATH="$NPM_GLOBAL_PREFIX/bin:$PATH"
            fi
            hash -r 2>/dev/null || true
        fi

        if [ ! -f "$APK_DIR/config.xml" ]; then
            echo "-> Cordova projesi oluşturuluyor..."
            cordova create "$APK_DIR" "$APP_ID" "$APP_NAME"
        else
            echo "-> Mevcut Cordova projesi güncelleniyor..."
        fi
        cd "$APK_DIR"

        echo "-> Android bağımlılıkları kontrol ediliyor..."
        npm install --no-audit --no-fund
        echo "-> Pluginler ekleniyor..."
        for plugin in cordova-plugin-file cordova-plugin-android-permissions cordova-plugin-inappbrowser; do
            if grep -Fq "\"$plugin\"" package.json; then
                echo "   $plugin zaten kurulu."
            else
                cordova plugin add "$plugin"
            fi
        done
        CDV_MAJOR="$(node -e "try{const v=require('./node_modules/cordova-android/package.json').version;console.log(parseInt(v.split('.')[0],10)||0)}catch(e){console.log(0)}")"
        if [ -d platforms/android ] && [ "$CDV_MAJOR" -ge 15 ] && node -e "require.resolve('cordova-android')" >/dev/null 2>&1; then
            echo "   Android platformu (cordova-android $CDV_MAJOR) zaten kurulu."
        else
            if [ -d platforms/android ]; then
                echo "   Android platformu eski sürüm ($CDV_MAJOR) veya eksik; cordova-android@15.1.0 ile yeniden oluşturuluyor."
                rm -rf -- platforms/android
                npm uninstall cordova-android >/dev/null 2>&1 || true
            fi
            cordova platform add android@15.1.0
        fi

        # Dosyaları kopyala
        rm -rf www/*
        rsync -a --exclude "$BUILD_DIR" --exclude "$APK_DIR" --exclude "$FINAL_DIR" --exclude "full_paketle.sh" --exclude ".git" --exclude ".github" --exclude "build" --exclude "store-builder.json" --exclude "PRIVACY.md" --exclude "LICENSE" --exclude "THIRD_PARTY_LICENSES.md" --exclude "README.md" --exclude ".gitignore" --exclude "node_modules" ../. www/
        mv "www/$MAIN_HTML" "www/index.html"
        cp "../$ICON_FILE" "www/icon.png"
        node "../$BUILD_DIR/scripts/obfuscate_bundle.js" "www/index.html"

        # Config düzenlemeleri
        sed -i "s/version=\"[^\"]*\"/version=\"$VERSION\"/" config.xml
        if ! grep -Fq 'xmlns:android="http://schemas.android.com/apk/res/android"' config.xml; then
            sed -i 's/<widget /<widget xmlns:android="http:\/\/schemas.android.com\/apk\/res\/android" /' config.xml
        fi
        if ! grep -Fq '<icon src="www/icon.png" />' config.xml; then
            sed -i '/<widget /a \    <icon src="www\/icon.png" />' config.xml
        fi
        sed -i 's/<preference name="Orientation" value="default" \/>/<preference name="Orientation" value="landscape" \/>/' config.xml
        # Android 14'te etkisiz olan eski depolama izinleri ve riskli Manifest eklemesi kaldırıldı.
        # Dosya erişimi Cordova dosya eklentisi ve sistem izin modeliyle yönetilir.

        printf 'sdk.dir=%s\n' "$ANDROID_HOME" > platforms/android/local.properties
        python3 - <<'PY'
from pathlib import Path
p = Path("platforms/android/gradle.properties")
lines = p.read_text(encoding="utf-8").splitlines() if p.exists() else []
settings = {
    "cdvCompileSdkVersion": "36",
    "cdvTargetSdkVersion": "36",
    "android.useAndroidX": "true",
    "android.enableJetifier": "true",
}
out = []
seen = set()
for line in lines:
    key = line.split("=", 1)[0].strip()
    if key in settings:
        out.append(f"{key}={settings[key]}")
        seen.add(key)
    else:
        out.append(line)
for k, v in settings.items():
    if k not in seen:
        out.append(f"{k}={v}")
p.write_text("\n".join(out) + "\n", encoding="utf-8")
PY

        apk_yap_prepare_release_keystore "cebirci-kalem" "cebirci-kalem" "CN=Cebirci Kalem,O=Cebirci,C=TR"

        cat > platforms/android/app/build-extras.gradle <<'GRADLE'
android {
    buildTypes {
        release {
            minifyEnabled true
            shrinkResources false
            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'
        }
    }
}
GRADLE

        cat > platforms/android/app/proguard-rules.pro <<'PROGUARD'
-keep class org.apache.cordova.** { *; }
-keep class com.cebirci.kalem.MainActivity { *; }
-keep class com.cebirci.kalemapk.MainActivity { *; }
-keep class com.cebirci.kalemapk.CebirciFileBridge { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-dontwarn org.apache.cordova.**

# R8 hardening
-repackageclasses 'o'
-allowaccessmodification
-renamesourcefileattribute 'S'

# Strip debug logs in release builds
-assumenosideeffects class android.util.Log {
    public static boolean isLoggable(java.lang.String, int);
    public static int v(...);
    public static int i(...);
    public static int w(...);
    public static int d(...);
    public static int e(...);
    public static int wtf(...);
}
PROGUARD

        mkdir -p platforms/android/app/src/main/java/com/cebirci/kalem
        cat > platforms/android/app/src/main/java/com/cebirci/kalem/Vault.java <<'JAVA'
package com.cebirci.kalem;

import java.nio.charset.StandardCharsets;
import java.util.concurrent.ConcurrentHashMap;

final class Vault {
    private static final ConcurrentHashMap<Integer, String> CACHE = new ConcurrentHashMap<>();

    private Vault() {}

    private static String get(int id, int salt, byte[] encoded) {
        String existing = CACHE.get(id);
        if (existing != null) return existing;
        String decoded = decode(encoded, salt);
        CACHE.putIfAbsent(id, decoded);
        return decoded;
    }

    private static String decode(byte[] encoded, int salt) {
        byte[] out = new byte[encoded.length];
        for (int i = 0; i < encoded.length; i++) {
            int k = ((salt + i * 31) ^ (salt >>> 3) ^ 0x5A) & 0xFF;
            out[i] = (byte) ((encoded[i] & 0xFF) ^ k);
        }
        return new String(out, StandardCharsets.UTF_8);
    }

    static String expectedPackage() {
        return get(0, 0x1E4B, new byte[]{-69, -106, 119, 21, 55, 16, -12, -34, -94, -110, 123, 29, 71, 44, 2, -22, -59});
    }

    static String expectedCertSha256() {
        return get(1, 0x2F5D, new byte[]{-35, -81, 30, 59, 14, 121, -97, -26, -45, -15, 71, 49, 82, 117, -117, -83, -49, -65, 89, 125, 30, 106, -126, -96, -112, -28, 87, 35, 68, 103, 43, -99, -76, -113, -88, 72, 58, 95, 127, -112, -27, -125, -11, 70, 51, 4, 59, -119, -87, -49, -21, 10, 125, 73, 99, -42, -94, -106, -25, 1, 113, 16, 89, 120});
    }
}
JAVA

        cat > platforms/android/app/src/main/java/com/cebirci/kalem/AppIntegrityGuard.java <<'JAVA'
package com.cebirci.kalem;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningInfo;
import android.os.Build;
import java.security.MessageDigest;

final class AppIntegrityGuard {
    private AppIntegrityGuard() {}

    static boolean verify(Context context) {
        if ((context.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            return true;
        }
        try {
            String pkg = context.getPackageName();
            if (!Vault.expectedPackage().equals(pkg)) {
                return false;
            }
            PackageManager pm = context.getPackageManager();
            Signature[] signers;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageInfo pkgInfo;
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pkgInfo = pm.getPackageInfo(
                            pkg,
                            PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES)
                    );
                } else {
                    pkgInfo = pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES);
                }
                SigningInfo signingInfo = pkgInfo.signingInfo;
                if (signingInfo == null) return false;
                signers = signingInfo.hasMultipleSigners()
                        ? signingInfo.getApkContentsSigners()
                        : signingInfo.getSigningCertificateHistory();
            } else {
                @SuppressWarnings("deprecation")
                PackageInfo pkgInfo = pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES);
                signers = pkgInfo.signatures;
            }
            if (signers == null) return false;

            String expected = Vault.expectedCertSha256();
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            for (Signature sig : signers) {
                byte[] digest = md.digest(sig.toByteArray());
                StringBuilder sb = new StringBuilder(digest.length * 2);
                for (byte b : digest) {
                    sb.append(String.format("%02x", b & 0xFF));
                }
                if (expected.equals(sb.toString())) {
                    return true;
                }
            }
            return false;
        } catch (Throwable ignored) {
            return false;
        }
    }
}
JAVA

        mkdir -p platforms/android/app/src/main/java/com/cebirci/kalemapk
        cat > platforms/android/app/src/main/java/com/cebirci/kalemapk/CebirciFileBridge.java <<'JAVA'
package com.cebirci.kalemapk;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.media.MediaScannerConnection;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

public final class CebirciFileBridge {
    private static final class SaveSession {
        final OutputStream out;
        final Uri uri;
        final File file;
        final String mimeType;
        final String displayPath;
        final boolean isMediaStore;

        SaveSession(OutputStream out, Uri uri, File file, String mimeType, String displayPath, boolean isMediaStore) {
            this.out = out;
            this.uri = uri;
            this.file = file;
            this.mimeType = mimeType;
            this.displayPath = displayPath;
            this.isMediaStore = isMediaStore;
        }
    }

    private final Context context;
    private final ConcurrentHashMap<String, SaveSession> sessions = new ConcurrentHashMap<>();

    public CebirciFileBridge(Context context) {
        this.context = context.getApplicationContext();
    }

    private static String sanitizeFileName(String raw) {
        String cleaned = raw == null ? "" : raw.trim().replaceAll("[\\\\/:*?\"<>|\\p{Cntrl}]+", "_");
        if (cleaned.isEmpty()) {
            return "Cebirci_Notlar.pdf";
        }
        return cleaned;
    }

    @JavascriptInterface
    public String beginSaveFile(String fileName, String mimeType) {
        String safeName = sanitizeFileName(fileName);
        String safeMime = (mimeType == null || mimeType.trim().isEmpty()) ? "application/pdf" : mimeType.trim();

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ContentResolver resolver = context.getContentResolver();
                ContentValues values = new ContentValues();
                values.put(MediaStore.Downloads.DISPLAY_NAME, safeName);
                values.put(MediaStore.Downloads.MIME_TYPE, safeMime);
                values.put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
                values.put(MediaStore.Downloads.IS_PENDING, 1);

                Uri uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
                if (uri == null) {
                    return "ERR:MediaStore kaydı oluşturulamadı.";
                }
                OutputStream out = resolver.openOutputStream(uri, "w");
                if (out == null) {
                    try { resolver.delete(uri, null, null); } catch (Throwable ignored) {}
                    return "ERR:Dosya yazma akışı açılamadı.";
                }
                String sessionId = UUID.randomUUID().toString();
                sessions.put(sessionId, new SaveSession(out, uri, null, safeMime, "İndirilenler/" + safeName, true));
                return "OK:" + sessionId;
            } else {
                File targetFile = null;
                OutputStream out = null;
                try {
                    File publicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS);
                    if (publicDir != null && (publicDir.exists() || publicDir.mkdirs())) {
                        File candidate = new File(publicDir, safeName);
                        out = new FileOutputStream(candidate, false);
                        targetFile = candidate;
                    }
                } catch (Throwable ignored) {
                    if (out != null) {
                        try { out.close(); } catch (Throwable ignored2) {}
                        out = null;
                    }
                    targetFile = null;
                }

                if (out == null) {
                    File appDir = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS);
                    if (appDir == null) {
                        appDir = context.getFilesDir();
                    }
                    if (!appDir.exists() && !appDir.mkdirs()) {
                        return "ERR:Kayıt klasörü oluşturulamadı.";
                    }
                    targetFile = new File(appDir, safeName);
                    out = new FileOutputStream(targetFile, false);
                }

                String sessionId = UUID.randomUUID().toString();
                sessions.put(sessionId, new SaveSession(out, null, targetFile, safeMime, targetFile.getAbsolutePath(), false));
                return "OK:" + sessionId;
            }
        } catch (Throwable e) {
            return "ERR:" + (e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName());
        }
    }

    @JavascriptInterface
    public String writeFileChunk(String sessionId, String base64Chunk) {
        SaveSession session = sessionId != null ? sessions.get(sessionId) : null;
        if (session == null) {
            return "ERR:Geçersiz kayıt oturumu.";
        }
        try {
            synchronized (session) {
                if (base64Chunk != null && !base64Chunk.isEmpty()) {
                    byte[] bytes = Base64.decode(base64Chunk, Base64.DEFAULT);
                    session.out.write(bytes);
                }
            }
            return "OK";
        } catch (Throwable e) {
            abortSaveFile(sessionId);
            return "ERR:" + (e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName());
        }
    }

    @JavascriptInterface
    public String finishSaveFile(String sessionId) {
        SaveSession session = sessionId != null ? sessions.remove(sessionId) : null;
        if (session == null) {
            return "ERR:Kayıt oturumu bulunamadı.";
        }
        try {
            synchronized (session) {
                session.out.flush();
                session.out.close();
            }
            if (session.isMediaStore && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && session.uri != null) {
                ContentValues values = new ContentValues();
                values.put(MediaStore.Downloads.IS_PENDING, 0);
                context.getContentResolver().update(session.uri, values, null, null);
            } else if (session.file != null) {
                MediaScannerConnection.scanFile(
                    context,
                    new String[]{session.file.getAbsolutePath()},
                    new String[]{session.mimeType},
                    null
                );
            }
            return "OK:" + session.displayPath;
        } catch (Throwable e) {
            if (session.isMediaStore && session.uri != null) {
                try { context.getContentResolver().delete(session.uri, null, null); } catch (Throwable ignored) {}
            } else if (session.file != null && session.file.exists()) {
                try { session.file.delete(); } catch (Throwable ignored) {}
            }
            return "ERR:" + (e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName());
        }
    }

    @JavascriptInterface
    public void abortSaveFile(String sessionId) {
        if (sessionId == null) return;
        SaveSession session = sessions.remove(sessionId);
        if (session == null) return;
        try {
            synchronized (session) {
                session.out.close();
            }
        } catch (Throwable ignored) {}
        if (session.isMediaStore && session.uri != null) {
            try { context.getContentResolver().delete(session.uri, null, null); } catch (Throwable ignored) {}
        } else if (session.file != null && session.file.exists()) {
            try { session.file.delete(); } catch (Throwable ignored) {}
        }
    }

    @JavascriptInterface
    public boolean isPlayStoreInstall() {
        try {
            String pkg = context.getPackageName();
            String installer;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                installer = context.getPackageManager().getInstallSourceInfo(pkg).getInstallingPackageName();
            } else {
                installer = context.getPackageManager().getInstallerPackageName(pkg);
            }
            return "com.android.vending".equals(installer);
        } catch (Throwable ignored) {
            return false;
        }
    }
}
JAVA

        python3 - <<'PY'
from pathlib import Path
p = Path("platforms/android/app/src/main/java/com/cebirci/kalemapk/MainActivity.java")
if p.exists():
    txt = p.read_text(encoding="utf-8")
    changed = False
    bad_line = "        if (!AppIntegrityGuard.verify(this)) { finishAffinity(); return; }\n"
    if bad_line in txt:
        txt = txt.replace(bad_line, "")
        changed = True
    if "CebirciAndroidBridge" not in txt and "loadUrl(launchUrl);" in txt:
        bridge_code = (
            "        init();\n"
            "        if (appView != null && appView.getView() instanceof android.webkit.WebView) {\n"
            "            ((android.webkit.WebView) appView.getView()).addJavascriptInterface(\n"
            "                new CebirciFileBridge(this), \"CebirciAndroidBridge\"\n"
            "            );\n"
            "        }\n"
            "        loadUrl(launchUrl);"
        )
        txt = txt.replace("        loadUrl(launchUrl);", bridge_code, 1)
        changed = True
    if changed:
        p.write_text(txt, encoding="utf-8")
PY

        echo "-> Release APK ve AAB Derleniyor..."
        export _JAVA_OPTIONS="-Xmx3072M"
        if cordova build android --release -- \
            --keystore="$KEYSTORE_PATH" \
            --storePassword="$STORE_PASSWORD" \
            --alias="$KEY_ALIAS" \
            --password="$KEY_PASSWORD" \
            --packageType=apk; then
            ANDROID_BUILD_SUCCESS=1
            echo -e "${GREEN}Android Release APK derlemesi tamamlandı.${NC}"
            if cordova build android --release -- \
                --keystore="$KEYSTORE_PATH" \
                --storePassword="$STORE_PASSWORD" \
                --alias="$KEY_ALIAS" \
                --password="$KEY_PASSWORD" \
                --packageType=bundle; then
                echo -e "${GREEN}Android Release AAB (Google Play) derlemesi tamamlandı.${NC}"
            else
                echo -e "${YELLOW}UYARI: Android AAB derlemesi başarısız oldu.${NC}"
            fi
        else
            echo -e "${YELLOW}UYARI: Android derlemesi başarısız oldu; masaüstü çıktıları korunuyor.${NC}"
        fi
        cd ..
    else
        echo -e "${YELLOW}Android SDK 36 ve Build Tools 36.0.0 bulunamadı. APK adımı atlandı.${NC}"
    fi
else
    if [ "$HAS_JAVA" -eq 0 ]; then
        echo -e "${YELLOW}Java eksik. APK adımı atlandı.${NC}"
    else
        echo -e "${YELLOW}Android SDK bulunamadı. Proje klasöründe veya komşu araç klasörlerinde SDK aranamadı; APK adımı atlandı.${NC}"
    fi
fi

echo ""
echo -e "${GREEN}##################################################${NC}"
echo -e "${GREEN}###               SONUÇ RAPORU                 ###${NC}"
echo -e "${GREEN}##################################################${NC}"
echo ""

# --- ANA DİZİNDE ÇIKTI KLASÖRÜ OLUŞTUR ---
mkdir -p "$FINAL_DIR"
# Eski çıktılar yeni derleme sonucu sanılmasın.
rm -f -- "$FINAL_DIR/Cebirci_Kalem_PARDUS.AppImage" \
    "$FINAL_DIR/Cebirci_Kalem.apk" "$FINAL_DIR/Cebirci Kalem $VERSION Portable.exe" \
    "$FINAL_DIR/Cebirci_Kalem_Windows.zip"

# --- LINUX İSİMLENDİRME VE TAŞIMA ---
APPIMAGE_FILE=$(find "$BUILD_DIR/dist" -maxdepth 1 -name "*.AppImage" -print -quit 2>/dev/null || true)
if [ -f "$APPIMAGE_FILE" ]; then
    cp "$APPIMAGE_FILE" "$FINAL_DIR/Cebirci_Kalem_PARDUS.AppImage"
    echo -e "🐧 LINUX:   $FINAL_DIR/Cebirci_Kalem_PARDUS.AppImage"
fi

# --- ANDROID İSİMLENDİRME VE TAŞIMA ---
if [ "$ANDROID_BUILD_SUCCESS" -eq 1 ] \
    && [ -d "$APK_DIR/platforms/android/app/build/outputs/apk/release" ]; then
    APK_SOURCE="$APK_DIR/platforms/android/app/build/outputs/apk/release/app-release.apk"
    if [ ! -f "$APK_SOURCE" ]; then
        APK_SOURCE=$(find "$APK_DIR/platforms/android/app/build/outputs/apk/release" -name '*.apk' -print -quit)
    fi
    if [ -f "$APK_SOURCE" ]; then
        cp "$APK_SOURCE" "$FINAL_DIR/Cebirci_Kalem.apk"
        echo -e "🤖 ANDROID: $FINAL_DIR/Cebirci_Kalem.apk"
    fi
fi

# --- GOOGLE PLAY AAB İSİMLENDİRME VE TAŞIMA ---
if [ "$ANDROID_BUILD_SUCCESS" -eq 1 ] \
    && [ -d "$APK_DIR/platforms/android/app/build/outputs/bundle/release" ]; then
    AAB_SOURCE="$APK_DIR/platforms/android/app/build/outputs/bundle/release/app-release.aab"
    if [ ! -f "$AAB_SOURCE" ]; then
        AAB_SOURCE=$(find "$APK_DIR/platforms/android/app/build/outputs/bundle/release" -name '*.aab' -print -quit)
    fi
    if [ -f "$AAB_SOURCE" ]; then
        mkdir -p "$RELEASES_DIR/GooglePlay"
        cp "$AAB_SOURCE" "$RELEASES_DIR/GooglePlay/Cebirci_Kalem.aab"
        echo -e "▶️  PLAY AAB: $RELEASES_DIR/GooglePlay/Cebirci_Kalem.aab"
    fi
fi

# --- WINDOWS KLASÖR PAKETİ (.ZIP) ---
WINDOWS_UNPACKED="$BUILD_DIR/dist/win-unpacked"
if [ -d "$WINDOWS_UNPACKED" ]; then
    WINDOWS_ZIP="$FINAL_DIR/Cebirci_Kalem_Windows.zip"
    WINDOWS_ZIP_TMP=$(mktemp -d "${TMPDIR:-/tmp}/cebirci-kalem-zip.XXXXXX")
    cp -a "$WINDOWS_UNPACKED" "$WINDOWS_ZIP_TMP/Cebirci_Kalem"
    rm -f -- "$WINDOWS_ZIP"
    (
        cd "$WINDOWS_ZIP_TMP"
        zip -q -r "$WINDOWS_ZIP" "Cebirci_Kalem"
    )
    rm -rf -- "$WINDOWS_ZIP_TMP"
    echo -e "🪟 WINDOWS: $WINDOWS_ZIP"
fi

# --- SÜRÜM KONTROL JSON (Gist yerine GitHub Raw / Release için) ---
KALEM_JSON="$FINAL_DIR/cebirci_kalem.json"
python3 - "$KALEM_JSON" "$RAW_VERSION" "${CEBIRCI_UPDATE_MESSAGE:-}" <<'PY'
import json, os, sys, datetime
json_path, version, env_msg = sys.argv[1:4]
default_msg = "Güncelleme altyapısı yenilendi ve kararlılık iyileştirmeleri yapıldı."
existing_msg = ""
if os.path.exists(json_path):
    try:
        with open(json_path, "r", encoding="utf-8") as f:
            old = json.load(f)
            if isinstance(old, dict):
                existing_msg = str(old.get("message") or "").strip()
    except Exception:
        pass

data = {
    "version": version,
    "message": env_msg.strip() or existing_msg or default_msg,
    "downloadAndroid": "https://github.com/Cebirci68/cebirci.com.tr/releases/download/cebirci-kalem/Cebirci_Kalem.apk",
    "downloadPardus": "https://github.com/Cebirci68/cebirci.com.tr/releases/download/cebirci-kalem/Cebirci_Kalem_PARDUS.AppImage",
    "downloadWindows": "https://github.com/Cebirci68/cebirci.com.tr/releases/download/cebirci-kalem/Cebirci_Kalem_Windows.zip",
    "updatedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
}
tmp = json_path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
os.replace(tmp, json_path)
PY
echo -e "📄 JSON:    $KALEM_JSON"

# Dist yalnızca üç beklenen çıktı da hazırlandıysa temizlenir.
if [ -f "$FINAL_DIR/Cebirci_Kalem_PARDUS.AppImage" ] \
    && [ -f "$FINAL_DIR/Cebirci_Kalem.apk" ] \
    && [ -f "$FINAL_DIR/Cebirci_Kalem_Windows.zip" ]; then
    rm -rf -- "$BUILD_DIR/dist"
    echo "Geçici masaüstü dist klasörü temizlendi."
else
    echo -e "${YELLOW}Üç çıktı tamamlanmadığı için dist klasörü korunuyor.${NC}"
fi

echo ""
echo "------------------------------------------------"
echo "TÜM DOSYALARINIZ ŞURADA HAZIR:"
echo -e "${CYAN}📂 $FINAL_DIR${NC}"
echo "------------------------------------------------"

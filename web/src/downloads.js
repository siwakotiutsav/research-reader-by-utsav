/**
 * Hardware-aware "Download App" banner & dynamic GitHub Releases asset matcher
 * for `/web` (never hardcodes versioned filenames).
 */

export const RELEASES_API_URL =
  'https://api.github.com/repos/siwakotiutsav/research-reader-by-utsav/releases/latest';
export const RELEASES_PAGE_URL =
  'https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest';

// Set these once published to open the native browser "Add to Chrome/Edge/Firefox" store page directly.
export const CHROME_WEB_STORE_URL = '';
export const EDGE_ADDONS_URL = '';
export const FIREFOX_AMO_URL = '';

export function detectBrowserExtensionInfo(nav = typeof navigator !== 'undefined' ? navigator : null) {
  const ua = String(nav?.userAgent || '').toLowerCase();
  if (/firefox/.test(ua)) {
    return {
      browser: 'firefox',
      label: 'Firefox',
      extensionsUrl: 'about:debugging#/runtime/this-firefox',
      storeUrl: FIREFOX_AMO_URL || '',
    };
  }
  if (/edg\//.test(ua)) {
    return {
      browser: 'edge',
      label: 'Edge',
      extensionsUrl: 'edge://extensions',
      storeUrl: EDGE_ADDONS_URL || '',
    };
  }
  if (/brave/.test(ua)) {
    return {
      browser: 'brave',
      label: 'Brave',
      extensionsUrl: 'brave://extensions',
      storeUrl: CHROME_WEB_STORE_URL || '',
    };
  }
  return {
    browser: 'chrome',
    label: 'Chrome',
    extensionsUrl: 'chrome://extensions',
    storeUrl: CHROME_WEB_STORE_URL || '',
  };
}

export const PLATFORM_SPECS = {
  windows: {
    id: 'windows',
    label: 'Download for Windows (.exe)',
    shortLabel: 'Windows (.exe)',
    match: (name) => /\.exe$/i.test(name) || /\.msi$/i.test(name),
  },
  macos: {
    id: 'macos',
    label: 'Download for macOS (.dmg)',
    shortLabel: 'macOS (.dmg)',
    match: (name) => /\.dmg$/i.test(name) || /\.pkg$/i.test(name),
  },
  linux: {
    id: 'linux',
    label: 'Download for Linux (.deb)',
    shortLabel: 'Linux (.deb)',
    match: (name) => /\.deb$/i.test(name) || /\.appimage$/i.test(name),
  },
  android: {
    id: 'android',
    label: 'Download for Android (.apk)',
    shortLabel: 'Android (.apk)',
    match: (name) => /\.apk$/i.test(name),
  },
};

export function detectVisitorPlatform(nav = typeof navigator !== 'undefined' ? navigator : null) {
  if (!nav) return 'windows';
  const uaPlatform = String(nav.userAgentData?.platform || '').toLowerCase();
  const ua = String(nav.userAgent || '').toLowerCase();
  const combined = `${uaPlatform} ${ua}`;
  if (/android/.test(combined)) return 'android';
  if (/win/.test(uaPlatform) || /windows/.test(ua)) return 'windows';
  if (/mac/.test(uaPlatform) || (/macintosh|mac os x/.test(ua) && !/iphone|ipad/.test(ua))) {
    return 'macos';
  }
  if (/linux|x11|cros/.test(combined)) return 'linux';
  return 'windows';
}

export function detectVisitorArch(nav = typeof navigator !== 'undefined' ? navigator : null) {
  const ua = String(nav?.userAgent || '').toLowerCase();
  if (/arm64|aarch64/.test(ua)) return 'arm64';
  if (/armv7|armeabi/.test(ua)) return 'armv7';
  return 'x64';
}

/**
 * Dynamically matches release assets by OS/extension pattern (never hardcoded versions).
 */
export function matchReleaseAssets(assets = [], { platform = 'windows', arch = 'x64' } = {}) {
  const list = Array.isArray(assets) ? assets : [];
  const scoreAsset = (name, key) => {
    const low = String(name || '').toLowerCase();
    if (!PLATFORM_SPECS[key].match(low)) return -1;
    let score = 10;
    if (key === 'android') {
      if (arch === 'armv7' && low.includes('armeabi')) score += 20;
      else if (arch === 'x64' && (low.includes('x64') || low.includes('x86_64'))) score += 12;
      if (low.includes('arm64')) score += arch === 'arm64' ? 25 : 15; // arm64 default for phones/tablets
    }
    if (key === 'linux') {
      if (arch === 'arm64' && low.includes('arm64')) score += 20;
      else if (arch !== 'arm64' && (low.includes('x64') || low.includes('amd64'))) score += 20;
    }
    return score;
  };

  const byPlatform = {};
  for (const key of Object.keys(PLATFORM_SPECS)) {
    let best = null;
    let bestScore = -1;
    for (const a of list) {
      const s = scoreAsset(a?.name, key);
      if (s > bestScore) {
        bestScore = s;
        best = a;
      }
    }
    byPlatform[key] = best;
  }

  const extensionAsset =
    list.find((a) => /extension.*\.zip$/i.test(String(a?.name || ''))) || null;

  return {
    primaryPlatform: PLATFORM_SPECS[platform] ? platform : 'windows',
    primaryAsset: byPlatform[platform] || null,
    extensionAsset,
    byPlatform,
    allAssets: list.filter((a) => a && a.name && a.browser_download_url),
  };
}

export async function fetchLatestReleaseAssets({
  fetchImpl = typeof fetch !== 'undefined' ? fetch : null,
  platform = detectVisitorPlatform(),
  arch = detectVisitorArch(),
} = {}) {
  if (!fetchImpl) {
    return { ok: false, fallbackUrl: RELEASES_PAGE_URL, matched: matchReleaseAssets([], { platform, arch }) };
  }
  try {
    const resp = await fetchImpl(RELEASES_API_URL, {
      headers: { Accept: 'application/vnd.github+json' },
    });
    if (!resp.ok) {
      return {
        ok: false,
        status: resp.status,
        fallbackUrl: RELEASES_PAGE_URL,
        matched: matchReleaseAssets([], { platform, arch }),
      };
    }
    const data = await resp.json();
    const matched = matchReleaseAssets(data.assets || [], { platform, arch });
    return {
      ok: true,
      tagName: data.tag_name || '',
      htmlUrl: data.html_url || RELEASES_PAGE_URL,
      fallbackUrl: data.html_url || RELEASES_PAGE_URL,
      matched,
    };
  } catch (err) {
    return {
      ok: false,
      error: String(err),
      fallbackUrl: RELEASES_PAGE_URL,
      matched: matchReleaseAssets([], { platform, arch }),
    };
  }
}

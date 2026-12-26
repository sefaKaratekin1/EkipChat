'use strict';

const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const https = require('node:https');
const os = require('node:os');
const path = require('node:path');

const APP_VERSION = '1.0.42';
const DEFAULT_UPSTREAM_URL = 'https://ekipchat-one.vercel.app';
const MAX_REDIRECTS = 3;
const UPSTREAM_TIMEOUT_MS = 15000;
const GITHUB_REPO = 'sefaKaratekin1/EkipChat';
const GITHUB_CACHE_TTL_MS = 10 * 60 * 1000;
const GITHUB_TIMEOUT_MS = 8000;

const MIME_TYPES = Object.freeze({
  '.html': 'text/html; charset=utf-8',
  '.htm': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.map': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.webp': 'image/webp',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.txt': 'text/plain; charset=utf-8',
  '.xml': 'application/xml; charset=utf-8',
});

const NO_CACHE_PATHS = new Set([
  '/',
  '/index.html',
  '/flutter_bootstrap.js',
  '/main.dart.js',
  '/ekip_sw.js',
  '/flutter_service_worker.js',
  '/version.json',
  '/manifest.json',
]);

const STATIC_PREFIXES = ['/assets/', '/canvaskit/', '/icons/'];

const IMMUTABLE_EXTENSIONS = new Set([
  '.wasm',
  '.ttf',
  '.otf',
  '.woff',
  '.woff2',
  '.png',
  '.jpg',
  '.jpeg',
  '.gif',
  '.svg',
  '.ico',
  '.webp',
]);

const HOP_BY_HOP_HEADERS = new Set([
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'content-encoding',
  'content-length',
  'x-frame-options',
]);

function parseUpstreamUrl(raw) {
  const candidate = String(raw || DEFAULT_UPSTREAM_URL).trim();
  const parsed = new URL(candidate);
  if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') {
    throw new Error(`Invalid UPSTREAM_URL protocol: ${parsed.protocol}`);
  }
  if (!parsed.hostname) {
    throw new Error('UPSTREAM_URL must have a hostname');
  }
  return parsed;
}

function getMimeType(pathname) {
  const ext = path.extname(pathname).toLowerCase();
  return MIME_TYPES[ext] || 'application/octet-stream';
}

function isAssetOrFilePath(pathname) {
  for (const prefix of STATIC_PREFIXES) {
    if (pathname.startsWith(prefix)) return true;
  }
  return path.extname(pathname).length > 0;
}

function isImmutablePath(pathname) {
  if (NO_CACHE_PATHS.has(pathname)) return false;
  for (const prefix of STATIC_PREFIXES) {
    if (pathname.startsWith(prefix)) return true;
  }
  return IMMUTABLE_EXTENSIONS.has(path.extname(pathname).toLowerCase());
}

function getCacheControl(pathname) {
  if (NO_CACHE_PATHS.has(pathname) || pathname === '/showcase' || pathname === '/showcase/') {
    return 'no-cache, no-store, must-revalidate';
  }
  if (isImmutablePath(pathname)) {
    return 'public, max-age=31536000, immutable';
  }
  return 'public, max-age=300';
}

function setSecurityHeaders(res) {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'strict-origin-when-cross-origin');
}

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function detectPreferredLang(acceptLanguageHeader) {
  const header = String(acceptLanguageHeader || '').trim();
  if (!header) return 'en';
  const parts = header
    .split(',')
    .map((entry) => {
      const [tagPart, ...params] = entry.trim().split(';');
      let q = 1;
      for (const p of params) {
        const m = p.trim().match(/^q=([0-9.]+)$/i);
        if (m) {
          const parsed = Number(m[1]);
          if (Number.isFinite(parsed)) q = parsed;
        }
      }
      return { tag: (tagPart || '').trim().toLowerCase(), q };
    })
    .filter((item) => item.tag.length > 0)
    .sort((a, b) => b.q - a.q);
  if (parts.length === 0) return 'en';
  return parts[0].tag.startsWith('tr') ? 'tr' : 'en';
}

function buildJudgeDemoCard(rawUser, rawPass) {
  const user = String(rawUser || '').trim();
  const pass = String(rawPass || '').trim();
  if (user && pass) {
    const safeUser = escapeHtml(user);
    const safePass = escapeHtml(pass);
    return [
      '<section class="judge-card" aria-label="Judge demo access">',
      '  <div class="judge-head">',
      '    <div>',
      '      <div class="judge-title" data-en="Judge / Reviewer Quick Access" data-tr="Jüri / İnceleyici Hızlı Erişim">Judge / Reviewer Quick Access</div>',
      '      <p class="judge-desc" data-en="Skip sign-up — sign in directly to test live E2EE chat, calls, and the school feed." data-tr="Kayıt olmadan canlı E2EE sohbeti, aramaları ve okul akışını test etmek için tek tıkla giriş yapın.">Skip sign-up — sign in directly to test live E2EE chat, calls, and the school feed.</p>',
      '    </div>',
      '  </div>',
      '  <div class="judge-actions">',
      `    <button type="button" class="btn btn-primary" style="padding: 11px 20px; font-size: 14.5px; border: none; cursor: pointer;" data-demo-u="${safeUser}" data-demo-p="${safePass}" onclick="autoSignInDemo(this)" data-en="Sign in with Demo Account →" data-tr="Demo Hesabı ile Gir →">Sign in with Demo Account →</button>`,
      '    <button type="button" class="btn btn-secondary btn-subtle" onclick="toggleManualCreds()" data-en="If auto sign-in doesn\'t work, press here to get the account username and password" data-tr="Otomatik giriş çalışmazsa kullanıcı adı ve şifre için buraya basın">If auto sign-in doesn\'t work, press here to get the account username and password</button>',
      '  </div>',
      '  <div id="manual-creds" class="cred-row" hidden>',
      '    <div class="cred-box">',
      '      <div class="cred-meta">',
      '        <div class="cred-label" data-en="Username" data-tr="Kullanıcı Adı">Username</div>',
      `        <div class="cred-value">${safeUser}</div>`,
      '      </div>',
      `      <button type="button" class="copy-btn" data-copy="${safeUser}" data-en="Copy" data-tr="Kopyala" onclick="copyCred(this)">Copy</button>`,
      '    </div>',
      '    <div class="cred-box">',
      '      <div class="cred-meta">',
      '        <div class="cred-label" data-en="Password" data-tr="Şifre">Password</div>',
      `        <div class="cred-value">${safePass}</div>`,
      '      </div>',
      `      <button type="button" class="copy-btn" data-copy="${safePass}" data-en="Copy" data-tr="Kopyala" onclick="copyCred(this)">Copy</button>`,
      '    </div>',
      '  </div>',
      '</section>',
    ].join('\n');
  }
  return [
    '<section class="judge-card" aria-label="Live access">',
    '  <div class="judge-head">',
    '    <div>',
    '      <div class="judge-title" data-en="Try EkipChat Live" data-tr="EkipChat\'i Canlı Dene">Try EkipChat Live</div>',
    '      <p class="judge-desc" data-en="Open the live web app directly — sign in with the reviewer account provided in the submission notes or create a ticket." data-tr="Canlı web uygulamasını doğrudan açın; başvuru notlarındaki inceleyici hesabıyla giriş yapabilir veya ticket oluşturabilirsiniz.">Open the live web app directly — sign in with the reviewer account provided in the submission notes or create a ticket.</p>',
    '    </div>',
    '    <a class="btn btn-primary" href="/" style="padding: 10px 18px; font-size: 14px;" data-en="Open Live App →" data-tr="Uygulamayı Aç →">Open Live App →</a>',
    '  </div>',
    '</section>',
  ].join('\n');
}

function sanitizePathname(rawUrl) {
  const rawPath = String(rawUrl || '/').split('?')[0].split('#')[0];
  if (rawPath.includes('\0') || rawPath.includes('\\')) {
    return null;
  }
  // Check raw path segments BEFORE URL normalization catches "/../"
  const rawSegments = rawPath.split('/');
  for (const seg of rawSegments) {
    if (seg === '..') return null;
  }
  let decoded;
  try {
    decoded = decodeURIComponent(rawPath);
  } catch {
    return null;
  }
  if (decoded.includes('\0') || decoded.includes('\\')) {
    return null;
  }
  const segments = decoded.split('/');
  for (const seg of segments) {
    if (seg === '..') return null;
  }
  if (!decoded.startsWith('/')) {
    decoded = '/' + decoded;
  }
  return decoded;
}

function sendJson(res, statusCode, payload, isHead) {
  const body = Buffer.from(JSON.stringify(payload), 'utf8');
  setSecurityHeaders(res);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': body.length,
    'Cache-Control': 'no-cache, no-store, must-revalidate',
  });
  res.end(isHead ? undefined : body);
}

function sendText(res, statusCode, text, isHead) {
  const body = Buffer.from(text, 'utf8');
  setSecurityHeaders(res);
  res.writeHead(statusCode, {
    'Content-Type': 'text/plain; charset=utf-8',
    'Content-Length': body.length,
    'Cache-Control': 'no-cache, no-store, must-revalidate',
  });
  res.end(isHead ? undefined : body);
}

function sendFile(res, filePath, contentType, cacheControl, isHead) {
  fs.stat(filePath, (statErr, stat) => {
    if (statErr || !stat.isFile()) {
      sendText(res, 404, 'Not Found', isHead);
      return;
    }
    setSecurityHeaders(res);
    res.writeHead(200, {
      'Content-Type': contentType,
      'Content-Length': stat.size,
      'Cache-Control': cacheControl,
    });
    if (isHead) {
      res.end();
      return;
    }
    const stream = fs.createReadStream(filePath);
    stream.on('error', () => {
      if (!res.headersSent) {
        sendText(res, 500, 'Internal Server Error', false);
      } else {
        res.destroy();
      }
    });
    stream.pipe(res);
  });
}

function ensureDirSafe(dirPath) {
  try {
    fs.mkdirSync(dirPath, { recursive: true });
    return true;
  } catch {
    return false;
  }
}

function cacheFilesForKey(cacheDir, cacheKey) {
  const hash = crypto.createHash('sha256').update(cacheKey).digest('hex');
  return {
    dataPath: path.join(cacheDir, `${hash}.bin`),
    metaPath: path.join(cacheDir, `${hash}.json`),
  };
}

function writeAtomic(filePath, buffer) {
  const tmpPath = `${filePath}.${process.pid}.${Date.now()}.tmp`;
  fs.writeFileSync(tmpPath, buffer);
  fs.renameSync(tmpPath, filePath);
}

function tryServeCached(res, cacheDir, cacheKey, isHead) {
  try {
    const { dataPath, metaPath } = cacheFilesForKey(cacheDir, cacheKey);
    if (!fs.existsSync(dataPath) || !fs.existsSync(metaPath)) return false;
    const meta = JSON.parse(fs.readFileSync(metaPath, 'utf8'));
    const stat = fs.statSync(dataPath);
    if (!stat.isFile()) return false;
    setSecurityHeaders(res);
    res.writeHead(200, {
      'Content-Type': meta.contentType || 'application/octet-stream',
      'Content-Length': stat.size,
      'Cache-Control': meta.cacheControl || 'public, max-age=31536000, immutable',
      'X-EkipChat-Cache': 'HIT',
    });
    if (isHead) {
      res.end();
    } else {
      fs.createReadStream(dataPath).pipe(res);
    }
    return true;
  } catch {
    return false;
  }
}

function fetchSameOrigin(targetUrl, upstreamOrigin, method, redirectsLeft, callback) {
  let parsed;
  try {
    parsed = new URL(targetUrl);
  } catch (err) {
    callback(err);
    return;
  }
  if (parsed.origin !== upstreamOrigin) {
    callback(new Error('Blocked cross-origin upstream redirect'));
    return;
  }
  const client = parsed.protocol === 'https:' ? https : http;
  const req = client.request(
    parsed,
    {
      method,
      headers: {
        'User-Agent': `EkipChat-Embarko/${APP_VERSION}`,
        'Accept-Encoding': 'identity',
      },
      timeout: UPSTREAM_TIMEOUT_MS,
    },
    (upstreamRes) => {
      const code = upstreamRes.statusCode || 502;
      const loc = upstreamRes.headers.location;
      if (loc && code >= 300 && code < 400 && redirectsLeft > 0) {
        upstreamRes.resume();
        let nextUrl;
        try {
          nextUrl = new URL(loc, parsed).toString();
        } catch (err) {
          callback(err);
          return;
        }
        fetchSameOrigin(nextUrl, upstreamOrigin, method, redirectsLeft - 1, callback);
        return;
      }
      callback(null, upstreamRes);
    },
  );
  req.on('timeout', () => {
    req.destroy(new Error('Upstream request timed out'));
  });
  req.on('error', callback);
  req.end();
}

function fetchGithubJson(apiPath) {
  return new Promise((resolve, reject) => {
    const headers = {
      'User-Agent': `EkipChat-Embarko/${APP_VERSION}`,
      Accept: 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    };
    const token = String(process.env.GITHUB_TOKEN || '').trim();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }
    const req = https.request(
      {
        hostname: 'api.github.com',
        path: apiPath,
        method: 'GET',
        headers,
        timeout: GITHUB_TIMEOUT_MS,
      },
      (ghRes) => {
        const chunks = [];
        ghRes.on('data', (chunk) => chunks.push(chunk));
        ghRes.on('end', () => {
          const statusCode = ghRes.statusCode || 502;
          const raw = Buffer.concat(chunks).toString('utf8');
          if (statusCode < 200 || statusCode >= 300) {
            reject(new Error(`GitHub API HTTP ${statusCode}`));
            return;
          }
          try {
            const data = raw ? JSON.parse(raw) : null;
            resolve({ statusCode, headers: ghRes.headers, data });
          } catch (err) {
            reject(err);
          }
        });
        ghRes.on('error', reject);
      },
    );
    req.on('timeout', () => {
      req.destroy(new Error('GitHub API request timed out'));
    });
    req.on('error', reject);
    req.end();
  });
}

function readGithubCacheFile(cacheFilePath) {
  try {
    if (!fs.existsSync(cacheFilePath)) return null;
    const parsed = JSON.parse(fs.readFileSync(cacheFilePath, 'utf8'));
    if (parsed && parsed.ok === true && Array.isArray(parsed.commits)) {
      return parsed;
    }
  } catch {
    // Ignore unreadable cache files
  }
  return null;
}

function parseTotalCommitsFromResponse(resp) {
  const linkHeader = String((resp.headers && resp.headers.link) || '');
  const match = linkHeader.match(/[?&]page=(\d+)>;\s*rel="last"/i);
  if (match) {
    const parsed = Number(match[1]);
    if (Number.isFinite(parsed) && parsed > 0) return parsed;
  }
  return Array.isArray(resp.data) ? resp.data.length : 0;
}

function getGithubSummary(dataDir, state) {
  const now = Date.now();
  if (state.data && now - state.fetchedAt < GITHUB_CACHE_TTL_MS) {
    return Promise.resolve(state.data);
  }
  if (state.pending) {
    return state.pending;
  }

  const cacheFilePath = path.join(dataDir, 'github-cache.json');

  state.pending = Promise.all([
    fetchGithubJson(`/repos/${GITHUB_REPO}/releases?per_page=100`),
    fetchGithubJson(`/repos/${GITHUB_REPO}/commits?per_page=1`),
    fetchGithubJson(`/repos/${GITHUB_REPO}/commits?per_page=12`),
  ])
    .then(([releasesResp, commitsCountResp, commitsListResp]) => {
      const releases = Array.isArray(releasesResp.data) ? releasesResp.data : [];
      const latestTag =
        releases.length > 0 && releases[0] && releases[0].tag_name
          ? String(releases[0].tag_name)
          : `v${APP_VERSION}`;
      const totalDownloads = releases.reduce((sum, rel) => {
        const assets = rel && Array.isArray(rel.assets) ? rel.assets : [];
        return (
          sum +
          assets.reduce((aSum, asset) => aSum + (Number(asset && asset.download_count) || 0), 0)
        );
      }, 0);
      const totalCommits = parseTotalCommitsFromResponse(commitsCountResp);
      const rawCommits = Array.isArray(commitsListResp.data) ? commitsListResp.data : [];
      const commits = rawCommits.map((c) => {
        const sha = String((c && c.sha) || '').slice(0, 7);
        const fullMsg = String((c && c.commit && c.commit.message) || '');
        const message = fullMsg.split('\n')[0].trim();
        const date = String((c && c.commit && c.commit.author && c.commit.author.date) || '');
        const author = String(
          (c && c.author && c.author.login) ||
            (c && c.commit && c.commit.author && c.commit.author.name) ||
            'unknown',
        );
        const url = String(
          (c && c.html_url) || `https://github.com/${GITHUB_REPO}/commits/main`,
        );
        return { sha, message, date, author, url };
      });

      const payload = {
        ok: true,
        repo: GITHUB_REPO,
        fetchedAt: new Date().toISOString(),
        latestTag,
        releaseCount: releases.length,
        totalDownloads,
        totalCommits,
        commits,
      };
      state.data = payload;
      state.fetchedAt = Date.now();
      if (ensureDirSafe(dataDir)) {
        try {
          writeAtomic(cacheFilePath, Buffer.from(JSON.stringify(payload), 'utf8'));
        } catch {
          // Cache write errors must not fail the response
        }
      }
      return payload;
    })
    .catch((err) => {
      if (state.data) {
        return { ...state.data, stale: true };
      }
      const diskCached = readGithubCacheFile(cacheFilePath);
      if (diskCached) {
        state.data = diskCached;
        state.fetchedAt = Date.now() - GITHUB_CACHE_TTL_MS + 60000;
        return { ...diskCached, stale: true };
      }
      throw err;
    })
    .finally(() => {
      state.pending = null;
    });

  return state.pending;
}

function createServer(options = {}) {
  const publicDir = path.resolve(options.publicDir || path.join(__dirname, 'public'));
  const showcasePath = path.resolve(options.showcasePath || path.join(__dirname, 'showcase.html'));
  const dataDir = path.resolve(
    options.dataDir || process.env.DATA_DIR || path.join(os.tmpdir(), 'ekipchat-embarko-cache'),
  );
  const cacheDir = path.join(dataDir, 'assets-cache');
  const upstreamUrl = parseUpstreamUrl(options.upstreamUrl || process.env.UPSTREAM_URL);
  const demoUsername =
    options.demoUsername !== undefined ? options.demoUsername : (process.env.DEMO_USERNAME || '');
  const demoPassword =
    options.demoPassword !== undefined ? options.demoPassword : (process.env.DEMO_PASSWORD || '');
  const githubState = { data: null, fetchedAt: 0, pending: null };

  const hasLocalBundle = () => {
    try {
      return fs.statSync(path.join(publicDir, 'index.html')).isFile();
    } catch {
      return false;
    }
  };

  return http.createServer((req, res) => {
    const method = (req.method || 'GET').toUpperCase();
    if (method !== 'GET' && method !== 'HEAD') {
      res.setHeader('Allow', 'GET, HEAD');
      sendText(res, 405, 'Method Not Allowed', false);
      return;
    }
    const isHead = method === 'HEAD';

    const pathname = sanitizePathname(req.url);
    if (pathname === null) {
      sendText(res, 400, 'Bad Request', isHead);
      return;
    }

    if (pathname === '/health') {
      sendJson(
        res,
        200,
        {
          ok: true,
          app: 'EkipChat',
          version: APP_VERSION,
          mode: hasLocalBundle() ? 'static' : 'upstream-cache',
        },
        isHead,
      );
      return;
    }

    if (pathname === '/api/github') {
      getGithubSummary(dataDir, githubState)
        .then((payload) => {
          sendJson(res, 200, payload, isHead);
        })
        .catch(() => {
          sendJson(res, 503, { ok: false, error: 'GitHub API unavailable' }, isHead);
        });
      return;
    }

    if (pathname === '/showcase' || pathname === '/showcase/') {
      fs.readFile(showcasePath, 'utf8', (readErr, html) => {
        if (readErr) {
          sendText(res, 404, 'Not Found', isHead);
          return;
        }
        const preferredLang = detectPreferredLang(req.headers['accept-language']);
        const rendered = html
          .replace('<html lang="en">', `<html lang="${preferredLang}">`)
          .replace(
            '<!--JUDGE_DEMO_CARD-->',
            buildJudgeDemoCard(demoUsername, demoPassword),
          );
        const body = Buffer.from(rendered, 'utf8');
        setSecurityHeaders(res);
        res.writeHead(200, {
          'Content-Type': 'text/html; charset=utf-8',
          'Content-Length': body.length,
          'Cache-Control': 'no-cache, no-store, must-revalidate',
          Vary: 'Accept-Language',
        });
        res.end(isHead ? undefined : body);
      });
      return;
    }

    // Mode 1: Standalone static Flutter Web bundle inside ./public
    if (hasLocalBundle()) {
      const relative = pathname === '/' ? 'index.html' : pathname.slice(1);
      const resolved = path.resolve(publicDir, relative);
      if (resolved !== publicDir && !resolved.startsWith(publicDir + path.sep)) {
        sendText(res, 403, 'Forbidden', isHead);
        return;
      }

      if (fs.existsSync(resolved)) {
        try {
          if (fs.statSync(resolved).isFile()) {
            sendFile(
              res,
              resolved,
              getMimeType(resolved),
              getCacheControl(pathname),
              isHead,
            );
            return;
          }
        } catch {
          sendText(res, 500, 'Internal Server Error', isHead);
          return;
        }
      }

      // Never rewrite missing static assets or files with extensions to index.html
      if (isAssetOrFilePath(pathname)) {
        sendText(res, 404, 'Not Found', isHead);
        return;
      }

      sendFile(
        res,
        path.join(publicDir, 'index.html'),
        'text/html; charset=utf-8',
        'no-cache, no-store, must-revalidate',
        isHead,
      );
      return;
    }

    // Mode 2: Lightweight same-origin upstream + DATA_DIR asset cache
    const shouldCache = isImmutablePath(pathname);
    const cacheKey = `${upstreamUrl.origin}${pathname}`;
    if (shouldCache && tryServeCached(res, cacheDir, cacheKey, isHead)) {
      return;
    }

    const searchIndex = String(req.url || '').indexOf('?');
    const search = searchIndex >= 0 ? String(req.url).slice(searchIndex) : '';
    const targetUrl = `${upstreamUrl.origin}${pathname}${search}`;

    fetchSameOrigin(targetUrl, upstreamUrl.origin, method, MAX_REDIRECTS, (err, upstreamRes) => {
      if (err || !upstreamRes) {
        sendText(res, 502, 'Bad Gateway: upstream unavailable', isHead);
        return;
      }
      const status = upstreamRes.statusCode || 502;
      const outHeaders = {};
      for (const [k, v] of Object.entries(upstreamRes.headers)) {
        const lower = k.toLowerCase();
        if (HOP_BY_HOP_HEADERS.has(lower) || v === undefined) continue;
        outHeaders[k] = v;
      }
      outHeaders['Cache-Control'] = getCacheControl(pathname);
      setSecurityHeaders(res);

      if (shouldCache && status === 200 && !isHead) {
        const chunks = [];
        upstreamRes.on('data', (chunk) => chunks.push(chunk));
        upstreamRes.on('end', () => {
          const body = Buffer.concat(chunks);
          const contentType = String(outHeaders['content-type'] || getMimeType(pathname));
          if (ensureDirSafe(cacheDir)) {
            try {
              const { dataPath, metaPath } = cacheFilesForKey(cacheDir, cacheKey);
              writeAtomic(dataPath, body);
              writeAtomic(
                metaPath,
                Buffer.from(
                  JSON.stringify({
                    contentType,
                    cacheControl: outHeaders['Cache-Control'],
                  }),
                  'utf8',
                ),
              );
            } catch {
              // Cache write errors must not fail the response
            }
          }
          outHeaders['Content-Length'] = body.length;
          outHeaders['X-EkipChat-Cache'] = 'MISS';
          res.writeHead(200, outHeaders);
          res.end(body);
        });
        upstreamRes.on('error', () => {
          if (!res.headersSent) {
            sendText(res, 502, 'Upstream stream error', false);
          } else {
            res.destroy();
          }
        });
        return;
      }

      res.writeHead(status, outHeaders);
      if (isHead) {
        upstreamRes.resume();
        res.end();
        return;
      }
      upstreamRes.pipe(res);
      upstreamRes.on('error', () => res.destroy());
    });
  });
}

function startServer() {
  const port = Number(process.env.PORT) || 3000;
  const host = '0.0.0.0';
  const server = createServer();
  server.listen(port, host, () => {
    const mode = fs.existsSync(path.join(__dirname, 'public', 'index.html'))
      ? 'static'
      : 'upstream-cache';
    process.stdout.write(`EkipChat Embarko server v${APP_VERSION} (${mode}) listening on http://${host}:${port}\n`);
  });
  return server;
}

if (require.main === module) {
  startServer();
}

module.exports = {
  createServer,
  startServer,
  isAssetOrFilePath,
  sanitizePathname,
  escapeHtml,
  detectPreferredLang,
};

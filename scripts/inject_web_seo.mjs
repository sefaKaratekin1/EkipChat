import fs from 'node:fs';
import path from 'node:path';

const targetDir = path.resolve(process.argv[2] ?? 'build/web');

function escapeHtmlAttr(value) {
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
}

function escapeXml(value) {
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
}

function resolveBaseUrl() {
  const raw = (
    process.env.SITE_URL ??
    process.env.VERCEL_PROJECT_PRODUCTION_URL ??
    ''
  ).trim();
  if (!raw) return '';
  if (/[\x00-\x1F\x7F\s]/.test(raw)) return '';

  const withScheme = /^https?:\/\//i.test(raw) ? raw : `https://${raw}`;
  let parsed;
  try {
    parsed = new URL(withScheme);
  } catch {
    return '';
  }
  if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') return '';
  if (!parsed.hostname || parsed.username || parsed.password) return '';

  const origin = parsed.protocol === 'http:' && !process.env.SITE_URL
    ? `https://${parsed.host}`
    : parsed.origin;
  const cleanPath = parsed.pathname.replace(/\/+$/, '');
  return `${origin}${cleanPath}`.replace(/\/+$/, '');
}

const baseUrl = resolveBaseUrl();
const verificationToken = (process.env.GOOGLE_SITE_VERIFICATION ?? '').trim();
const today = new Date().toISOString().slice(0, 10);

const indexPath = path.join(targetDir, 'index.html');
if (fs.existsSync(indexPath)) {
  let html = fs.readFileSync(indexPath, 'utf8');

  if (verificationToken) {
    html = html.replace(
      /^[ \t]*<!-- EKIPCHAT_GOOGLE_VERIFICATION -->\r?\n?/m,
      `  <meta name="google-site-verification" content="${escapeHtmlAttr(verificationToken)}">\n`,
    );
  } else {
    html = html.replace(/^[ \t]*<!-- EKIPCHAT_GOOGLE_VERIFICATION -->\r?\n?/m, '');
  }

  if (baseUrl) {
    const safeHomeUrl = escapeHtmlAttr(`${baseUrl}/`);
    const safeIconUrl = escapeHtmlAttr(`${baseUrl}/icons/Icon-512.png`);
    html = html.replace(
      /^[ \t]*<!-- EKIPCHAT_CANONICAL -->\r?\n?/m,
      `  <link rel="canonical" href="${safeHomeUrl}">\n  <meta property="og:url" content="${safeHomeUrl}">\n`,
    );
    html = html.replace(
      /(<meta\s+(?:property="og:image"|name="twitter:image")\s+content=")icons\/Icon-512\.png(")/g,
      `$1${safeIconUrl}$2`,
    );
    html = html.replace(
      /(<script\s+type="application\/ld\+json">)([\s\S]*?)(<\/script>)/i,
      (full, openTag, rawJson, closeTag) => {
        try {
          const data = JSON.parse(rawJson.trim());
          if (data && Array.isArray(data['@graph'])) {
            for (const entry of data['@graph']) {
              if (!entry || typeof entry !== 'object') continue;
              if (entry['@type'] === 'WebSite') {
                entry.url = `${baseUrl}/`;
              } else if (entry['@type'] === 'SoftwareApplication') {
                entry.url = `${baseUrl}/`;
                entry.image = `${baseUrl}/icons/Icon-512.png`;
              }
            }
          }
          const formatted = JSON.stringify(data, null, 2)
            .split('\n')
            .map((line) => `    ${line}`)
            .join('\n');
          return `${openTag}\n${formatted}\n  ${closeTag}`;
        } catch {
          return full;
        }
      },
    );
  } else {
    html = html.replace(/^[ \t]*<!-- EKIPCHAT_CANONICAL -->\r?\n?/m, '');
  }

  fs.writeFileSync(indexPath, html, 'utf8');
}

const robotsPath = path.join(targetDir, 'robots.txt');
const sitemapPath = path.join(targetDir, 'sitemap.xml');

if (baseUrl) {
  const xml = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>${escapeXml(`${baseUrl}/`)}</loc>
    <lastmod>${today}</lastmod>
    <changefreq>weekly</changefreq>
    <priority>1.0</priority>
  </url>
</urlset>
`;
  fs.writeFileSync(sitemapPath, xml, 'utf8');

  const robotsBase = fs.existsSync(robotsPath)
    ? fs
        .readFileSync(robotsPath, 'utf8')
        .split(/\r?\n/)
        .filter((line) => !/^sitemap:/i.test(line.trim()))
        .join('\n')
        .trimEnd()
    : 'User-agent: *\nAllow: /';
  fs.writeFileSync(
    robotsPath,
    `${robotsBase}\nSitemap: ${baseUrl}/sitemap.xml\n`,
    'utf8',
  );
} else {
  if (fs.existsSync(sitemapPath)) {
    fs.unlinkSync(sitemapPath);
  }
  if (!fs.existsSync(robotsPath)) {
    fs.writeFileSync(robotsPath, 'User-agent: *\nAllow: /\n', 'utf8');
  }
}

console.log(
  `inject_web_seo: dir=${targetDir} baseUrl=${baseUrl || '(unset)'} verification=${verificationToken ? 'set' : 'unset'}`,
);

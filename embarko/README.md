# EkipChat — Embarko Deploy Paketi

Bu klasör (`EkipChat/embarko`), **Embarko** (`embarko.ai`) üzerinde sıfır harici bağımlılıkla (Dockerfile, `.env` ve `node_modules` olmadan) doğrudan yayınlanmak üzere hazırlanmıştır.

## İçerik
- `package.json` — Sıfır bağımlılıklı Node.js (`>=18`) yapılandırması (`npm start` → `node server.js`).
- `embarko.json` — `{ "lock": false }` ile herkesin (ve `#DeployWithEmbarko` jürilerinin) giriş engeli olmadan erişmesini sağlar.
- `server.js` — `0.0.0.0:$PORT` üzerinde çalışan, iki modlu sunucu:
  - **Hafif mod (varsayılan, ~20 KB yükleme):** `public/index.html` yoksa canlı EkipChat Web sürümünü (`UPSTREAM_URL`, varsayılan `https://ekipchat-one.vercel.app`) aynı origin üzerinden sunar ve statik varlıkları `DATA_DIR` içinde önbellekler.
  - **Bağımsız statik mod (isteğe bağlı):** `public/` içine Flutter Web çıktısını (`EkipChat-web` artifact) koyarsan tamamen kendi içinden statik olarak sunar.
  - `/health` — Sağlık kontrolü JSON çıktısı.
  - `/showcase` — `#DeployWithEmbarko` için EN/TR geçişli, Apple HIG tasarımında tanıtım sayfası.
- `showcase.html` — Harici bağımlılığı olmayan vitrin sayfası.

## Deploy Yöntemi 1 — Hızlı & Hafif (Önerilen)
Sadece `EkipChat/embarko` klasörünü Embarko'ya yükle (ZIP, `deploy.sh` veya Embarko yapay zeka promptu ile):
- Prompt örneği: *"Put the `embarko` folder online with Embarko and give me the link to share."*
- Deploy sonrası `https://<senin-adın>.embarko.app/` canlı EkipChat'i, `/showcase` ise yarışma vitrin sayfasını açar.

## Deploy Yöntemi 2 — %100 Bağımsız Statik Bundle (İsteğe Bağlı)
1. GitHub Actions'taki son başarılı çalışmadan **`EkipChat-web`** artifact'ini indir ve aç.
2. İçeriğini `EkipChat/embarko/public/` klasörüne kopyala (`.gitignore` tarafından dışlanır).
3. `EkipChat/embarko` klasörünü Embarko'ya yükle (`server.js` otomatik `static` moda geçer).

## Önemli Hatırlatmalar
- **24 saat içinde sahiplen:** Hesapsız ilk deploy yaparsan uygulamanın silinmemesi için 24 saat içinde Embarko hesabınla giriş yapıp uygulamayı sahiplen (claim).
- **Bu klasöre `Dockerfile`, `.env` veya `node_modules` koyma.**
- **Ortam değişkenleri (isteğe bağlı):**
  - `UPSTREAM_URL` (varsayılan `https://ekipchat-one.vercel.app`)
  - `DEMO_USERNAME` ve `DEMO_PASSWORD`: Embarko panelinde bu iki değişkeni tanımlarsan `/showcase` sayfasında jüriler için tek tıkla kopyalanabilir **Judge / Reviewer Quick Access** kutusu otomatik görünür (şifreler GitHub reposuna yazılmaz, istediğin zaman değiştirip kaldırabilirsin).

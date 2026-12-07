# Documentación Técnica del Backend de `ytm-rs` (Guía para Cliente Flutter / Android)

Este documento analiza y especifica el backend completo de **`ytm-rs`** (`v0.4.0`), diseñado para que puedas reutilizar su lógica —ya sea portándola a Dart o integrando el núcleo Rust en Flutter mediante `flutter_rust_bridge`— y construir un cliente Android de YouTube Music con estética **Apple Cupertino / Apple Music**.

---

## Tabla de Contenidos

1. [Arquitectura General del Backend](#1-arquitectura-general-del-backend)
2. [Parte A — Búsqueda, Navegación, Autenticación y Reproducción](#2-parte-a--búsqueda-navegación-autenticación-y-reproducción)
   - [2.1 Transporte InnerTube (`WEB_REMIX`) y Autenticación](#21-transporte-innertube-web_remix-y-autenticación)
   - [2.2 Endpoints de Búsqueda, Sugerencias, Home y Colecciones](#22-endpoints-de-búsqueda-sugerencias-home-y-colecciones)
   - [2.3 Resolución de Streams de Audio (Cadena de Fallback)](#23-resolución-de-streams-de-audio-cadena-de-fallback)
   - [2.4 Desofuscación JS (`sig` y `n`) con QuickJS (`jsc.rs`)](#24-desofuscación-js-sig-y-n-con-quickjs-jscrs)
   - [2.5 Descarga Paralela por Rangos, HLS y Reproducción](#25-descarga-paralela-por-rangos-hls-y-reproducción)
   - [2.6 Reporte de Reproducción e Historial (`report_play` / `watchtime`)](#26-reporte-de-reproducción-e-historial-report_play--watchtime)
3. [Parte B — Letras, Sincronización Karaoke y Traducción](#3-parte-b--letras-sincronización-karaoke-y-traducción)
   - [3.1 Proveedores y Orden de Prioridad](#31-proveedores-y-orden-de-prioridad)
   - [3.2 Flujo de Obtención y Cloudflare Turnstile (JWT)](#32-flujo-de-obtención-y-cloudflare-turnstile-jwt)
   - [3.3 Formatos y Parsers (TTML, Enhanced LRC, QRC, Plain)](#33-formatos-y-parsers-ttml-enhanced-lrc-qrc-plain)
   - [3.4 Motor de Sincronización y Animación Estilo Apple Music](#34-motor-de-sincronización-y-animación-estilo-apple-music)
   - [3.5 Traducción y Romanización](#35-traducción-y-romanización)
4. [Parte C — Descargas Offline, Etiquetado MP4, Portadas y Canvas](#4-parte-c--descargas-offline-etiquetado-mp4-portadas-y-canvas)
   - [4.1 Descarga de Canciones y Gestión Offline](#41-descarga-de-canciones-y-gestión-offline)
   - [4.2 Etiquetado `.m4a` (Metadatos, Portada y Letras LRC)](#42-etiquetado-m4a-metadatos-portada-y-letras-lrc)
   - [4.3 Portadas: Redimensionado CDN, Recorte Cuadrado y Caché](#43-portadas-redimensionado-cdn-recorte-cuadrado-y-caché)
   - [4.4 Procesamiento de Color y Fondo Difuminado (Estilo Apple Music)](#44-procesamiento-de-color-y-fondo-difuminado-estilo-apple-music)
   - [4.5 Portadas Animadas (Apple Music Canvas)](#45-portadas-animadas-apple-music-canvas)
5. [Modelos de Datos Principales](#5-modelos-de-datos-principales)
6. [Arquitectura Recomendada para Flutter + Android (Cupertino)](#6-arquitectura-recomendada-para-flutter--android-cupertino)

---

## 1. Arquitectura General del Backend

`ytm-rs` desacopla por completo la UI del backend mediante un patrón **Command / Event** (`Req` -> `Resp`) ejecutado sobre un runtime `tokio` ([`src/backend.rs`](../src/backend.rs)):

```mermaid
flowchart LR
    UI["UI (egui / Flutter)"] -->|"Req (comandos)"| BE["Backend Orchestrator (backend.rs)"]
    BE -->|"Resp (eventos)"| UI
    BE --> YTM["ytmapi.rs + ytm.rs\n(InnerTube WEB_REMIX)"]
    BE --> IT["innertube.rs\n(VISIONOS / ANDROID_VR)"]
    BE --> WM["webmusic.rs + jsc.rs\n(Signed-in + QuickJS EJS)"]
    BE --> STR["stream.rs + hls.rs\n(Buffer por rangos / HLS)"]
    BE --> LYR["lyrics.rs + turnstile.rs + translate.rs\n(BetterLyrics / Unison / LRCLib / YTM)"]
    BE --> DL["downloads.rs + art.rs + canvas.rs\n(M4A + mp4ameta + Portadas + Canvas)"]
```

### Mapa de Módulos Clave

| Módulo | Archivo | Responsabilidad |
|---|---|---|
| Modelos | [`src/model.rs`](../src/model.rs) | `Track`, `Thumb`, `Card`, `Shelf`, `Chip`, utilidades de recorte y URLs de portadas |
| Transporte API | [`src/ytmapi.rs`](../src/ytmapi.rs) | Cliente InnerTube `WEB_REMIX`, `visitorData`, versión dinámica, cookies, reintentos y rate-limit |
| Páginas y Acciones YTM | [`src/ytm.rs`](../src/ytm.rs) | Home, Search, Suggestions, Album, Playlist, Artist, Radio, Library, History, Lyrics tab, Likes |
| Streams Anónimos | [`src/innertube.rs`](../src/innertube.rs) | `/player` con cliente `VISIONOS` (URLs sin cifrar + HLS) y `ANDROID_VR` (colas de álbumes) |
| Sesión y Premium | [`src/webmusic.rs`](../src/webmusic.rs) | Firma `SAPISIDHASH`, rotación de cookies, `/player` autenticado (`WEB_REMIX`), podcasts RSS |
| Solver JS | [`src/jsc.rs`](../src/jsc.rs) | QuickJS embebido con `yt-dlp/ejs` (`assets/ejs/`) para resolver `sig` y `n` |
| Fallback yt-dlp | [`src/ytdlp.rs`](../src/ytdlp.rs) | Último recurso en escritorio (en Android no se recomienda binario externo; ver Sección 6) |
| Buffer de Streaming | [`src/stream.rs`](../src/stream.rs) | Descarga paralela en bloques (64 KiB + 256 KiB), seek instantáneo, fallback de host CDN |
| HLS | [`src/hls.rs`](../src/hls.rs) | Parser M3U8, ADTS/ID3 y demux MPEG-TS |
| Letras | [`src/lyrics.rs`](../src/lyrics.rs) | Cliente SSE Better Lyrics, Unison, LRCLib, YTM Plain; parsers TTML, LRC, QRC |
| Verificación Letras | [`src/turnstile.rs`](../src/turnstile.rs) | WebView para Cloudflare Turnstile -> intercambio por JWT (24h) |
| Traducción | [`src/translate.rs`](../src/translate.rs) | Traducción y romanización vía Unison + fallback Google Translate `gtx` |
| Descargas | [`src/downloads.rs`](../src/downloads.rs) | Índice `downloads.json`, escritura `.m4a`, etiquetas `mp4ameta` y letras offline |
| Portadas y Color | [`src/art.rs`](../src/art.rs), [`src/images.rs`](../src/images.rs) | Caché disco/RAM, paleta de acento estilo Apple Music, blur 64×64 |
| Portadas Animadas | [`src/canvas.rs`](../src/canvas.rs) | Búsqueda de clips HLS `editorialVideo` en Apple Music |

---

## 2. Parte A — Búsqueda, Navegación, Autenticación y Reproducción

### 2.1 Transporte InnerTube (`WEB_REMIX`) y Autenticación

Todas las consultas de catálogo, búsqueda, biblioteca y acciones de usuario van contra:
- **URL Base:** `POST https://music.youtube.com/youtubei/v1/{endpoint}?prettyPrint=false`
- **Headers obligatorios** ([`src/ytmapi.rs`](../src/ytmapi.rs#L445-L460)):
  ```http
  User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36
  Origin: https://music.youtube.com
  X-Origin: https://music.youtube.com
  Referer: https://music.youtube.com
  X-YouTube-Client-Name: 67
  X-YouTube-Client-Version: <version_dinamica>
  X-Goog-Visitor-Id: <visitor_data>
  Content-Type: application/json
  ```
- **Contexto JSON inyectado en cada POST**:
  ```json
  {
    "context": {
      "client": {
        "clientName": "WEB_REMIX",
        "clientVersion": "<version_dinamica>",
        "platform": "DESKTOP",
        "originalUrl": "https://music.youtube.com",
        "visitorData": "<visitor_data>",
        "hl": "es",
        "gl": "MX",
        "timeZone": "America/Mexico_City",
        "utcOffsetMinutes": -360
      },
      "request": { "useSsl": true },
      "user": { "lockedSafetyMode": false }
    }
  }
  ```

#### Obtención de `clientVersion` y `visitorData` (Modo Anónimo)
Antes de la primera llamada (y cada 24h), se hace `GET https://music.youtube.com` con `Cookie: SOCS=CAISAiAD` (para saltar la pantalla de consentimiento):
- `visitorData`: extraído de la cookie `Set-Cookie: __Secure-YEC=...` o del HTML `"VISITOR_DATA":"..."`.
- `clientVersion`: extraído de `"INNERTUBE_CLIENT_VERSION":"..."` (fallback: `1.20261006.10.00`).
- Si el HTML tiene `< 100 KB` y no contiene `"INNERTUBE_CONTEXT_GL"`, YouTube Music no está disponible en esa región.

#### Autenticación con Google (Opcional, para Biblioteca / Premium / Likes)
1. **Login WebView** ([`src/login.rs`](../src/login.rs)):
   - Abrir `https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F` en un WebView (en Flutter: `webview_flutter` o `flutter_inappwebview`).
   - Cuando la navegación termina en `https://music.youtube.com/` y existe la cookie `SAPISID`, extraer todas las cookies de `.youtube.com` en formato `k1=v1; k2=v2`.
2. **Metadatos de sesión** (`session_from_cookie`):
   - Hacer `GET https://www.youtube.com/results?search_query=` con la cookie capturada.
   - Verificar `"USER_SESSION_ID":"`.
   - Extraer `SESSION_INDEX` (`X-Goog-AuthUser`), `VISITOR_DATA` y `datasyncId` (`"<page>||<user>"` → si `<user>` no está vacío, `<page>` es el `X-Goog-PageId` para canales de marca).
3. **Firma `SAPISIDHASH`** ([`src/webmusic.rs`](../src/webmusic.rs#L160-L184)):
   Para cada request autenticado a `origin` (`https://music.youtube.com`):
   - Calcular `ts` = Unix timestamp en segundos.
   - Para cada par `(esquema, cookie)` presente en la sesión:
     - `("SAPISIDHASH", "SAPISID")`
     - `("SAPISID1PHASH", "__Secure-1PAPISID")`
     - `("SAPISID3PHASH", "__Secure-3PAPISID")`
   - `hash = sha1_hex(f"{ts} {cookie_val} {origin}")`
   - Header: `Authorization: SAPISIDHASH {ts}_{hash} SAPISID1PHASH {ts}_{hash1p} SAPISID3PHASH {ts}_{hash3p}`
   - Headers extra: `Cookie`, `X-Goog-AuthUser`, y opcionalmente `X-Goog-PageId`.
4. **Rotación de Cookies (crítico para mantener sesión viva)**:
   - Aplicar cualquier `Set-Cookie` con `Domain=.youtube.com` recibido en respuestas de API (ignorando borrados/`Max-Age=0`).
   - Cada ~10 min, llamar a `POST https://accounts.youtube.com/RotateCookies` con `Origin: https://accounts.youtube.com`, `Content-Type: application/json`, `Cookie: <session>` y body `[000,"-0000000000000000000"]`. Si responde `401`, la sesión fue revocada.
5. **Detección de YouTube Premium** ([`src/webmusic.rs`](../src/webmusic.rs#L342-L350)):
   - `POST https://www.youtube.com/youtubei/v1/browse` (cliente `WEB`, `X-YouTube-Client-Name: 1`, `browseId: "FEwhat_to_watch"`).
   - Es Premium si `topbar.desktopTopbarRenderer.logo.topbarLogoRenderer.iconImage.iconType == "YOUTUBE_PREMIUM_LOGO"` o su tooltip contiene `"premium"`.

---

### 2.2 Endpoints de Búsqueda, Sugerencias, Home y Colecciones

Todos usan `POST https://music.youtube.com/youtubei/v1/{endpoint}?prettyPrint=false` ([`src/ytm.rs`](../src/ytm.rs)):

| Funcionalidad | Endpoint | Payload clave | Notas de parseo |
|---|---|---|---|
| **Buscar canciones** | `search` | `{"query": q, "params": "EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"}` | `contents.tabbedSearchResultsRenderer.tabs[0]...sectionListRenderer.contents` → `musicShelfRenderer.contents` → `musicResponsiveListItemRenderer` |
| **Buscar videos** | `search` | `params: "EgWKAQIQAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"` | Incluye videos musicales y subidas sin versión audio |
| **Buscar álbumes** | `search` | `params: "EgWKAQIYAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"` | Parsea a `Card` con `Target::Album(browseId)` |
| **Buscar artistas** | `search` | `params: "EgWKAQIgAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"` | Parsea a `Card` con `round: true`, `Target::Artist(browseId)` |
| **Buscar playlists (YTM)** | `search` | `params: "EgeKAQQoADgBahIQAxAEEAkQDhAKEAUQERAQEBU%3D"` | Playlists oficiales de YTM |
| **Buscar playlists (Comunidad)** | `search` | `params: "EgeKAQQoAEABahIQAxAEEAkQDhAKEAUQERAQEBU%3D"` | Playlists de usuarios |
| **Buscar en Biblioteca / Uploads** | `search` | `params: "agIYBA%3D%3D"` (Library) / `"agIYAw%3D%3D"` (Uploads) | Requiere sesión (`auth: true`) |
| **Sugerencias de búsqueda** | `music/get_search_suggestions` | `{"input": text}` | `contents[0]` = términos/historial (`historySuggestionRenderer` / `searchSuggestionRenderer`); `contents[1]` = resultados directos (canciones/artistas/álbumes) |
| **Home Feed** | `browse` | `{"browseId": "FEmusic_home", "params": chipParams?}` | Devuelve `chips` (moods) + `shelves` + `continuation` token |
| **Home Paginación** | `browse` | `{"continuation": token}` | `continuationContents.sectionListContinuation` |
| **Moods & Genres** | `browse` | `{"browseId": "FEmusic_moods_and_genres"}` | Categorías con color de barra lateral (`leftStripeColor`) |
| **Álbum** | `browse` | `{"browseId": "MPREb_..."}` | Si contiene videos musicales, `innertube::album_queue` (`ANDROID_VR`) obtiene sus versiones audio |
| **Playlist / Show** | `browse` | `{"browseId": "VL..." o "MPSP..."}` | Soporta paginación por `continuation` y `setVideoId` para reordenar/eliminar |
| **Artista** | `browse` | `{"browseId": "UC..."}` | Banner, top songs, álbumes, videos, playlists, artistas similares |
| **Radio / Cola automática** | `next` | `{"playlistId": "RDAMVM{videoId}", "params": "wAEB8gECeAE%3D", "enablePersistentPlaylistPanel": true, "isAudioOnly": true, "tunerSettingValue": "AUTOMIX_SETTING_NORMAL"}` | Cola infinita por `continuation`; filtra videos si hay canciones |
| **Canción por ID** | `next` | `{"videoId": id, "isAudioOnly": true, "enablePersistentPlaylistPanel": true}` | Extrae metadatos del `playlistPanelRenderer` |
| **Biblioteca** | `browse` | `FEmusic_liked_playlists`, `FEmusic_liked_albums`, `FEmusic_library_corpus_track_artists`, `FEmusic_history`, `FEmusic_library_privately_owned_tracks` | Requiere sesión |
| **Like / Dislike / Quitar** | `like/like`, `like/dislike`, `like/removelike` | `{"target": {"videoId": id}}` | Requiere sesión |

#### Estrategia de Reintentos en `ytmapi.rs`
- **Anónimo:** Ante HTTP `400`, `403`, `429`, `5xx` o timeout, reintenta 3 veces con backoff `500ms`, `1500ms`, `3000ms` (+ jitter 0–300ms). Solo refresca `visitorData` si recibió `400` o en el último intento.
- **Autenticado:** Ante `403` sin mensaje de `"permission"`, reintenta 3 veces (`700ms`, `2000ms`, `4000ms`). Si ocurren 6 rechazos consecutivos, pausa las peticiones autenticadas exponencialmente de `5s` hasta `40s`.

---

### 2.3 Resolución de Streams de Audio (Cadena de Fallback)

Esta es la pieza más importante para reproducir música de YouTube Music de forma fiable sin PO Token en la mayoría de los casos ([`src/backend.rs`](../src/backend.rs#L2581-L2747), [`src/innertube.rs`](../src/innertube.rs), [`src/webmusic.rs`](../src/webmusic.rs)):

```mermaid
flowchart TD
    Start["Resolver videoId"] --> Local{"¿Existe en\ndescargas offline?"}
    Local -- Sí --> PlayLocal["Leer archivo local .m4a"]
    Local -- No --> Prem{"¿Sesión Premium +\nHQ activo + Solver listo?"}
    Prem -- Sí --> WebM["WebMusic (/player WEB_REMIX)\nItags: 774 Opus 256k / 141 AAC 256k\nResuelve sig/n con QuickJS"]
    WebM -- OK --> Done["Stream listo"]
    WebM -- Error --> VOSCheck
    Prem -- No --> VOSCheck{"¿Modo VisionOS HLS\nactivado?"}
    VOSCheck -- Sí --> VOSHls["VisionOS HLS\n(hlsManifestUrl -> itag 234 AAC-LC)"]
    VOSHls -- OK --> Done
    VOSHls -- Error --> VOS
    VOSCheck -- No --> VOS["VisionOS Progresivo (/player VISIONOS)\nSin PO token ni cifrado\nItags: 251 Opus / 140 AAC / 139 HE-AAC"]
    VOS -- OK --> Done
    VOS -- "LOGIN_REQUIRED / Edad / Premium / Bot" --> SignedIn{"¿Usuario con sesión?"}
    SignedIn -- "Sí + Premium" --> WebM2["WebMusic (/player WEB_REMIX)"]
    SignedIn -- "Sí + RSS Podcast" --> Feed["Podcast Feed URL directa (MP3)"]
    SignedIn -- "Sí (Sin Premium)" --> Fallback["Fallback (yt-dlp / Safari HLS en desktop;\nen Android: cliente móvil / WebView)"]
```

#### 1. Cliente `VISIONOS` (Ruta principal anónima — rápida y sin cifrado)
- **Endpoint:** `POST https://www.youtube.com/youtubei/v1/player?prettyPrint=false`
- **Headers:**
  ```http
  User-Agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15
  X-YouTube-Client-Name: 101
  X-YouTube-Client-Version: 1.02
  X-Goog-Visitor-Id: <visitor_data>
  Origin: https://www.youtube.com
  ```
- **Body:**
  ```json
  {
    "context": {
      "client": {
        "clientName": "VISIONOS",
        "clientVersion": "1.02",
        "deviceMake": "Apple",
        "deviceModel": "RealityDevice17,1",
        "userAgent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        "osName": "visionOS",
        "osVersion": "26.5.23O471",
        "hl": "en",
        "gl": "US",
        "visitorData": "<visitor_data>"
      }
    },
    "videoId": "<video_id>",
    "contentCheckOk": true,
    "racyCheckOk": true
  }
  ```
- **Selección de formato (`streamingData.adaptiveFormats`):**
  - Para **reproducción** (`opus: true`): prioridad de itags `[251, 140, 139]` (251 = Opus WebM ~130–160 kbps, 140 = AAC-LC M4A ~128 kbps, 139 = HE-AAC ~48 kbps).
  - Para **descargas** (`opus: false`): `[140, 139]` (solo AAC/MP4 para poder etiquetar como `.m4a`).
- **Normalización de volumen (Loudness):**
  - Leer `format.loudnessDb`, o fallback a `playerConfig.audioConfig.trackAbsoluteLoudnessLkfs - loudnessTargetLkfs` (objetivo `-14.0 LUFS`).
- **Fallback HLS (`VisionOsHls`):**
  - En redes donde Google corta los streams progresivos de `VISIONOS` a 1 MiB, la misma respuesta incluye `streamingData.hlsManifestUrl`.
  - Se descarga el master M3U8, se busca `#EXT-X-MEDIA:...TYPE=AUDIO...GROUP-ID="234"...URI="..."` (itag 234 = AAC-LC) y se parsean los segmentos `#EXTINF`.

#### 2. Cliente `WEB_REMIX` Autenticado (YouTube Premium 256 kbps / Restricción de edad / Podcasts RSS)
- **Endpoint:** `POST https://music.youtube.com/youtubei/v1/player?prettyPrint=false` (firmado con `SAPISIDHASH`).
- **Body:** incluye obligatoriamente `signatureTimestamp` (`sts`) extraído del `base.js` actual:
  ```json
  {
    "context": { "client": { "clientName": "WEB_REMIX", "clientVersion": "1.20260707.12.00", "hl": "en", "gl": "US" } },
    "videoId": "<video_id>",
    "playbackContext": { "contentPlaybackContext": { "html5Preference": "HTML5_PREF_WANTS", "signatureTimestamp": 20412 } },
    "contentCheckOk": true,
    "racyCheckOk": true
  }
  ```
- **Prioridad de itags:**
  - Reproducción (`opus: true`): `[774, 141, 251, 140, 139]` (774 = Opus ~256 kbps, 141 = AAC-LC ~256 kbps).
  - Descargas (`opus: false`): `[141, 140, 139]`.
- **Podcasts RSS externos:** Si `videoDetails.isExternallyHostedPodcast == true`, la URL directa está en `streamingData.formats[0].url` sin cifrado.
- **URLs cifradas (`signatureCipher`):** Si el formato no tiene `url`, parsear `signatureCipher` como query string (`s`, `sp`, `url`) y resolver `s` y el parámetro `n` de la URL con `jsc.rs`.

---

### 2.4 Desofuscación JS (`sig` y `n`) con QuickJS (`jsc.rs`)

Para cuentas Premium o streams de `WEB_REMIX`, YouTube exige transformar el parámetro `n` (anti-throttling) y `s` (firma) usando funciones ofuscadas de su `base.js` ([`src/jsc.rs`](../src/jsc.rs)):

1. **Descubrir versión del player:** `GET https://www.youtube.com/iframe_api` → extraer ID hexadecimal de 8 caracteres tras `player/` (ej. `5203c085`). TTL en caché: 1 hora.
2. **Descargar `base.js`:** `GET https://www.youtube.com/s/player/{id}/player_ias.vflset/en_US/base.js`.
3. **Extraer `sts`:** buscar `signatureTimestamp:(\d{5})` o `sts:(\d{5})`.
4. **Preprocesar con `yt-dlp/ejs`:** Ejecutar en QuickJS los bundles estáticos `assets/ejs/yt.solver.lib.min.js` y `assets/ejs/yt.solver.core.min.js` pasándoles `{"type": "player", "player": base, "output_preprocessed": true, "requests": []}`.
5. **Compilar a bytecode QuickJS (`.qbc`):** Guardar `{id}.js`, `{id}.sts` y `{id}.qbc` en caché para cargar en milisegundos sin re-parsear 4 MB de JS.
6. **Resolver por canción:** Evaluar `_r.n("<n_in>")` y `_r.sig("<s_in>")` (con watchdog de 60s y auto-cierre del worker tras 20s inactivo para liberar ~20 MB RAM).

---

### 2.5 Descarga Paralela por Rangos, HLS y Reproducción

En [`src/stream.rs`](../src/stream.rs), `ytm-rs` no hace un simple `GET` lineal sino un **buffer paralelo por bloques**:
- **Tamaño de bloques:** Primer bloque = `64 KiB` (inicio instantáneo del decoder), siguientes bloques = `256 KiB`.
- **Concurrencia:** 4 workers concurrentes pidiendo `&range={start}-{end}` (para `googlevideo.com`) o header `Range: bytes={start}-{end}` (para podcasts RSS).
- **Prioridad por seek:** Los workers siempre reclaman el primer bloque faltante a partir de la posición actual de lectura (`want`).
- **Ventana deslizante para archivos > 40 MiB:** Mantiene `40` bloques hacia adelante y `8` hacia atrás para no agotar la RAM en sesiones/mixes de horas.
- **Recuperación automática de errores:**
  - **HTTP 403 en mitad de descarga:** Re-resuelve la URL fresca (hasta 2 veces) verificando que `size` y formato coincidan.
  - **Host muerto o stall (> 20 s sin bytes):** Cambia inmediatamente al host secundario codificado en la propia URL de googlevideo: lee parámetros `mn=sn-a,sn-b` y `fvip=N` y construye `rr{fvip}---{mn[1]}.googlevideo.com`.
- **Prefetch y Gapless:** `Req::Prefetch` descarga solo los primeros `2` bloques (`HEAD_BLOCKS`, ~320 KiB / ~10 s) de la siguiente canción para que el salto sea instantáneo sin desperdiciar datos.

> **Nota para Flutter/Android:** Si usas `just_audio` (basado en ExoPlayer en Android), ExoPlayer ya soporta reproducción directa de URLs HTTPS, HLS (`.m3u8`), WebM/Opus, M4A/AAC y caché local. Sin embargo, para el **fallback de host (`mn`/`fvip`)**, **renovación ante 403** y **User-Agent personalizado**, puedes implementar un `StreamAudioSource` personalizado en Dart o un proxy HTTP local en `127.0.0.1` servido desde Dart/Rust.

---

### 2.6 Reporte de Reproducción e Historial (`report_play` / `watchtime`)

Para que las canciones reproducidas aparezcan en el historial de YouTube Music y mejoren recomendaciones ([`src/ytm.rs`](../src/ytm.rs#L1789-L1846)):
1. Al iniciar la canción (autenticado), llamar `POST /youtubei/v1/player` con `videoId` y `signatureTimestamp`.
2. Generar `cpn`: 16 caracteres aleatorios de `[A-Za-z0-9-_]`.
3. Hacer `GET` autenticado a `playbackTracking.videostatsPlaybackUrl.baseUrl` con query `ver=2&c=WEB_REMIX&cpn={cpn}`.
4. Periódicamente (según `videostatsScheduledFlushWalltimeSeconds`, típicamente 10s, 20s, 30s y luego cada `40s`) y al pausar/terminar (`final=1`), hacer `GET` a `videostatsWatchtimeUrl.baseUrl` con `ver=2&c=WEB_REMIX&cpn={cpn}&cmt={et}&st={from}&et={to}&rt={elapsed}&state=playing|paused`.

---

## 3. Parte B — Letras, Sincronización Karaoke y Traducción

### 3.1 Proveedores y Orden de Prioridad

`ytm-rs` consulta múltiples fuentes en paralelo y permite al usuario cambiar de fuente o fijar una por canción ([`src/lyrics.rs`](../src/lyrics.rs#L29-L131)):

| Prioridad | Clave (`Provider`) | Servicio | Nivel de Sincronización | Formato |
|---|---|---|---|---|
| 1 | `bLyrics-richsynced` | Better Lyrics (`golyrics`) | **Sílaba (`Syllable`)** | Apple TTML |
| 2 | `unison-richsynced` | Unison | **Sílaba (`Syllable`)** | TTML |
| 3 | `binimum-richsynced` | BiniLyrics (`binimum`) | **Sílaba (`Syllable`)** | TTML |
| 4 | `unison-wordsynced` | Unison | **Palabra (`Word`)** | Enhanced LRC |
| 5 | `portato-richsynced` | Better Lyrics Portato (`qq`) | **Palabra (`Word`)** | QQ QRC |
| 6 | `musixmatch-richsync` | Musixmatch | **Palabra (`Word`)** | Enhanced LRC |
| 7 | `bLyrics-synced` | Better Lyrics (`golyrics`) | **Línea (`Line`)** | TTML |
| 8 | `unison-synced` | Unison | **Línea (`Line`)** | TTML / LRC |
| 9 | `binimum-synced` | BiniLyrics (`binimum`) | **Línea (`Line`)** | TTML |
| 10 | `lrclib-synced` | LRCLib | **Línea (`Line`)** | LRC |
| 11 | `legato-synced` | Better Lyrics Legato (`kugou`) | **Línea (`Line`)** | LRC |
| 12 | `musixmatch-synced` | Musixmatch | **Línea (`Line`)** | LRC |
| 13 | `unison-plain` | Unison | **Sin sincronizar (`Unsynced`)** | Texto plano |
| 14 | `lrclib-plain` | LRCLib | **Sin sincronizar (`Unsynced`)** | Texto plano |
| 15 | `yt-lyrics` | YouTube Music (pestaña Lyrics) | **Sin sincronizar (`Unsynced`)** | Texto plano |

---

### 3.2 Flujo de Obtención y Cloudflare Turnstile (JWT)

Para cada canción se lanzan **3 peticiones en paralelo** (`tokio::join!`) y 1 condicional:

1. **Better Lyrics API (SSE):**
   - **Endpoint:** `POST https://lyrics.api.dacubeking.com/v2/lyrics` (`application/x-www-form-urlencoded`)
   - **Campos:** `videoId`, `song`, `artist`, `duration` (segundos), `album` (opcional), `alwaysFetchMetadata=false`, `token=<JWT>`.
   - **Respuesta:** Stream SSE (`event:` / `data:`) con eventos por proveedor (`golyrics`, `binimum`, `musixmatch`, `lrclib`, `kugou`, `qq`) y `event: metadata`.
   - **Obtención del JWT (válido 24h):**
     - Cargar `https://lyrics.api.dacubeking.com/challenge` en un WebView (invisible por defecto; se muestra si Turnstile dispara `data-before-interactive-callback` o pasan 15s, [`src/turnstile.rs`](../src/turnstile.rs)).
     - Capturar el mensaje `window.postMessage` con `type === 'turnstile-token'`.
     - Intercambiar el token en `POST https://lyrics.api.dacubeking.com/verify-turnstile` con `{"token": "<turnstile_token>"}` → devuelve `{"jwt": "..."}`.
     - Cachear el JWT en disco (`lyrics_jwt`) y reutilizarlo mientras falten `> 60s` para su `exp`.

2. **Unison API (GET directo, sin Turnstile):**
   - **Endpoint:** `GET https://unison.betterlyrics.org/lyrics?v={videoId}&song={song}&artist={artist}&duration={sec}&album={album}`
   - **Respuesta JSON:** `data.format` (`"ttml"`, `"lrc"`, `"plain"`), `data.lyrics`, `data.syncType`, `data.submitter` (`displayName`, `keyId` — Unison pide mostrar crédito con enlace a `https://unison.betterlyrics.org/song/{videoId}`).

3. **YouTube Music Lyrics Tab (InnerTube anónimo):**
   - `POST /youtubei/v1/next` con `{"videoId": id}` → buscar en `watchNextTabbedResultsRenderer.tabs` el `browseId` que empiece por `MPLY`.
   - `POST /youtubei/v1/browse` con `{"browseId": "MPLY..."}` → concatenar `musicDescriptionShelfRenderer.description.runs[].text`.

4. **LRCLib Directo (si el SSE no trajo LRCLib):**
   - Limpiar título (`ytm::lyrics_names`): quitar sufijos de video `(Official Video)`, prefijo `"Artist - "` y `"(feat. ...)"`.
   - **Endpoint:** `GET https://lrclib.net/api/search?track_name={bare_song}&artist_name={main_artist}` con `User-Agent` identificando tu app.
   - Filtrar resultados con `instrumental != true` y diferencia de duración `<= 3 segundos`, priorizando los que tengan `syncedLyrics`.

---

### 3.3 Formatos y Parsers (TTML, Enhanced LRC, QRC, Plain)

Todos los parsers producen el mismo modelo unificado (`Vec<Line>`):

- **Apple-style TTML (`parse_ttml`)**:
  - Parsea XML (`<tt>`, `<head><metadata>`, `<body><div><p>`).
  - Soporta tiempos en `1.5s`, `250ms`, `2m`, `h:m:s.fff`.
  - Extrae **agentes/voces** (`v1`, `v2` para duetos, `v1000` para coro/todos) — en UI Apple Music, `v2` suele alinearse a la derecha.
  - Extrae **voces de fondo** (`<span role="x-bg">`) marcando `Part.bg = true`.
  - Extrae **traducciones y transliteraciones embebidas** en `<iTunesMetadata><translations>` / `<transliterations>` enlazadas por atributo `key` / `for`.
  - Extrae `songwriters`.
- **LRC y Enhanced LRC (`parse_lrc` + `lrc_fixers`)**:
  - Timestamps de línea `[mm:ss.xx]` y de palabra `<mm:ss.xx>`.
  - Soporta `[bg: ...]` al final de la línea para coros de fondo.
  - Aplica `[offset: ...]` (en segundos) y filtra líneas de créditos (`Written by:`, `作词 :`, etc.).
  - `lrc_fixers` corrige peculiaridades de Musixmatch (espacios que absorben duración o palabras con duración artificial ≤ 100ms).
- **QRC (`parse_qrc`)**:
  - Formato de QQ Music: `[start_ms,dur_ms]Texto(start_ms,dur_ms)...`.
  - Elimina líneas iniciales de título/artista usando similitud Sørensen–Dice (`> 0.5`) y extrae prefijos `"Cantante: ..."` como `agent`.
- **Pausas Instrumentales (`insert_instrumentals`)**:
  - Cualquier hueco `> 5000 ms` antes de la primera línea, entre líneas o al final se convierte automáticamente en una `Line { instrumental: true }` (renderizada como los 3 puntos pulsantes estilo Apple Music).

---

### 3.4 Motor de Sincronización y Animación Estilo Apple Music

En [`src/ui/karaoke.rs`](../src/ui/karaoke.rs#L1-L120) están las constantes exactas del motor de sincronización (portadas de Better Lyrics `@braccato/core`):

- **Adelanto del reloj visual (compensación perceptiva):**
  - Letras sincronizadas por **palabra/sílaba** (`Sync::Word`): `display_time = playback_pos + 0.150 s + user_offset`
  - Letras sincronizadas por **línea** (`Sync::Line`): `display_time = playback_pos + 0.115 s + user_offset`
- **Offset manual por canción y fuente:** Guardado como mapa `"videoId|provider_key" -> offset_seconds` (ajustable en pasos de `±0.1s`).
- **Progreso de barrido karaoke (gradiente por palabra):**
  - El barrido arranca un `10%` antes del inicio de la palabra (`SWIPE_LEAD = 0.1`) y dura `1.6×` la duración de la palabra (`SWIPE_DURATION = 1.6`).
  - Gradiente suave de 10% de ancho avanzando de `-0.2..-0.1` hasta `1.4..1.5`.
  - Palabras largas (`>= 1.5s`, `LONG_WORD`) activan efecto de expansión/brillo extra.
- **Animación de líneas y scroll:**
  - Escala de línea activa: `0.95 -> 1.0` en `166 ms`.
  - Scroll automático: curva `Cubic(0.86, 0.0, 0.2, 1.0)` (`750 ms+`), con adelanto de `0.5s` (`ENDING_THRESHOLD`), y pausa automática durante `25 s` (`USER_SCROLL_RESUME`) si el usuario hace scroll manual.
  - Tap en cualquier línea → `player.seek(Duration(milliseconds: line.start))`.

---

### 3.5 Traducción y Romanización

Implementado en [`src/translate.rs`](../src/translate.rs), con caché en disco por `{videoId}_{provider}_{target_lang}.json`:
1. Deduplica líneas únicas (para no traducir estribillos repetidos).
2. **Paso 1 (Unison):** `POST https://unison.betterlyrics.org/translate` con `{"lines": [...], "to": targetLang, "from": sourceLang?}` → devuelve `translation` y `romanization` en una sola petición.
3. **Paso 2 (Fallback Google Translate sin API key):**
   - Endpoints alternos (si el primero da 429, usa el segundo):
     - `POST https://translate.googleapis.com/translate_a/single?client=gtx`
     - `POST https://clients5.google.com/translate_a/single?client=dict-chrome-ex`
   - **Romanización** (solo líneas con caracteres no latinos detectados por rango Unicode: `ja`, `ko`, `zh`, `ru`, `ar`, `hi`, etc.): une líneas con separador numérico `0000` y pide `sl={lang}&tl={lang}-Latn&dt=t&dt=rm`.
   - **Traducción:** une líneas con `\n\n;\n\n` y pide `sl=auto&tl={target}&dt=t`.

---

## 4. Parte C — Descargas Offline, Etiquetado MP4, Portadas y Canvas

### 4.1 Descarga de Canciones y Gestión Offline

El flujo de descarga ([`src/backend.rs`](../src/backend.rs#L2416-L2561) y [`src/downloads.rs`](../src/downloads.rs)) sigue estos pasos:
1. **Resolución de mejor calidad AAC:** Llama a `resolve(video_id, best: true)` que fuerza `opus = false` (itags `141` con Premium 256 kbps o `140` 128 kbps en contenedor MP4/AAC) y descarta streams HLS/RSS.
2. **Descarga con prioridad de ancho de banda:** Usa `stream::download_behind`, que cede el paso si la canción actualmente en reproducción aún está llenando su buffer.
3. **Descarga de portada en alta resolución:** Toma el thumbnail del `Track` y pide la versión de `1200×1200` (`sized(url, 1200)`).
4. **Parche de marca MP4 (`ftyp`):** YouTube sirve los archivos con brand `"dash"` en los bytes `8..12`. `ytm-rs` reemplaza `"dash"` por `"M4A "` para compatibilidad universal con reproductores nativos (Android MediaStore, VLC, etc.).
5. **Escritura atómica:** Escribe primero a `{nombre}.m4a.part`, etiqueta, y renombra atómicamente a `{nombre}.m4a`.
6. **Índice local `downloads.json`:** Mapea `video_id -> Entry { path, duration_ms, loudness_db, stands_for, videos, song, track, list }`.
   - Si el usuario descarga un video musical pero tiene activada la versión canción, enlaza el `video_id` del video con el archivo de la canción (`stands_for` / `videos`) para reproducirlo offline sin duplicar archivos.
7. **Letras offline:** Tras guardar el audio, descarga y guarda el `LyricsSet` completo en `<data_dir>/lyrics/{video_id}.json` y actualiza la etiqueta de letras dentro del `.m4a`.

---

### 4.2 Etiquetado `.m4a` (Metadatos, Portada y Letras LRC)

Usando átomos estándar de iTunes/MP4 (`mp4ameta` en Rust, o `audiotags` / `metadata_god` / FFI Rust en Flutter):
- **Título (`©nam`):** `track.title`
- **Artistas (`©ART`):** todos los `track.artists`
- **Artista del álbum (`aART`):** primer artista
- **Álbum (`©alb`):** `track.album.name`
- **Número de pista (`trkn`):** `track.track_nr`
- **Explícito (`rtng`):** `Explicit` si `track.explicit == true`
- **Portada (`covr`):** JPEG (`0xFF 0xD8`) o PNG (`0x89 'P' 'N' 'G'`) de `1200×1200`
- **Letras embebidas (`©lyr`):**
  - Modo `Synced` (por defecto): convierte el proveedor activo a formato LRC `[mm:ss.xx]Texto` aplicando el `offset` del usuario e insertando líneas vacías `[mm:ss.xx]` en pausas instrumentales `> 5s` (`lyrics::to_lrc`).
  - Modo `Plain`: solo texto plano.
  - Modo `Off`: sin etiqueta.

---

### 4.3 Portadas: Redimensionado CDN, Recorte Cuadrado y Caché

Definido en [`src/model.rs`](../src/model.rs#L10-L140) y [`src/images.rs`](../src/images.rs):
1. **Redimensionado dinámico en Google CDN (`sized(url, px)`):**
   - Si la URL pertenece a `googleusercontent.com` o `ggpht.com` y contiene `=`, reemplaza el sufijo por `=w{px}-h{px}[-p]-l90-rj` (conservando `-p` si el original pedía recorte cuadrado `-p` o `-c`, típico en fotos de artistas).
   - Tamaños recomendados: `120`/`226` para listas, `544` para miniaturas grandes, `1200` para pantalla Now Playing y descargas.
2. **Thumbnails de video (`i.ytimg.com`):**
   - `ytimg_max(url)` intenta `https://i.ytimg.com/vi/{id}/maxresdefault.jpg` (1280×720) con fallback al original.
3. **Recorte cuadrado inteligente (`square_crop_px` / `square_uv`):**
   - Si `aspect_ratio > 1.6` (16:9): recorta el cuadrado central de lado `height`.
   - Si `1.2 < aspect_ratio <= 1.6` (4:3 con barras negras de YouTube): recorta el `75%` vertical central (`side = height * 0.75`) para eliminar el letterboxing negro.
   - Si `<= 1.2`: ya es cuadrada.
4. **Caché de portadas:**
   - Disco en `<data_dir>/thumbs/<hash_url>` (máx. `256 KB` por archivo, presupuesto total `64 MB`, poda LRU por fecha de modificación).
   - Concurrencia limitada a `8` descargas simultáneas.

---

### 4.4 Procesamiento de Color y Fondo Difuminado (Estilo Apple Music)

Para lograr el fondo fluido y el color de acento estilo Apple Music en Cupertino ([`src/art.rs`](../src/art.rs)):
1. Recortar la portada a cuadrado (`square_crop_px`) y redimensionar a **`64×64`**.
2. **Análisis de paleta (`analyse`):**
   - Ignora píxeles oscuros (`max(R,G,B) <= 0.45`) para que el ruido de compresión en portadas negras no genere acentos falsos.
   - Puntúa cada píxel por `sat^2 * (1 - |max - 0.75|) * smoothstep(0.45, 0.6, max)` y los agrupa en **12 cubetas de tono (30° c/u)**.
   - Elige la ventana de 3 cubetas adyacentes más fuerte que cubra al menos el `1.5%` de la portada (`VIVID_SHARE`), levanta su luminosidad con tope (`gain_cap = 3.5`) y garantiza luma mínima `90/255` (`ACCENT_LUMA`) para legibilidad sobre fondos oscuros.
   - Si la portada es escala de grises (`colour <= 0.05`), devuelve un acento neutro gris/blanco sin inventar tonos.
3. **Tinte + Blur (`backdrop`):**
   - Tinta las zonas oscuras hacia el acento atenuado (`TINT = 0.45`, luma máx `110`) proporcionalmente a la coloración de la portada.
   - Aplica 3 pasadas de box-blur de radio 6 sobre la imagen `64×64` (ultraligero para animar en un shader o `BackdropFilter` en Flutter).
   - Calcula `brightness` (0..1) y `readable_dim` para oscurecer portadas muy claras detrás de texto blanco.

---

### 4.5 Portadas Animadas (Apple Music Canvas)

Implementado en [`src/canvas.rs`](../src/canvas.rs), ideal para un cliente con tema Cupertino:
1. **Token público de Apple Music Web:**
   - `GET https://music.apple.com/us/browse` → localizar scripts `/assets/index*.js` → extraer el JWT (`eyJ...`) incrustado y cachearlo hasta su `exp`.
2. **Búsqueda en catálogo Apple Music:**
   - `GET https://amp-api.music.apple.com/v1/catalog/us/search?term={artist}+{clean_title}+{album}&types=songs&limit=10&extend=editorialVideo&include=albums`
   - Headers: `Authorization: Bearer {token}`, `Origin: https://music.apple.com`, `Referer: https://music.apple.com/`.
3. **Validación estricta:** Normaliza unicode (NFD sin acentos), verifica que coincidan todos los artistas y el título limpio, y descarta recopilatorios (`essentials`, `dj mix`, `today's hits`, etc.).
4. **Extracción del video HLS:**
   - Busca en `attributes.editorialVideo` (primero de la canción y si no del álbum vía `/v1/catalog/us/albums/{id}?extend=editorialVideo`) las claves en orden: `motionDetailSquare`, `motionSquareVideo1x1`, `motionDetailTall`, `motionTallVideo3x4`.
   - Caché local en `animated_covers.json` (hits válidos 30 días, misses 3 días, máx. 3000 entradas).

---

## 5. Modelos de Datos Principales

Resumen de los tipos serializables (`serde` / JSON) para mapear directamente a clases Dart (`freezed` / `json_serializable`) o structs FFI:

```dart
// Equivalente en Dart de src/model.rs y src/lyrics.rs

class Thumb {
  final String url;
  final int width;
  final int height;
}

class MediaLink {
  final String name;
  final String? id; // browseId de artista o álbum
}

class Track {
  final String id;          // videoId de YouTube
  final String title;
  final List<MediaLink> artists;
  final MediaLink? album;
  final int? duration;      // segundos
  final List<Thumb> thumbs;
  final int? trackNr;
  final int? plays;
  final bool musicVideo;
  final bool video;
  final bool explicit;
  final String? standsFor;  // videoId original si es versión audio de un MV
}

enum SyncType { none, line, word }

class LyricPart {
  final int startMs;
  final int durMs;
  final String text;
  final bool isBackground;  // voces de fondo (x-bg / [bg:...])
}

class LyricLine {
  final int startMs;
  final int durMs;
  final String text;
  final List<LyricPart> parts;
  final String? agent;      // "v1", "v2", "v1000"
  final bool instrumental;
  final List<({String lang, String text})> translations;
  final String? romanization;
  final List<LyricPart> timedRoman;
}

class LyricsData {
  final List<LyricLine> lines;
  final SyncType sync;
  final String providerKey; // ej. "bLyrics-richsynced"
  final String? language;
  final List<String> songwriters;
}
```

---

## 6. Arquitectura Recomendada para Flutter + Android (Cupertino)

Para construir el APK en Flutter con tema Apple Cupertino aprovechando todo lo documentado, tienes **dos caminos** (ambos viables; el primero es el más potente y mantiene 100% paridad con `ytm-rs`):

### Opción 1 (Recomendada): Núcleo Rust compilado para Android + Flutter (`flutter_rust_bridge`)
Extraer los módulos sin UI de `ytm-rs` a una crate biblioteca `ytm-core` (`innertube`, `ytmapi`, `ytm`, `webmusic`, `jsc`, `lyrics`, `translate`, `downloads`, `art`, `canvas`, `model`) y compilarla para `aarch64-linux-android` y `armv7-linux-androideabi`:
- **Ventajas:** Reutilizas **QuickJS (`rquickjs`) + `assets/ejs/`**, todos los parsers (TTML/LRC/QRC/InnerTube), `mp4ameta` y el algoritmo de color `art.rs` sin reescribir ~12,000 líneas de lógica compleja y sensible a cambios de YouTube.
- **Adaptaciones mínimas para Android:**
  - Eliminar dependencias de escritorio (`eframe`, `egui`, `winit`, `tao`, `wry`, `rodio`, `souvlaki`, `tray-icon`, `ytdlp` binario).
  - Reemplazar `login.rs` y `turnstile.rs` por `flutter_inappwebview` / `webview_flutter` en Flutter, pasando las cookies y el token Turnstile a `ytm-core` por FFI.
  - Guardar credenciales (`vault.rs`) con `flutter_secure_storage` (Android Keystore).

### Opción 2: 100% Dart / Flutter puro
Reimplementar los endpoints documentados en las Secciones 2, 3 y 4 usando `dio` / `http`:
- **Ventajas:** Build más simple sin NDK de Rust.
- **Consideración clave:** Para usuarios **anónimos / gratuitos**, `VISIONOS` y `VISIONOS HLS` funcionan 100% en Dart puro sin necesidad de solver JS. Solo necesitarías un motor JS (como `flutter_js` con QuickJS) si quieres soportar streams cifrados de cuentas **YouTube Premium (256 kbps)** vía `WEB_REMIX`.

### Stack Recomendado en Flutter (Android + Cupertino)

| Capa | Paquete Flutter recomendado | Uso |
|---|---|---|
| **UI Cupertino** | `cupertino_icons`, `CupertinoApp`, `CupertinoTabScaffold`, `CupertinoSliverNavigationBar`, `BackdropFilter` | Navegación iOS, transparencias tipo Apple Music, sheets modales |
| **Reproducción de Audio** | `just_audio` + `audio_service` + `audio_session` | ExoPlayer nativo en Android (Opus WebM, AAC M4A, HLS M3U8), reproducción en segundo plano, controles en notificación/pantalla de bloqueo |
| **Video / Canvas** | `video_player` (ExoPlayer) | Reproducción en bucle de portadas animadas HLS de Apple Music (`canvas.rs`) |
| **WebView (Login + Turnstile)** | `flutter_inappwebview` | Login Google (captura de cookies `HttpOnly` como `SAPISID`) y reto Cloudflare Turnstile para Better Lyrics |
| **Almacenamiento Seguro** | `flutter_secure_storage` | Guardar cookies de sesión Google y JWT de letras |
| **Estado** | `riverpod` o `bloc` | Gestión reactiva de cola, estado de reproducción, posición (60 fps para karaoke) y descargas |
| **Caché de Imágenes** | `cached_network_image` | Caché en disco/RAM de portadas redimensionadas con `sized(url, px)` |
| **Fondo Fluido + Karaoke** | `FragmentShader` (GLSL) + `CustomPainter` / `ShaderMask` | Fondo animado con la textura `64×64` de `art.rs` y barrido de gradiente palabra por palabra |


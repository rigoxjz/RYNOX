# Documentación Técnica de Apolo Music

> **Autor:** Ing. Richard García Escobedo — **Software Escobedo**  
> **Proyecto Base / Backend de referencia:** [ytm-rs](https://github.com/grapedjuice/ytm-rs) (`grapedjuice` & colaboradores, licencia GPL-3.0)  
> **Versión documentada:** `0.0.2`

---

## 1. Visión General de la Arquitectura (MVC)

**Apolo Music** está organizado bajo una arquitectura **MVC (Model–View–Controller)** desacoplada en cuatro capas principales dentro de `lib/`:

```mermaid
flowchart TD
    V["View (Cupertino UI & Widgets)"] -->|Acciones del usuario| C["Controller (ChangeNotifier / Estado)"]
    C -->|Solicita datos / operaciones| D["DAO (Red, Audio, Almacenamiento Local)"]
    D -->|Mapea respuestas y archivos| M["DTO (Modelos Inmutables de Datos)"]
    C -->|Notifica cambios| V
    D -->|MediaSession & Foreground Service| OS["Android OS (Notificación / Pantalla de Bloqueo)"]
```

| Capa | Carpeta | Responsabilidad |
| :--- | :--- | :--- |
| **Tema** | `lib/app/` | Tokens visuales estilo Apple Music oscuro y `CupertinoThemeData` (`inherit: false` para transiciones limpias). |
| **DTO** | `lib/dto/` | Estructuras de datos inmutables con serialización `toJson` / `fromJson`. |
| **DAO** | `lib/dao/` | Acceso a APIs externas (YouTube Music InnerTube, letras, GitHub Releases, Telemetría, Feedback), proxy local de audio, `AudioHandler` y persistencia en disco. |
| **Controller** | `lib/controller/` | Lógica de negocio, estado reactivo (`ChangeNotifier`), coordinación entre DAOs y aislamiento por perfil. |
| **View** | `lib/view/` | Pantallas Cupertino, animaciones (Hero, degradados en loop, letras a 60 fps, menú blur) y componentes reutilizables. |

---

## 2. Capa DTO (`lib/dto/`)

Modelos puros sin lógica de red ni de interfaz:

- **`track_dto.dart`**:
  - `ThumbDto`: miniaturas con URL y dimensiones.
  - `MediaLinkDto`: enlace navegable a artista o álbum (`name`, `id`).
  - `TrackDto`: pista musical (`id`, `title`, `artists`, `album`, `durationSeconds`, `thumbs`, `trackNr`, `plays`, `explicit`).
  - `TargetDto` / `CardDto` / `ShelfDto` / `ChipDto`: estructura de secciones y tarjetas de Inicio, Búsqueda y Artistas (`ShelfDto.songs`, `ShelfDto.cards`).
  - `HomePageDto`, `CollectionDto`, `ArtistPageDto`, `SearchResultsDto` (incluye resultados filtrados y `unfilteredCards` / `unfilteredTracks`).
- **`stream_dto.dart`**:
  - `ResolvedAudioDto`: flujo de audio resuelto (`AudioSourceType`: `progressive`, `hls`, `localFile`), URL o ruta local, cabeceras, tamaño en bytes, duración y `loudnessDb`.
- **`lyrics_dto.dart`**:
  - `LyricsSyncType` (`none`, `line`, `word`), `LyricsProvider`, `LyricPartDto` (sílabas/palabras con `startMs`/`durMs`), `LyricLineDto`, `LyricsDto`, `LyricsSetDto` y `LyricsExtrasDto` (traducción y romanización).
- **`download_dto.dart`**:
  - `DownloadEntryDto`: registro persistido de canción descargada (ruta `.m4a`, ruta de carátula local, metadatos `TrackDto`, fecha).
  - `DownloadTaskDto`: estado y progreso en vivo de descargas activas.
  - `ArtPaletteDto`: paleta extraída de la portada (`accent`, `backdropTop`, `backdropBottom`, `brightness`).
- **`profile_dto.dart`**:
  - `ProfileDto`: perfil local (`id`, `name`, `colorValue`, `createdAt`, iniciales automáticas).
- **`playlist_dto.dart`**:
  - `LocalPlaylistDto`: playlist personalizada local por perfil (`id`, `name`, `tracks`, `createdAt`, `updatedAt`).

---

## 3. Capa DAO (`lib/dao/`)

Encargada de toda la comunicación externa, procesamiento de audio y persistencia local:

- **`innertube_dao.dart`**: Cliente HTTP para YouTube Music InnerTube (`WEB_REMIX`, `X-YouTube-Client-Name: 67`, región `MX`, idioma `es`), manejo de `visitorData`, caché local y reintentos con backoff.
- **`ytm_dao.dart`**:
  - `fetchHome()` / `fetchHomeMore()`: pantalla de inicio y paginación.
  - `searchAll()` / `searchUnfiltered()` / `searchTracks()` / `searchCards()` / `suggestions()`: búsqueda general sin filtros (`musicCardShelfRenderer` + secciones) y filtrada por categoría.
  - `fetchCollection()` / `fetchArtist()`: álbumes, playlists y perfiles de artistas. Para canales de YouTube no oficiales (`UC...`), consulta automáticamente la playlist de subidas completas (`VLUU...`) del canal.
  - `fetchRadio()`: cola de radio automática a partir de una pista semilla.
- **`stream_dao.dart`**: Resolución de streams de audio de alta calidad (AAC-LC progresivo / HLS fallback) y descarga por bloques `&range=` con respaldo de cluster `googlevideo`.
- **`audio_proxy_dao.dart`**: Servidor HTTP local en `127.0.0.1` que entrega rangos `206 Partial Content` a ExoPlayer/just_audio evitando errores de streaming y capturando desconexiones de socket (`Broken pipe`) en cambios rápidos de pista.
- **`apolo_audio_handler.dart`**: Extiende `BaseAudioHandler with SeekHandler` (`audio_service`). Mantiene la música sonando en segundo plano incluso al cerrar/deslizar la app (`onTaskRemoved`) y publica `MediaItem` + `PlaybackState` para el reproductor nativo de pantalla de bloqueo y notificaciones.
- **`lyrics_dao.dart`**: Consulta paralela de letras sincronizadas (Unison, LRCLib, YouTube Music), parsers LRC/TTML y traducción.
- **`art_dao.dart`**: Redimensionado inteligente de portadas CDN de Google y extracción de paleta dominante estilo Apple Music.
- **`profile_dao.dart`**: Persistencia atómica de perfiles en `ytm_profiles/profiles.json`, creación/renombrado/eliminación y migración automática de descargas heredadas.
- **`download_dao.dart`**: Descarga por bloques de 256 KiB a `.m4a` (con parche `ftyp` `dash` → `M4A `), portada en alta resolución y letras offline, aislado por perfil en `ytm_profiles/<profileId>/downloads/`.
- **`playlist_dao.dart`**: Persistencia de playlists locales por perfil en `ytm_profiles/<profileId>/playlists.json` (crear, renombrar, eliminar, agregar/quitar pistas y reordenar con `moveTrack`).
- **`telemetry_dao.dart`**: Cliente ligero y anónimo de telemetría (UUID local, tiempo de reproducción activa, tiempo en app, pista reproducida y modo online/offline) enviado por HTTPS a `API-Validador`.
- **`feedback_dao.dart`**: Envío de recomendaciones y reportes de error (correo, tipo, comentario y versión de la app) a `API-Validador`.
- **`update_dao.dart`**: Comprobación automática de nuevas versiones contra GitHub Releases (`releases/latest`) con descarga directa del `.apk`.

---

## 4. Capa Controller (`lib/controller/`)

Cada controlador extiende `ChangeNotifier` y coordina el estado de la UI:

- **`player_controller.dart`**: Gestiona cola de reproducción, `ActiveCollectionContext` (para regresar a la playlist/álbum activo), reproducción offline prioritaria sobre online, shuffle, repeat, radio automática, paleta dinámica y aislamiento al cambiar de perfil (`onProfileSwitched`).
- **`home_controller.dart`**: Carga el feed de Inicio, genera recomendaciones personalizadas por perfil en modo online (*Recomendado para `<Perfil>`* y *Porque escuchas a `<Artista>`*) y activa automáticamente el **Modo sin conexión** cuando no hay red.
- **`search_controller.dart`**: Sugerencias con debounce, búsqueda multi-pestaña (con *Sin filtros* por defecto) e historial persistente de hasta 12 búsquedas recientes (`apolo_search_history.json`).
- **`lyrics_controller.dart`**: Carga única por `track.id` (sin loops cuando no hay letras), compensación perceptual de tiempo (`+150 ms` palabra / `+115 ms` línea), ajuste manual (`-0.1s` / `+0.1s`), cambio de proveedor y traducción.
- **`download_controller.dart`**: Cola de descargas activas con progreso en tiempo real y conmutación de almacenamiento al cambiar de perfil (`switchProfile`).
- **`playlist_controller.dart`**: Gestión de playlists locales aisladas por perfil + `PlaylistScope` (`InheritedNotifier`) para acceso global desde cualquier vista o menú contextual.
- **`profile_controller.dart`**: Orquesta creación, cambio y eliminación de perfiles sincronizando `DownloadController`, `PlaylistController` y `PlayerController`.
- **`collection_controller.dart`**: Carga de álbumes, playlists y páginas de artistas con manejo amigable de errores sin red.

---

## 5. Capa View (`lib/view/`)

### Pantallas Principales
- **`root_shell.dart`**: `CupertinoTabScaffold` con 3 pestañas (*Inicio*, *Biblioteca*, *Buscar*), `navigatorKey` independiente por pestaña (manteniendo siempre visible el `MiniPlayer`), invitación inicial al Canal de WhatsApp y verificación automática de actualizaciones.
- **`home_view.dart`**: Feed de Inicio con recomendaciones personalizadas por perfil en modo online y vista en cuadrícula de tarjetas cuadradas (Playlists, Álbumes descargados y Canciones descargadas) en modo offline.
- **`library_view.dart`**: Biblioteca aislada por perfil con banner selector de perfil, sección de **Playlists locales**, agrupación automática de **Álbumes descargados** (2+ pistas del mismo álbum), **Canciones sueltas** y alternancia **Lista ↔ Cuadrícula**.
- **`search_view.dart`**: Buscador con historial de 12 registros, sugerencias en vivo y barra horizontal de filtros (*Sin filtros*, *Canciones*, *Artistas*, *Álbumes*, *Playlists*, *Videos*).
- **`now_playing_sheet.dart`**: Reproductor a pantalla completa con transición `Hero` de la carátula, fondo degradado animado en loop, arrastre vertical para minimizar, acceso directo a la playlist activa y al artista, barra de progreso minimalista estilo Apple Music con vibración háptica y conmutación entre **Carátula**, **Letras** y **Cola**.
- **`lyrics_view.dart`**: Letras sincronizadas a 60 fps (`Ticker`) con desenfoque progresivo en líneas inactivas, barrido luminoso, animación palabra por palabra y puntos instrumentales animados.
- **`artist_view.dart`**: Encabezado **Hero** a pantalla completa con degradado oscuro, botón circular rojo de Play, canciones/videos del artista (incluyendo canales no verificados) y respaldo offline automático.
- **`collection_view.dart` / `offline_album_view.dart`**: Vistas de detalle para álbumes/playlists online y álbumes descargados 100% offline.
- **`local_playlist_view.dart`**: Detalle de playlist local con cambio **Lista ↔ Cuadrícula** y gesto de deslizar hacia la izquierda (`←`) para **Subir / Bajar / Quitar** canciones.
- **`queue_view.dart`**: Cola de reproducción activa con shuffle, repetición y radio automática.
- **`about_view.dart` / `feedback_view.dart`**: Pantalla de Información (logos SVG de Apolo y Software Escobedo, créditos a `ytm-rs`, Canal de WhatsApp, buscador de actualizaciones) y pantalla independiente de **Soporte y Sugerencias**.

### Widgets Reutilizables (`lib/view/widgets/`)
- **`mini_player.dart`**: Barra flotante translúcida con `Hero` sincronizado hacia `NowPlayingSheet`.
- **`track_tile.dart`**: Fila de canción con indicador de pista activa, badge explícito, estado de descarga y toque largo.
- **`track_context_menu.dart`**: Menú contextual flotante con `BackdropFilter` blur (Reproducir a continuación, Agregar a la cola, Agregar a playlist, Descargar/Eliminar).
- **`artwork_image.dart`**: Carga priorizando portada local offline y respaldo con `CachedNetworkImage`.
- **`profile_switcher_sheet.dart`**: Modal de gestión y cambio rápido de perfiles.
- **`whatsapp_invite_dialog.dart`**: Modal de invitación única al Canal Oficial de WhatsApp.

---

## 6. Integración Android y Releases

- **`AndroidManifest.xml`**: Permisos `INTERNET`, `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `POST_NOTIFICATIONS`, declaración de `AudioService` (`stopWithTask="false"`), `MediaButtonReceiver` y `<queries>` para `https`.
- **`MainActivity.kt`**: Extiende `AudioServiceActivity` para enlazar el motor Flutter con el servicio de audio en segundo plano.
- **`res/raw/keep.xml`**: Protege `@drawable/ic_stat_apolo` y los recursos del Adaptive Icon frente al *Resource Shrinker* en compilaciones `release`.
- **`.github/workflows/release.yml`**: Workflow de GitHub Actions que ejecuta pruebas, compila el APK `release` y publica el Release automáticamente al subir un tag `v*`.


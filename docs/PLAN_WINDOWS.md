# Plan de trabajo: Apolo Music para Windows

Objetivo: tener un cliente de Windows (`.exe` con instalador) que funcione **por sí solo**, con el mismo código Flutter que la app de Android. Cuando ya funcione, sigue la fase de vincular dispositivos para continuar en la PC lo que suena en el teléfono (sección 6).

Fuera de alcance por ahora: el control remoto en vivo (pausar o cambiar la canción de otro dispositivo al instante).

---

## 1. ¿Hay que trabajar en Windows?

**No para programar, sí para compilar y probar.**

- Flutter **no compila el `.exe` desde Linux**: el build de Windows necesita Visual Studio (MSVC), que solo corre en Windows.
- Aun así, puedes seguir programando en Linux:
  1. **Programar y probar en Linux**: se agrega el soporte de escritorio de Linux (`flutter create --platforms=linux,windows .`) y la app corre en una ventana con `flutter run -d linux`. Casi todo el código de escritorio (ventana, audio con media_kit, rutas, layout) es el mismo para Linux y Windows, así que la mayoría de los errores se ven aquí.
  2. **Compilar el `.exe` en GitHub Actions**: un job con `runs-on: windows-latest` corre `flutter build windows` y deja el instalador como archivo descargable. No hace falta tener Windows para compilar.
  3. **Probar en Windows de verdad**: en una PC con Windows o una máquina virtual (VirtualBox/QEMU con Windows 11), para lo que solo existe en Windows: los controles de multimedia del sistema (SMTC), el instalador y el aviso de SmartScreen.

**Opcional:** si vas a depurar mucho en Windows, instala ahí Flutter + Visual Studio 2022 ("Desktop development with C++") y clona el repo. Así tienes `flutter run -d windows` con recarga en caliente.

---

## 2. Qué ya sirve tal cual y qué hay que adaptar

Estado actual del código (v0.0.4):

| Parte | Archivo(s) | En Windows |
|---|---|---|
| Búsqueda, inicio, álbumes, artistas (InnerTube) | `dao/ytm_dao.dart`, `dao/innertube_dao.dart` | Dart puro, **sirve igual** |
| Obtener el audio de cada canción | `dao/stream_dao.dart`, `dao/audio_proxy_dao.dart` | Dart puro, debería servir; hay que probar el proxy local |
| Letras y animaciones | `dao/lyrics_dao.dart`, vistas de letras | **Sirve igual** |
| Telemetría | `dao/telemetry_dao.dart` | Sirve; ya manda `os` y la versión |
| **Reproducción de audio** | `just_audio` + `audio_service` (`main.dart`, `apolo_audio_handler.dart`) | `just_audio` **no reproduce en Windows** sin un backend → agregar `just_audio_media_kit` + `media_kit_libs_windows_audio`. `audio_service` no hace nada en Windows → controles del sistema con `smtc_windows` |
| Volumen | `controller/volume_controller.dart` (canal `apolo/volume`) | Canal solo de Android → **proteger con `Platform.isAndroid`** y usar el volumen del reproductor |
| Permiso de almacenamiento | `dao/storage_access_dao.dart` | Ya devuelve `true` fuera de Android ✅ |
| Carpetas de música y respaldo | `dao/download_dao.dart`, `dao/backup_dao.dart` | Rutas `/storage/emulated/0/...` solo Android → en Windows: `Música\Apolo` y `Documentos\ApoloBackup` del usuario |
| Widget de inicio | `dao/home_widget_dao.dart` | Ya se salta fuera de Android ✅ |
| Auto-actualización | `dao/update_dao.dart`, `AppUpdater.kt` | Solo Android → versión Windows: descargar el instalador `.exe`, verificar SHA-256 y ejecutarlo (fase 4) |
| Versión mostrada | `UpdateDao._fallbackVersion` | En Windows no hay canal `versionInfo` → leerla con `package_info_plus` |
| Foto de perfil | `image_picker` | En Windows usa selector de archivos (`file_selector`), revisar que funcione |
| Diseño | Todas las vistas | Pensado para teléfono → primero ventana tipo teléfono, luego diseño de escritorio (fase 3) |

---

## 3. Fases

### Fase 0: preparar el proyecto (en Linux)
- [ ] `flutter create --platforms=linux,windows .` (genera `linux/` y `windows/` sin tocar `lib/`).
- [ ] Configurar nombre, ícono (`windows/runner/resources/app_icon.ico`) y título de ventana "Apolo Music".
- [ ] Revisar `pubspec.yaml`: agregar `just_audio_media_kit`, `media_kit_libs_windows_audio`, `media_kit_libs_linux`, `package_info_plus`, `window_manager`.
- [ ] Que `flutter run -d linux` abra la app sin errores (aunque falte el audio).

### Fase 1: que funcione lo básico (cliente independiente)
- [ ] **Audio**: llamar a `JustAudioMediaKit.ensureInitialized()` en `main.dart` en escritorio; reproducir en línea y archivos descargados.
- [ ] **Saltar lo que solo es de Android**: `AudioService.init` (o sustituir el handler en escritorio), canal de volumen, widget, auto-actualizador de Android, aviso de permiso de instalación.
- [ ] **Rutas**: carpeta de música y respaldo para Windows/Linux en `download_dao.dart` y `backup_dao.dart`.
- [ ] **Versión**: `package_info_plus` en `UpdateDao.loadInstalledVersion()` para que Ajustes muestre la versión real en todas las plataformas.
- [ ] **Teclado**: espacio = reproducir/pausar; flechas = adelantar/atrasar; teclas multimedia.
- [ ] **Controles del sistema (Windows)**: `smtc_windows` para mostrar portada, título y botones en el panel de volumen de Windows.
- [ ] Probar: buscar, reproducir, cola, letras, descargar, perfiles, respaldo.

### Fase 2: compilar el `.exe` en GitHub Actions
- [ ] Job `build-windows` en `.github/workflows/` con `windows-latest`: `flutter build windows --release`.
- [ ] Empaquetar con **Inno Setup** → `apolo-music-setup-vX.Y.Z.exe`, instalando en `%LOCALAPPDATA%\Programs\Apolo Music` (no pide administrador).
- [ ] Subir el instalador como archivo del workflow (y luego al release).
- [ ] Probar en Windows real o en máquina virtual.

### Fase 3: diseño de escritorio
- [ ] Ventana con tamaño mínimo (~420×720) usando `window_manager`; recordar tamaño y posición.
- [ ] Cuando la ventana sea ancha: barra lateral (Inicio / Biblioteca / Buscar) en lugar de la barra de abajo, y reproductor fijo abajo a lo ancho, como Apple Music de escritorio.
- [ ] Clic derecho = el mismo menú que mantener presionado en el teléfono.

### Fase 4: auto-actualización en Windows
- [ ] `apolo_latest.php?platform=windows` devuelve versión, `version_code`, URL del instalador y SHA-256.
- [ ] La app descarga el instalador, verifica el SHA-256 y, cuando no hay música sonando, lo ejecuta en modo silencioso (`/VERYSILENT`) y se cierra.
- [ ] Panel de administración: sección para subir el `.exe` igual que el APK.

### Fase 5: publicación
- [ ] Release con APK + instalador `.exe`.
- [ ] **Firma de código (recomendado)**: sin un certificado de firma de código, Windows SmartScreen mostrará "Windows protegió su PC" y el usuario tendrá que dar clic en "Más información → Ejecutar de todas formas". Opciones: certificado OV/EV, o Azure Trusted Signing (más barato). Se puede lanzar sin firma y agregarla después.

---

## 4. Riesgos conocidos

- **Obtener el audio en escritorio**: YouTube puede tratar distinto las peticiones desde una PC. Si los clientes actuales fallan, el respaldo en escritorio sería `yt-dlp` (ver `docs/BACKEND_DOCUMENTATION.md`, sección 2.3).
- **Tamaño**: media_kit agrega ~25–30 MB al instalador.
- **SmartScreen** sin firma de código (ver fase 5).
- **Dos plataformas que mantener**: cada release debe compilar Android y Windows; conviene que el workflow pruebe ambos.

---

## 5. Orden recomendado y estimación aproximada

| Fase | Trabajo | Dónde |
|---|---|---|
| 0 | Medio día | Linux |
| 1 | 2–4 días | Linux + prueba en Windows |
| 2 | 1 día | GitHub Actions |
| 3 | 2–3 días | Linux |
| 4 | 1–2 días | Linux + servidor + Windows |
| 5 | Depende del certificado | — |

Con las fases 0–2 listas ya existe un `.exe` funcional e independiente.

---

## 6. Después: vincular dispositivos ("Continuar en este dispositivo")

Solo cuando Windows ya funcione. Lo decidido:
- Se sincroniza **el ID de la canción** (ID de YouTube), la posición, la cola y si está sonando. La PC toma ese ID y lo reproduce en línea; no se suben archivos.
- **Sin control remoto en vivo** por ahora: es entregar la reproducción de un dispositivo a otro, no manejarlo a distancia.
- Funciona con el servidor PHP actual: el dispositivo que suena manda su estado al cambiar de canción, al pausar o al adelantar, y cada ~30 s; la PC lo pide al abrirse y cada ~5 s mientras está abierta.
- **Vinculación con código/QR** (sin correo ni contraseña): la PC muestra un QR y un código de 6 dígitos que vence en 5 minutos; el teléfono lo escanea o lo escribe; el servidor crea un grupo y entrega a cada dispositivo una llave secreta propia. En Ajustes se ven los dispositivos vinculados y se pueden desvincular.
- En el servidor: tablas `sync_groups`, `sync_devices`, `sync_link_codes`, `sync_state` y los endpoints `sync_link_create`, `sync_link_claim`, `sync_state_push`, `sync_state_pull`, `sync_takeover`, `sync_unlink`.
- Pendiente de decidir: ¿se sincroniza por perfil local o por grupo completo?

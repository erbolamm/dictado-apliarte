# Dictado ApliArte para Windows x64

Ejecuta `dist/DictadoApliArte.exe`. Para dictar usa **Whisper local (`whisper-cli.exe`)** con descarga automática verificada por SHA-256 o el reconocedor de voz de escritorio de Windows como respaldo, y una voz SAPI para leer el portapapeles en voz alta.

## Características en Windows (paridad macOS / Linux)

- **Pastilla flotante compacta sin robo de foco**: indicador de estado (verde listo, rojo grabando, naranja transcribiendo, turquesa leyendo, amarillo en pausa), micrófono, altavoz, selector rápido de velocidad (`1` / `2` / `3`) y botón de ajustes. Arrastra el fondo para reposicionarla.
- **Atajos configurables**:
  - `2× Ctrl derecho` (predeterminado), `2× Ctrl izquierdo`, `2× Alt` o `Mantener Ctrl + Espacio`.
  - **3 toques rápidos** en los modos de doble toque leen el portapapeles por párrafos y cancelan cualquier dictado activo.
  - **Escape** cancela un dictado en curso.
- **Bocadillo flotante de lectura sin foco**: muestra el párrafo completo en curso, estado (`Leyendo` / `En pausa`), indicador `1/N`, controles por párrafo (`⏮`, `Ⅱ`/`▶`, `⏭`, `■`) y botones `A−` / `A+` (13–28 pt) persistidos en `%LOCALAPPDATA%\DictadoApliArte.font`.
- **Icono dinámico en la bandeja del sistema**: refleja el estado en vivo y ofrece el menú completo (mostrar/ocultar pastilla, dictar, leer portapapeles, velocidad `1/2/3`, voz de lectura, modo de activación, idioma `es-ES`/`en-US`, submenú de modelos Whisper con recomendación por hardware, sonidos de dictado, abrir al iniciar sesión en `HKCU\...\Run`, ajustes y salir).
- **Descargador local de modelos Whisper con progreso real y SHA-256**:
  - Catálogo multilingüe (`tiny`, `base`, `small`, `medium`, `large-v3-turbo`) con recomendación automática según RAM, núcleos y espacio libre en disco.
  - Descarga en streaming HTTPS desde Hugging Face bajo petición explícita en Ajustes o bandeja (nunca automática por un gesto accidental), con barra de progreso, porcentaje, tiempo límite por inactividad de red, cancelación limpia, limpieza de temporales `.partial` y verificación fail-closed de tamaño exacto y suma SHA-256 tanto al descargar como antes de usar cualquier modelo de catálogo en `%LOCALAPPDATA%\DictadoApliArte\Models`.
  - Si `whisper-cli.exe` falla al inicializar GPU en una sesión concreta, reintenta automáticamente en CPU (`-ng`).
  - Admite sobreescritura por variables de entorno `DICTADO_WHISPER_CLI` y `DICTADO_WHISPER_MODEL`.
- **Sonidos de dictado y apertura al iniciar sesión**: avisos sonoros nativos no bloqueantes activados por defecto y registro por usuario sin privilegios de administrador.
- **Aviso opcional a `asistente-windows` (solo ventanas normales de escritorio)**:
  - Desactivado por defecto. Solo se habilita tras activar expresamente el opt-in en Ajustes, apuntando únicamente a URLs loopback (`http://127.0.0.1:8791/api/chat?agent=asistente-windows`, `localhost` o `[::1]`, sin redirecciones ni credenciales; con el opt-in activo, `DICTADO_ALERT_URL` puede sobrescribir la URL local).
  - Ofrece botón opcional en la pastilla, acción en la bandeja y atajo opcional `Ctrl + Alt + A` para avisar de diálogos normales del escritorio.
  - **Sin bypass de UAC**: jamás interactúa ni intenta eludir el Escritorio Seguro de UAC, y nunca envía audio ni texto dictado.

## Compilación y pruebas desde `windows/`

```powershell
dotnet test Tests -c Release
dotnet publish App -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=None -o dist
Start-Process .\dist\DictadoApliArte.exe -ArgumentList '--self-test' -Wait -PassThru
```

La autoprueba (`--self-test`) usa archivos temporales aislados, silencia la voz y verifica que la pastilla y el bocadillo no roben el foco, actualicen estado/progreso (`1/2` → `2/2`), redimensionen con `A−`/`A+`, ciclen velocidad `1/2/3` y se oculten al detener. Devuelve `0` si pasa, `1` si falla y `2` si ya hay otra autoprueba en curso.

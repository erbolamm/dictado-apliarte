# Dictado ApliArte para macOS

![License: MIT](https://img.shields.io/badge/License-MIT-10b981.svg)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-0f172a.svg)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-ARM64-0284c7.svg)

Dictado local por voz y lectura en voz alta del portapapeles en macOS, con una pastilla flotante compacta que nunca roba el foco al editor y un icono persistente en la barra de menú superior.

Aplicación gratuita de **ApliArte**: **dictado y transcripción 100 % locales y cero telemetría**. Todo el audio y el texto se procesan íntegramente en tu Mac; la única conexión externa opcional ocurre si eliges descargar manualmente un modelo Whisper desde Hugging Face.

## Características principales

- **Dictado local con Whisper (`whisper.cpp`)**: transcripción sin conexión en español e inglés, pegando directamente en la aplicación activa sin alterar el foco.
- **Recuperación automática de audio y Bluetooth**: crea un motor `AVAudioEngine` limpio por sesión, se recupera automáticamente ante cambios de dispositivo o perfil Bluetooth (A2DP ↔ HFP) y reintenta fallos transitorios de CoreAudio sin bloquear la interfaz.
- **Pastilla flotante compacta sin foco**: muestra únicamente `[indicador] [micrófono] [altavoz] [velocidad 1/2/3] [ajustes]` en reposo y se expande con visualizador de onda al dictar.
- **Icono persistente en la barra de menú superior**: siempre visible mientras la aplicación está en ejecución (incluso si ocultas la pastilla flotante), reflejando el estado en vivo (`micrófono`, `onda`, `transcribiendo`, `altavoz`) con acceso completo a todos los ajustes y a **Mostrar/Ocultar pastilla flotante**.
- **Lectura del portapapeles bajo demanda**: botón de altavoz que lee el texto plano del portapapeles en español usando `AVSpeechSynthesizer`, **sin leer nunca automáticamente al copiar** y **sin modificar ni borrar el portapapeles**. Se detiene al instante si vuelves a pulsarlo o si inicias un dictado.
  - **3 velocidades naturales (`1`, `2`, `3`)**: selector compacto junto al altavoz que cicla `1 → 2 → 3 → 1` y guarda tu preferencia.
  - **Selector de voz en español**: submenú **Voz de lectura (español)** con opción **Automática** y todas las voces en español instaladas en macOS.
- **Sonidos de dictado**: avisos sonoros nativos (`Tink` al iniciar escucha, `Pop` al detener o cancelar) seguros con auriculares Bluetooth y configurables desde **Sonidos de dictado** en Ajustes (activados por defecto).
- **Abrir al iniciar sesión**: registro nativo en macOS mediante `SMAppService`.

## Instalación

### Requisitos previos

- **macOS 13 o posterior**. El binario precompilado de **GitHub Releases** está compilado nativamente para **Apple Silicon (ARM64: M1/M2/M3/M4)**. En **Mac Intel** puedes compilarlo localmente en un solo comando con `bash scripts/package_release.sh`.
- **`whisper-cli`** instalado localmente con Homebrew para la transcripción offline:

```bash
brew install whisper.cpp
```

### Opción 1: Descarga directa (GitHub Releases · Apple Silicon ARM64)

1. Descarga `DictadoApliArte-macOS.zip` (y opcionalmente `DictadoApliArte-macOS.zip.sha256` para comprobar su integridad) desde la sección **Releases** del repositorio (`https://github.com/erbolamm/dictado-apliarte/releases/latest`).
2. Descomprime el archivo y arrastra **DictadoApliArte.app** a `/Applications`.
3. **Primera apertura (Gatekeeper en macOS Sequoia 15+ y posteriores)**: la versión gratuita publicada en GitHub usa firma ad-hoc sin notarización comercial de Apple.
   - Intenta abrir `DictadoApliArte.app`, cierra el aviso de macOS, abre **Ajustes del Sistema → Privacidad y seguridad** y pulsa **Abrir igualmente**.
   - Como alternativa rápida desde Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/DictadoApliArte.app
     ```
4. Concede los permisos de **Micrófono** y **Accesibilidad** en Ajustes del Sistema cuando macOS los solicite.

### Opción 2: Compilar desde el código fuente (Apple Silicon e Intel)

Requiere Swift 5.9 o posterior (Xcode o Command Line Tools). Desde la raíz del repositorio, cierra cualquier copia abierta y ejecuta:

```bash
bash scripts/package_release.sh
open -a DictadoApliArte
```

Si cambia el identificador de la aplicación o se usa firma ad-hoc, puede ser necesario volver a conceder permisos en Ajustes del Sistema después de reinstalar.

## Uso básico

### Elegir modelo y dictar

1. Abre **Ajustes → Modelo Whisper** (desde el icono de la barra superior o el engranaje de la pastilla). Puedes elegir un archivo GGML multilingüe `.bin` ya descargado o descargar el modelo recomendado según la memoria y núcleos de tu Mac. No se descargan modelos automáticamente.
2. En cualquier editor o aplicación, pulsa **Comando dos veces** (atajo predeterminado) y habla. Pulsa una tecla para transcribir o **Escape** para cancelar. Usa **Mayúsculas** si no quieres escribir un carácter al detener. Puedes cambiar el atajo desde **Ajustes → MODO DE ACTIVACIÓN**, incluido el modo de mantener **Control + Espacio** o grabar un atajo personalizado.
3. Si la latencia resulta alta, prueba un modelo menor (`tiny` o `base`).

Los modelos descargados se verifican por tamaño y suma SHA-256 antes de guardarse en `~/Library/Application Support/DictadoApliArte/Models`. También puedes sobrescribir rutas mediante las variables de entorno `DICTADO_WHISPER_MODEL` y `DICTADO_WHISPER_CLI`.

### Leer el portapapeles en voz alta

1. Copia cualquier texto plano al portapapeles.
2. Pulsa el botón de **altavoz** en la pastilla (o **Leer portapapeles** en el icono de la barra superior) para escucharlo en español.
3. Pulsa el botón **`1` / `2` / `3`** para alternar entre velocidad normal, rápida y muy rápida, o elige tu voz preferida en **Ajustes → Voz de lectura (español)**.

### Abrir al iniciar sesión

Marca **Ajustes → Abrir al iniciar sesión** para que macOS abra Dictado ApliArte automáticamente al entrar en tu cuenta. Si macOS solicita aprobación, actívala en **Ajustes del Sistema → General → Ítems de inicio**.

## Garantía de privacidad

- **100 % local**: el audio grabado se guarda únicamente en un directorio temporal privado (`0700`), se transcribe en tu equipo con `whisper-cli` y se elimina al terminar.
- **Cero telemetría y dictado sin servidores remotos**: la aplicación no envía analíticas, audio ni texto a ningún servidor externo. La única petición de red externa opcional se realiza únicamente cuando el usuario elige descargar un modelo Whisper GGML desde Hugging Face.
- **Portapapeles respetado**: la lectura en voz alta solo accede en modo lectura bajo demanda y nunca altera tu portapapeles; al dictar, el portapapeles previo se restaura tras pegar.
- **Avisos de permisos opcionales (desactivados de fábrica)**: **Ajustes → Enviar avisos de permisos a webhook local** está desactivado y sin URL por defecto. Si configuras explícitamente un destino local en **Configurar URL del webhook local…**, solo se aceptan direcciones loopback (`localhost`, `127.0.0.1` o `[::1]`) sin credenciales ni redirecciones; el aviso nunca incluye audio ni dictados ni interactúa con diálogos del sistema.

## Web y privacidad

- Página de presentación y descarga (lista para GitHub Pages): [docs/index.html](docs/index.html)
- Política de privacidad: [docs/privacidad.html](docs/privacidad.html)

## Desarrollo

```bash
swift build
swift test
```

Para empaquetar sin instalar en `/Applications` (por ejemplo en CI):

```bash
CI=true DICTADO_OUTPUT_DIR="$PWD/dist/app" bash scripts/package_release.sh
```

Licencia MIT. Consulta [LICENSE](LICENSE).

# 🎙️ Dictado ApliArte para macOS y Windows x64

> **Dictado local por voz y lectura en voz alta del portapapeles en macOS (Whisper `whisper.cpp`) y Windows x64 (WPF + reconocimiento nativo y voz SAPI), con pastilla y bocadillo flotantes que nunca roban el foco al editor.**

[![Web en Vivo](https://img.shields.io/badge/🌐_Web_en_Vivo-erbolamm.github.io-005fa9.svg)](https://erbolamm.github.io/dictado-apliarte/)
[![Descarga macOS](https://img.shields.io/badge/⬇️_Descarga_macOS-GitHub_Releases-00467b.svg)](https://github.com/erbolamm/dictado-apliarte/releases/latest)
[![Descarga Windows x64](https://img.shields.io/badge/⬇️_Descarga_Windows_x64-v1.2.0-0078d4.svg)](https://github.com/erbolamm/dictado-apliarte/releases/download/v1.2.0/DictadoApliArte-Windows-x64.zip)
[![ia.apliarte.com](https://img.shields.io/badge/🎓_ia.apliarte.com-Cursos_&_Noticias_Gratis-10b981.svg)](https://ia.apliarte.com)
[![License: MIT](https://img.shields.io/badge/License-MIT-005fa9.svg)](https://opensource.org/licenses/MIT)
[![GitHub Stars](https://img.shields.io/github/stars/erbolamm/dictado-apliarte?style=social)](https://github.com/erbolamm/dictado-apliarte)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-303030.svg)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-ARM64-5ecef5.svg)
![Windows x64](https://img.shields.io/badge/Windows-10%2F11%20x64-0078d4.svg)

Aplicación gratuita de **ApliArte**: **dictado y transcripción 100 % locales y cero telemetría**. Todo el audio y el texto se procesan íntegramente en tu equipo (macOS o Windows x64); la única conexión externa opcional ocurre en macOS si eliges descargar manualmente un modelo Whisper desde Hugging Face.

---

## 🌐 Enlaces Oficiales del Ecosistema

- 🚀 **Web Oficial en Vivo**: [https://erbolamm.github.io/dictado-apliarte/](https://erbolamm.github.io/dictado-apliarte/)
- ⬇️ **Descarga directa macOS (Apple Silicon ARM64)**: [https://github.com/erbolamm/dictado-apliarte/releases/latest](https://github.com/erbolamm/dictado-apliarte/releases/latest)
- ⬇️ **Descarga directa Windows x64 (v1.2.0)**: [https://github.com/erbolamm/dictado-apliarte/releases/download/v1.2.0/DictadoApliArte-Windows-x64.zip](https://github.com/erbolamm/dictado-apliarte/releases/download/v1.2.0/DictadoApliArte-Windows-x64.zip)
- 🔒 **Política de Privacidad**: [https://erbolamm.github.io/dictado-apliarte/privacidad.html](https://erbolamm.github.io/dictado-apliarte/privacidad.html)
- 🏢 **Oficina ApliArte**: [https://erbolamm.github.io/oficina-apliarte/](https://erbolamm.github.io/oficina-apliarte/)
- 🤖 **Fábrica de Agentes**: [https://erbolamm.github.io/FabricaDeAgentesApliarte/](https://erbolamm.github.io/FabricaDeAgentesApliarte/)
- 🎓 **Noticias y Formación en IA Gratuita**: [https://ia.apliarte.com](https://ia.apliarte.com)
- 🌌 **Portal Central ApliArte**: [https://apliarte.com](https://apliarte.com)

---

## Características principales

- **Dictado local con Whisper (`whisper.cpp`)**: transcripción sin conexión en español e inglés, pegando directamente en la aplicación activa sin alterar el foco.
- **Recuperación automática de audio y Bluetooth**: crea un motor `AVAudioEngine` limpio por sesión, se recupera automáticamente ante cambios de dispositivo o perfil Bluetooth (A2DP ↔ HFP) y reintenta fallos transitorios de CoreAudio sin bloquear la interfaz.
- **Pastilla flotante compacta sin foco**: muestra únicamente `[indicador] [micrófono] [altavoz] [velocidad 1/2/3] [ajustes]` en reposo, se expande con visualizador de onda al dictar y se expande con controles de reproducción por párrafos al leer el portapapeles (contrayéndose automáticamente al terminar o detener).
- **Icono persistente en la barra de menú superior**: siempre visible mientras la aplicación está en ejecución (incluso si ocultas la pastilla flotante), reflejando el estado en vivo (`micrófono`, `onda`, `transcribiendo`, `altavoz`) con acceso completo a todos los ajustes y a **Mostrar/Ocultar pastilla flotante**.
- **Lectura del portapapeles por párrafos bajo demanda**: divide automáticamente el texto plano del portapapeles en párrafos y los lee en español con `AVSpeechSynthesizer`, **sin leer nunca automáticamente al copiar** y **sin modificar ni borrar el portapapeles**.
  - **4 controles claros en la pastilla expandida**: **Párrafo anterior**, **Pausar / Reanudar**, **Párrafo siguiente** y **Detener**, manteniendo el selector de velocidad y colapsando la pastilla al terminar o detener.
  - **Bocadillo flotante de lectura sin foco**: muestra el párrafo completo que se está leyendo junto a la pastilla sin robar el foco al editor, con indicador de progreso (`1/N`), estado en vivo (`Leyendo` / `En pausa`), cierre automático al terminar o detener y controles compactos **`A-` / `A+`** para ajustar el tamaño de fuente (13–28 pt) persistido entre sesiones.
  - **Atajo de triple toque sin latencia**: en los atajos de doble toque (`2× ⌘ Cmd`, `2× Ctrl Izq`, `2× ⌥ Opt`), 2 toques inician el dictado al instante y **3 toques rápidos del mismo modificador** lanzan la lectura del portapapeles.
  - **3 velocidades naturales (`1`, `2`, `3`)**: selector compacto junto a los controles que cicla `1 → 2 → 3 → 1` y guarda tu preferencia.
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

## Instalación en Windows x64

### Descarga directa (Windows 10 / 11 x64)

1. Descarga el paquete autocontenido (incluye .NET 9, no necesita instalar runtime adicional):
   - **[DictadoApliArte-Windows-x64.zip (v1.2.0)](https://github.com/erbolamm/dictado-apliarte/releases/download/v1.2.0/DictadoApliArte-Windows-x64.zip)** (57,033,136 bytes)
   - SHA-256: `01cb78b7662ef895e58e068bcfa2647dadf77e3e544d6b457aea6cacd7673b99`
   - Verificación opcional en PowerShell:
     ```powershell
     Get-FileHash DictadoApliArte-Windows-x64.zip -Algorithm SHA256
     ```
2. Descomprime el archivo y ejecuta `DictadoApliArte.exe`. Si SmartScreen muestra un aviso, pulsa **Más información → Ejecutar de todas formas**.
3. **Requisitos locales de Windows**: requiere el **reconocimiento de voz de escritorio de Windows en español** (preferencia `es-ES`) para dictar y una **voz SAPI** instalada para leer el portapapeles.

### Uso rápido en Windows x64

- **Dictar**: pulsa y suelta **Ctrl derecho dos veces** (`Ctrl derecho ×2`) para iniciar o terminar el dictado. Al finalizar se pega con `Ctrl+V` en la ventana activa y se restaura el portapapeles tras 700 ms si no cambió.
- **Leer portapapeles**: pulsa **Ctrl derecho tres veces** (`Ctrl derecho ×3`) para leer el portapapeles por párrafos con la pastilla flotante sin foco (`⏮`, `Ⅱ`/`▶`, `⏭`, `■`) y el **bocadillo flotante de lectura** con controles **`A−` / `A+`** (tamaño guardado en `%LOCALAPPDATA%\DictadoApliArte.font`).
- **Salir**: pulsa **`×`** en la pastilla flotante.
- **Compilación desde código fuente y pruebas**: consulta [`windows/README.md`](windows/README.md).

## Uso básico (macOS)

### Elegir modelo y dictar

1. Abre **Ajustes → Modelo Whisper** (desde el icono de la barra superior o el engranaje de la pastilla). Puedes elegir un archivo GGML multilingüe `.bin` ya descargado o descargar el modelo recomendado según la memoria y núcleos de tu Mac. No se descargan modelos automáticamente.
2. En cualquier editor o aplicación, pulsa **Comando dos veces** (atajo predeterminado) y habla. Pulsa una tecla para transcribir o **Escape** para cancelar. Usa **Mayúsculas** si no quieres escribir un carácter al detener. Puedes cambiar el atajo desde **Ajustes → MODO DE ACTIVACIÓN**, incluido el modo de mantener **Control + Espacio** o grabar un atajo personalizado.
3. Si la latencia resulta alta, prueba un modelo menor (`tiny` o `base`).

Los modelos descargados se verifican por tamaño y suma SHA-256 antes de guardarse en `~/Library/Application Support/DictadoApliArte/Models`. También puedes sobrescribir rutas mediante las variables de entorno `DICTADO_WHISPER_MODEL` y `DICTADO_WHISPER_CLI`.

### Leer el portapapeles en voz alta

1. Copia cualquier texto plano al portapapeles (incluso varios párrafos).
2. Pulsa el botón de **altavoz** en la pastilla, elige **Leer portapapeles** en la barra superior o pulsa **3 veces seguidas la tecla modificadora activa** (`3× Comando`, `3× Control izquierdo` o `3× Opción`) sin añadir latencia al dictado normal de 2 toques.
3. Mientras lee, la pastilla se expande mostrando **Párrafo anterior**, **Pausar / Reanudar**, **Párrafo siguiente** y **Detener**, además del botón **`1` / `2` / `3`** para alternar entre velocidad normal, rápida y muy rápida. Al mismo tiempo se abre un **bocadillo flotante de lectura** (sin robar el foco al editor) con el párrafo completo en curso, el indicador `1/N` y botones **`A-` / `A+`** para ajustar el tamaño de letra y recordarlo entre sesiones. Al terminar el último párrafo o pulsar **Detener**, el bocadillo se cierra automáticamente y la pastilla vuelve a su tamaño compacto.
4. Puedes elegir tu voz preferida en **Ajustes → Voz de lectura (español)**.

### Abrir al iniciar sesión

Marca **Ajustes → Abrir al iniciar sesión** para que macOS abra Dictado ApliArte automáticamente al entrar en tu cuenta. Si macOS solicita aprobación, actívala en **Ajustes del Sistema → General → Ítems de inicio**.

## Garantía de privacidad

- **100 % local**: el audio grabado se guarda únicamente en un directorio temporal privado (`0700`), se transcribe en tu equipo con `whisper-cli` y se elimina al terminar.
- **Cero telemetría y dictado sin servidores remotos**: la aplicación no envía analíticas, audio ni texto a ningún servidor externo. La única petición de red externa opcional se realiza únicamente cuando el usuario elige descargar un modelo Whisper GGML desde Hugging Face.
- **Portapapeles respetado**: la lectura en voz alta solo accede en modo lectura bajo demanda y nunca altera tu portapapeles; al dictar, el portapapeles previo se restaura tras pegar.
- **Avisos de permisos opcionales (desactivados de fábrica)**: **Ajustes → Enviar avisos de permisos a webhook local** está desactivado y sin URL por defecto. Si configuras explícitamente un destino local en **Configurar URL del webhook local…**, solo se aceptan direcciones loopback (`localhost`, `127.0.0.1` o `[::1]`) sin credenciales ni redirecciones; el aviso nunca incluye audio ni dictados ni interactúa con diálogos del sistema.

## Web y privacidad

- Página oficial y descarga: [https://erbolamm.github.io/dictado-apliarte/](https://erbolamm.github.io/dictado-apliarte/)
- Política de privacidad: [https://erbolamm.github.io/dictado-apliarte/privacidad.html](https://erbolamm.github.io/dictado-apliarte/privacidad.html)

## Desarrollo

```bash
swift build
swift test
```

Para empaquetar sin instalar en `/Applications` (por ejemplo en CI):

```bash
CI=true DICTADO_OUTPUT_DIR="$PWD/dist/app" bash scripts/package_release.sh
```

---

## 🤝 Cómo Contribuir y Compartir

1. ⭐ **Dale una estrella al repositorio** en [github.com/erbolamm/dictado-apliarte](https://github.com/erbolamm/dictado-apliarte) para ayudar a que más personas descubran el proyecto.
2. 📣 **Comparte el enlace** [https://erbolamm.github.io/dictado-apliarte/](https://erbolamm.github.io/dictado-apliarte/) con quien busque dictado privado y offline en macOS.
3. 🛠️ **Abre un Issue o Pull Request** si encuentras un fallo, propones una mejora o quieres aportar código y pruebas (`swift test`).

---

## 👤 Autor

**F. Javier Mateo Márquez**
- 🐙 GitHub: [@erbolamm](https://github.com/erbolamm)
- 🐦 X / Twitter: [@erbolamm](https://x.com/erbolamm)
- 🌐 Web: [apliarte.com](https://apliarte.com) · [ia.apliarte.com](https://ia.apliarte.com)
- 🟣 Twitch (En Vivo): [@apliarte](https://www.twitch.tv/apliarte) *(Directos de programación e IA)*
- 🟢 Kick: [@apliarte](https://kick.com/apliarte)
- ▶️ YouTube: [@erbolammapliarte](https://www.youtube.com/@erbolammapliarte)
- ✉️ Contacto / Sugerencias: `erbolamm@gmail.com`

---

## ☕ Formas de Apoyo y Mecenazgo

El proyecto es y será 100 % gratuito y de código abierto. Si te resulta útil en tu día a día y quieres apoyar su mantenimiento y nuevas herramientas abiertas:

- ☕ **Ko-fi (Café o donación rápida)**: [ko-fi.com/C0C11TWR1K](https://ko-fi.com/C0C11TWR1K)
- 💳 **PayPal**: [paypal.me/erbolamm](https://paypal.me/erbolamm)
- 🐙 **GitHub Sponsors**: [github.com/sponsors/erbolamm](https://github.com/sponsors/erbolamm)
- 🟣 **Twitch Tips**: [streamelements.com/apliarte/tip](https://streamelements.com/apliarte/tip)

---

<details>
<summary>🌐 <strong>Multilingual Note / Nota Multilingüe / Note Multilingue / Mehrsprachiger Hinweis</strong></summary>

### English
Dictado ApliArte is a free, open-source macOS & Windows x64 app for 100% local voice dictation (powered by `whisper.cpp` on macOS and native desktop speech recognition on Windows, with a non-activating floating pill and reading bubble that never steal editor focus) and on-demand Spanish clipboard reading, with zero telemetry. MIT licensed. Official site: https://erbolamm.github.io/dictado-apliarte/

### Español
Dictado ApliArte es una aplicación gratuita y de código abierto para macOS y Windows x64 de dictado local por voz (`whisper.cpp` en macOS y reconocimiento nativo en Windows, con pastilla y bocadillo flotantes que nunca roban el foco al editor) y lectura bajo demanda del portapapeles en español, con cero telemetría. Bajo licencia MIT. Web oficial: https://erbolamm.github.io/dictado-apliarte/

### Français
Dictado ApliArte est une application macOS et Windows x64 gratuite et open-source de dictée vocale 100 % locale (`whisper.cpp` sur macOS et reconnaissance vocale native sur Windows, avec pastille et bulle flottantes qui ne volent jamais le focus de l'éditeur) et lecture à la demande du presse-papiers en espagnol, sans aucune télémétrie. Sous licence MIT. Site officiel : https://erbolamm.github.io/dictado-apliarte/

### Deutsch
Dictado ApliArte ist eine kostenlose Open-Source-App für macOS und Windows x64 für 100 % lokale Sprachdiktate (`whisper.cpp` unter macOS und native Spracherkennung unter Windows, mit schwebendem Bedienfeld und Leseblase, die niemals den Fokus des Editors stehlen) und spanisches Vorlesen der Zwischenablage auf Abruf, ganz ohne Telemetrie. Unter MIT-Lizenz. Offizielle Website: https://erbolamm.github.io/dictado-apliarte/

</details>

---

## 📄 Licencia

Este proyecto está bajo la Licencia [MIT](LICENSE) © 2026 F. Javier Mateo Márquez (ApliArte).

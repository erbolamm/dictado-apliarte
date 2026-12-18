# Dictado ApliArte para Linux

Cliente GTK 3 para Ubuntu/Debian. El núcleo y las pruebas solo usan la biblioteca estándar de Python 3.9 o posterior. No necesita pip. Ejecuta desde la raíz en una sesión gráfica, sin sudo:

```bash
./linux/install.sh
~/.local/bin/dictado-apliarte
```

El instalador indica los paquetes que faltan; no instala paquetes del sistema ni descarga modelos. Copia el cliente a `~/.local/share/dictado-apliarte/` y crea el lanzador en `~/.local/share/applications/`. Repite la instalación tras actualizar el código.

## Voz local

- Dictado: instala `whisper-cli` de whisper.cpp en el PATH y coloca un modelo multilingüe en `~/.local/share/dictado-apliarte/ggml-base.bin` o define `DICTADO_MODEL` con su ruta absoluta. Se graba con `arecord` (mono, 16 kHz) hasta el segundo doble toque. El audio temporal y la transcripción se eliminan al terminar o cancelar normalmente.
- Lectura: por defecto `espeak-ng` en español. Para Piper TTS define `DICTADO_TTS=piper` y `DICTADO_PIPER_MODEL` con la ruta absoluta a una voz española .onnx con su .json. Ambos reproducen con `aplay`.
- Alternativa: `DICTADO_TTS=spd-say` con Speech Dispatcher. El texto se pasa como argumento visible en la lista de procesos. La pausa cancela y reanuda desde el principio del párrafo; la cancelación global de Dispatcher puede interrumpir otros lectores. Para evitarlo usa el motor predeterminado.
- Define las variables en el entorno de la sesión gráfica antes de abrir la aplicación o inicia el primer proceso desde la terminal con las variables exportadas. Cierra con × antes de cambiar de motor.

## Uso y límites

En X11 pulsa y suelta Ctrl derecho dos veces para iniciar o terminar el dictado. Máximo 400 ms por toque y entre liberaciones; el doble espera 400 ms para descartar un tercero. Tres toques cancelan el dictado y leen inmediatamente el portapapeles. X11 muestrea el teclado sin bloquearlo; evita combinar el gesto con otras teclas. Si cambia la ventana activa, el texto queda copiado. Tras solicitar Ctrl+V se intenta restaurar el texto previo a los 700 ms si no cambió. No se conservan formatos enriquecidos.

En Wayland asigna en los ajustes de atajos del escritorio una tecla libre, por ejemplo F8, al comando **con ruta absoluta** `/home/USUARIO/.local/bin/dictado-apliarte --tap`. Pulsa dos o tres veces sin mantenerla. Abre primero la aplicación; los comandos llegan a la misma instancia por el bus de sesión. También puedes asignar `--dictate`, `--read` y `--stop` directamente o usar la pastilla. No se capturan teclas globalmente en Wayland. Mantén el foco en el destino: no se comprueba la ventana activa. Si el compositor no admite el teclado virtual de wtype, pega manualmente. El envío de Ctrl+V no confirma que la aplicación lo haya aceptado. Para terminales con otros atajos puede ser necesario pegar manualmente.

La pastilla solicita no tomar el foco y permanecer encima. En Wayland se usa `gir1.2-gtklayershell-0.1` si está disponible y es compatible; de lo contrario el compositor decide la posición, el foco y la superposición.

Cada línea no vacía es un párrafo. Usa anterior, pausa/continuar, siguiente y detener. La burbuja permite desplazarse por el texto completo y guarda A−/A+ (13–28 pt, inicialmente 15) en `~/.config/dictado-apliarte/settings.json`. Se oculta al detener o finalizar.

Avisos desactivados por defecto. `DICTADO_ALERT_URL` permite POST JSON de errores de micrófono por HTTP(S) solo a 127.0.0.1, localhost (fijado a 127.0.0.1) o [::1], sin proxy, redirecciones, audio ni texto. Para HTTPS el certificado debe validar la IP.

## Verificación

```bash
python3 -m unittest discover -s linux/tests -v
bash -n linux/install.sh
```

Pendiente en el portátil: comprobar el foco en un editor al pulsar los controles, dictar y pegar en ambas sesiones, cambiar de ventana antes de terminar, cancelar con tres toques, probar un párrafo largo, pausa y navegación, persistencia al reiniciar, cierre automático y micrófono denegado.

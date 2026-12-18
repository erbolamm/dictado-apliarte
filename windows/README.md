# Dictado ApliArte para Windows x64

Ejecuta `dist/DictadoApliArte.exe`. Para dictar usa Whisper local o el reconocedor de voz de escritorio de Windows en español y una voz SAPI para leer. Se prefiere es-ES y, para lectura, se usa la voz predeterminada si falta una española.

- Pulsa y suelta Ctrl derecho dos veces para iniciar o terminar el dictado. El intervalo máximo entre toques es de 400 ms. El doble toque espera ese intervalo por si llega un tercero.
- Mantén activa la ventana de destino. Al terminar se simula Ctrl+V y se intenta restaurar el portapapeles tras 700 ms si no ha cambiado. Los formatos personalizados pueden perderse. Si cambias de ventana, el resultado queda copiado.
- Tres toques leen el portapapeles desde la primera línea no vacía y cancelan cualquier dictado activo. Usa los controles para cambiar de párrafo, pausar, continuar o detener. A− y A+ guardan el tamaño en `%LOCALAPPDATA%\DictadoApliArte.font`.
- Arrastra el fondo de la pastilla para moverla. Usa el micrófono para iniciar o terminar el dictado y el altavoz para leer. Desde la bandeja puedes ocultar la pastilla o salir.
- En Ajustes elige la voz, velocidad, tecla Ctrl y motor. Para usar Whisper introduce las rutas completas de whisper-cli.exe y de un modelo multilingüe .bin de confianza. Si faltan archivos se usa Windows Speech. La configuración se guarda en %LOCALAPPDATA%\DictadoApliArte.json.

Los avisos están desactivados por defecto. Para recibir errores del micrófono, define `DICTADO_ALERT_URL` antes de abrir la aplicación con una URL HTTP o HTTPS de localhost, 127.0.0.1 o [::1]. Se envía un POST JSON sin audio ni texto dictado. No se siguen redirecciones.

## Compilación desde windows/

```powershell
dotnet test Tests -c Release
dotnet publish App -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=None -o dist
Start-Process .\dist\DictadoApliArte.exe -ArgumentList '--self-test' -Wait -PassThru
```

La autoprueba comprueba las ventanas y la navegación con salida de voz silenciada. Devuelve 0 si pasa, 1 si falla y 2 si ya se ejecuta otra autoprueba.

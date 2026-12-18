#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")"
if [[ $(uname -s) != Linux || ! -f /etc/debian_version ]]; then
    echo "Se necesita Ubuntu o Debian con una sesión gráfica." >&2
    exit 1
fi
if [[ $EUID == 0 ]]; then
    echo "Instala como usuario, sin sudo." >&2
    exit 1
fi

missing=()
if ! /usr/bin/python3 -c 'import gi; gi.require_version("Gtk","3.0"); from gi.repository import Gtk' 2>/dev/null; then
    missing+=(python3 python3-gi gir1.2-gtk-3.0)
fi
if ! command -v arecord >/dev/null || ! command -v aplay >/dev/null; then
    missing+=(alsa-utils)
fi
case "${XDG_SESSION_TYPE:-${WAYLAND_DISPLAY:+wayland}}" in
    wayland)
        command -v wl-copy >/dev/null && command -v wl-paste >/dev/null || missing+=(wl-clipboard)
        command -v wtype >/dev/null || echo "Sin wtype: pegado manual."
        ;;
    x11|'')
        for tool in xclip xdotool; do
            command -v "$tool" >/dev/null || missing+=("$tool")
        done ;;
    *) echo "Ejecuta desde X11 o Wayland." >&2; exit 1 ;;
esac
case ${DICTADO_TTS:-espeak-ng} in
    espeak-ng) command -v espeak-ng >/dev/null || missing+=(espeak-ng) ;;
    spd-say) command -v spd-say >/dev/null || missing+=(speech-dispatcher) ;;
    piper) command -v piper >/dev/null || { echo "Falta Piper TTS." >&2; exit 1; } ;;
    *) echo "DICTADO_TTS no válido." >&2; exit 1 ;;
esac
if (( ${#missing[@]} )); then
    echo "Faltan dependencias. Ejecuta: sudo apt install ${missing[*]}" >&2
    exit 1
fi
command -v whisper-cli >/dev/null || echo "Dictado pendiente: instala whisper-cli."
[[ -r ${DICTADO_MODEL:-$HOME/.local/share/dictado-apliarte/ggml-base.bin} ]] ||
    echo "Dictado pendiente: configura DICTADO_MODEL."

base="$HOME/.local/share/dictado-apliarte"
bin="$HOME/.local/bin"
apps="$HOME/.local/share/applications"
mkdir -p "$base/dictado_apliarte_linux" "$bin" "$apps"
install -m 644 dictado_apliarte_linux/*.py "$base/dictado_apliarte_linux/"
cat > "$bin/dictado-apliarte" <<'EOF'
#!/bin/sh
export PATH="$HOME/.local/bin:$PATH"
cd "$HOME/.local/share/dictado-apliarte" || exit 1
exec /usr/bin/python3 -m dictado_apliarte_linux "$@"
EOF
chmod 755 "$bin/dictado-apliarte"
cat > "$apps/dictado-apliarte.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Dictado ApliArte
Exec="$bin/dictado-apliarte"
Icon=audio-input-microphone
Terminal=false
Categories=Utility;Accessibility;
EOF
echo "Instalado: $bin/dictado-apliarte"

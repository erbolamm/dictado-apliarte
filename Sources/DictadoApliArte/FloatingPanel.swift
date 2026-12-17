import AppKit

/// Panel flotante nativo de macOS para la pastilla de dictado.
///
/// Arquitectura validada:
/// - Hereda de NSPanel con `nonactivatingPanel` para no robar el cursor de texto de la aplicación activa.
/// - `canBecomeKey = false` y `canBecomeMain = false` garantizan que al pulsar el micrófono,
///   la ventana donde el usuario está escribiendo permanezca en primer plano con el foco intacto.
public final class FloatingPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        self.level = .floating
        self.isFloatingPanel = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = true
    }

    public override var canBecomeKey: Bool {
        return false
    }

    public override var canBecomeMain: Bool {
        return false
    }

    /// Expande o contrae la pastilla flotante suavemente con curva de aceleración orgánica (ease-out).
    public func setExpanded(_ expanded: Bool, animated: Bool = true) {
        let targetWidth: CGFloat = expanded ? 236 : 136
        var newFrame = self.frame
        guard abs(newFrame.size.width - targetWidth) > 1.0 else { return }

        newFrame.size.width = targetWidth

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
                self.animator().setFrame(newFrame, display: true)
            }
        } else {
            self.setFrame(newFrame, display: true)
        }
    }
}

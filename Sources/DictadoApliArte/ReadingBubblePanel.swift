import AppKit

/// Non-focus-stealing floating speech-bubble panel that displays the full paragraph
/// currently being read aloud from the clipboard.
public final class ReadingBubblePanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        self.level = .floating
        self.isFloatingPanel = true
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = false
    }

    public override var canBecomeKey: Bool {
        false
    }

    public override var canBecomeMain: Bool {
        false
    }
}

/// Manages the lifecycle, content, and placement of the floating reading speech bubble.
public final class ReadingBubbleController: NSObject {
    public static let fontSizeDefaultsKey = "DictadoApliArte.ReadingBubbleFontSize"
    public static let minFontSize: CGFloat = 13
    public static let maxFontSize: CGFloat = 28
    public static let defaultFontSize: CGFloat = 15
    public static let fontSizeStep: CGFloat = 2

    private static let defaultWidth: CGFloat = 360
    private static let maxWidth: CGFloat = 520
    private static let minWidth: CGFloat = 240
    private static let horizontalPadding: CGFloat = 14
    private static let topPadding: CGFloat = 10
    private static let bottomPadding: CGFloat = 12
    private static let headerHeight: CGFloat = 20
    private static let headerSpacing: CGFloat = 6
    private static let minBodyHeight: CGFloat = 20
    private static let defaultMaxBodyHeight: CGFloat = 320
    private static let screenMargin: CGFloat = 12
    private static let anchorGap: CGFloat = 8

    public let panel: ReadingBubblePanel
    private let defaults: UserDefaults

    private let containerView = NSView()
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    let decreaseFontButton = NSButton()
    let increaseFontButton = NSButton()
    private let paragraphIndexLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let textView = NSTextView()

    public private(set) var isShown = false
    public private(set) var displayedText = ""
    public private(set) var paragraphIndicatorText = ""
    public private(set) var statusText = ""
    public private(set) var isPaused = false
    public private(set) var fontSize: CGFloat

    public var canDecreaseFontSize: Bool {
        fontSize > Self.minFontSize
    }

    public var canIncreaseFontSize: Bool {
        fontSize < Self.maxFontSize
    }

    private var currentBubbleSize = NSSize(width: defaultWidth, height: 80)
    private var lastPlaybackState: ClipboardSpeaker.PlaybackState?
    private var lastAnchorFrame: NSRect?
    private var lastVisibleScreenFrame: NSRect?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.object(forKey: Self.fontSizeDefaultsKey) as? Double
        let initialFontSize = stored.map { CGFloat($0) } ?? Self.defaultFontSize
        self.fontSize = Self.clampFontSize(initialFontSize)
        let initialFrame = NSRect(x: 0, y: 0, width: Self.defaultWidth, height: 80)
        self.panel = ReadingBubblePanel(contentRect: initialFrame)
        super.init()
        setupViewHierarchy(frame: initialFrame)
        updateFontButtonsState()
    }

    private static func clampFontSize(_ size: CGFloat) -> CGFloat {
        min(maxFontSize, max(minFontSize, size))
    }

    @discardableResult
    public func increaseFontSize() -> CGFloat {
        setFontSize(fontSize + Self.fontSizeStep)
        return fontSize
    }

    @discardableResult
    public func decreaseFontSize() -> CGFloat {
        setFontSize(fontSize - Self.fontSizeStep)
        return fontSize
    }

    public func setFontSize(_ newSize: CGFloat) {
        let clamped = Self.clampFontSize(newSize)
        fontSize = clamped
        defaults.set(Double(clamped), forKey: Self.fontSizeDefaultsKey)
        updateFontButtonsState()

        if isShown, let playbackState = lastPlaybackState, let anchorFrame = lastAnchorFrame {
            update(
                playbackState: playbackState,
                anchorFrame: anchorFrame,
                visibleScreenFrame: lastVisibleScreenFrame
            )
        }
    }

    @objc private func decreaseFontClicked() {
        decreaseFontSize()
    }

    @objc private func increaseFontClicked() {
        increaseFontSize()
    }

    private func configureFontButton(
        _ button: NSButton,
        action: Selector,
        toolTip: String,
        accessibilityLabel: String
    ) {
        button.isBordered = false
        button.bezelStyle = .inline
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.10).cgColor
        button.target = self
        button.action = action
        button.toolTip = toolTip
        button.setAccessibilityLabel(accessibilityLabel)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    private func updateFontButtonsState() {
        decreaseFontButton.isEnabled = canDecreaseFontSize
        increaseFontButton.isEnabled = canIncreaseFontSize

        decreaseFontButton.attributedTitle = makeFontButtonTitle("A-", enabled: canDecreaseFontSize)
        increaseFontButton.attributedTitle = makeFontButtonTitle("A+", enabled: canIncreaseFontSize)

        decreaseFontButton.layer?.backgroundColor = NSColor(
            white: 1.0,
            alpha: canDecreaseFontSize ? 0.12 : 0.05
        ).cgColor
        increaseFontButton.layer?.backgroundColor = NSColor(
            white: 1.0,
            alpha: canIncreaseFontSize ? 0.12 : 0.05
        ).cgColor
    }

    private func makeFontButtonTitle(_ title: String, enabled: Bool) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        return NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: enabled
                    ? NSColor(white: 0.92, alpha: 1.0)
                    : NSColor(white: 0.50, alpha: 0.55),
                .paragraphStyle: paragraphStyle
            ]
        )
    }

    private func setupViewHierarchy(frame: NSRect) {
        containerView.frame = NSRect(origin: .zero, size: frame.size)
        containerView.autoresizingMask = [.width, .height]
        containerView.wantsLayer = true
        containerView.layer?.cornerRadius = 14
        containerView.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.93).cgColor
        containerView.layer?.borderWidth = 1.0
        containerView.layer?.borderColor = NSColor.systemTeal.withAlphaComponent(0.55).cgColor

        let headerStack = NSStackView()
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 6
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.layer?.backgroundColor = NSColor.systemTeal.cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6)
        ])

        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        statusLabel.textColor = NSColor.systemTeal
        statusLabel.lineBreakMode = .byTruncatingTail

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        configureFontButton(
            decreaseFontButton,
            action: #selector(decreaseFontClicked),
            toolTip: "Reducir tamaño del texto (A-)",
            accessibilityLabel: "Reducir tamaño del texto"
        )
        configureFontButton(
            increaseFontButton,
            action: #selector(increaseFontClicked),
            toolTip: "Aumentar tamaño del texto (A+)",
            accessibilityLabel: "Aumentar tamaño del texto"
        )

        paragraphIndexLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        paragraphIndexLabel.textColor = NSColor(white: 0.72, alpha: 1.0)
        paragraphIndexLabel.alignment = .right
        paragraphIndexLabel.setContentHuggingPriority(.required, for: .horizontal)
        paragraphIndexLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerStack.addArrangedSubview(statusDot)
        headerStack.addArrangedSubview(statusLabel)
        headerStack.addArrangedSubview(spacer)
        headerStack.addArrangedSubview(decreaseFontButton)
        headerStack.addArrangedSubview(increaseFontButton)
        headerStack.addArrangedSubview(paragraphIndexLabel)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: Self.minBodyHeight)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView

        containerView.addSubview(headerStack)
        containerView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: containerView.topAnchor, constant: Self.topPadding),
            headerStack.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: Self.horizontalPadding),
            headerStack.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -Self.horizontalPadding),
            headerStack.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            scrollView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: Self.headerSpacing),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: Self.horizontalPadding),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -Self.horizontalPadding),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -Self.bottomPadding)
        ])

        panel.contentView = containerView
    }

    /// Updates the floating speech bubble to reflect the current clipboard playback state.
    public func update(
        playbackState: ClipboardSpeaker.PlaybackState,
        anchorFrame: NSRect,
        visibleScreenFrame: NSRect? = nil
    ) {
        let paragraph = playbackState.currentParagraphText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard playbackState.isSpeaking, !paragraph.isEmpty else {
            hide()
            return
        }

        let visibleFrame = visibleScreenFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        lastPlaybackState = playbackState
        lastAnchorFrame = anchorFrame
        lastVisibleScreenFrame = visibleScreenFrame

        let textChanged = (paragraph != displayedText)
        displayedText = paragraph
        isPaused = playbackState.isPaused
        statusText = playbackState.isPaused ? "En pausa" : "Leyendo"
        let total = max(1, playbackState.paragraphCount)
        let current = min(max(1, playbackState.currentParagraphIndex + 1), total)
        paragraphIndicatorText = "\(current)/\(total)"

        let accentColor: NSColor = playbackState.isPaused ? .systemYellow : .systemTeal
        statusDot.layer?.backgroundColor = accentColor.cgColor
        statusLabel.stringValue = statusText
        statusLabel.textColor = accentColor
        paragraphIndexLabel.stringValue = paragraphIndicatorText
        containerView.layer?.borderColor = accentColor.withAlphaComponent(0.55).cgColor

        let fontExtraWidth = max(0, fontSize - Self.defaultFontSize) * 14
        let preferredWidth = min(Self.maxWidth, Self.defaultWidth + fontExtraWidth)
        let bubbleWidth = min(
            preferredWidth,
            max(Self.minWidth, visibleFrame.width - Self.screenMargin * 2)
        )
        let textWidth = max(120, bubbleWidth - Self.horizontalPadding * 2)
        let attributedText = makeAttributedParagraph(paragraph)

        let measuredHeight = ceil(
            attributedText.boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height
        ) + 4

        let headerOverhead = Self.topPadding + Self.headerHeight + Self.headerSpacing + Self.bottomPadding
        let screenCappedBodyHeight = max(140, visibleFrame.height * 0.48 - headerOverhead)
        let maxBodyHeight = min(max(Self.defaultMaxBodyHeight, screenCappedBodyHeight), visibleFrame.height * 0.55)
        let bodyHeight = min(maxBodyHeight, max(Self.minBodyHeight, measuredHeight))
        let totalHeight = headerOverhead + bodyHeight

        textView.textStorage?.setAttributedString(attributedText)
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: max(bodyHeight, measuredHeight))
        scrollView.hasVerticalScroller = measuredHeight > maxBodyHeight
        if textChanged {
            textView.scroll(.zero)
        }

        currentBubbleSize = NSSize(width: bubbleWidth, height: totalHeight)
        let targetFrame = Self.computeBubbleFrame(
            size: currentBubbleSize,
            anchorFrame: anchorFrame,
            visibleFrame: visibleFrame
        )
        panel.setFrame(targetFrame, display: true)

        if !isShown {
            isShown = true
            panel.orderFrontRegardless()
        }
    }

    /// Repositions the visible bubble when the floating pill moves or resizes.
    public func reposition(anchorFrame: NSRect, visibleScreenFrame: NSRect? = nil) {
        guard isShown else { return }
        lastAnchorFrame = anchorFrame
        lastVisibleScreenFrame = visibleScreenFrame
        let visibleFrame = visibleScreenFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetFrame = Self.computeBubbleFrame(
            size: currentBubbleSize,
            anchorFrame: anchorFrame,
            visibleFrame: visibleFrame
        )
        panel.setFrame(targetFrame, display: true)
    }

    /// Hides the speech bubble cleanly and resets its displayed state.
    public func hide() {
        isShown = false
        displayedText = ""
        paragraphIndicatorText = ""
        statusText = ""
        isPaused = false
        lastPlaybackState = nil
        textView.string = ""
        panel.orderOut(nil)
    }

    /// Computes a screen-clamped bubble frame paired with the playback pill.
    /// Prefers placing the bubble above the pill when there is room, and falls back below
    /// (for example when the pill sits at the top-left corner).
    public static func computeBubbleFrame(
        size: NSSize,
        anchorFrame: NSRect,
        visibleFrame: NSRect
    ) -> NSRect {
        let maxX = max(visibleFrame.minX + screenMargin, visibleFrame.maxX - screenMargin - size.width)
        let x = min(max(anchorFrame.minX, visibleFrame.minX + screenMargin), maxX)

        let aboveY = anchorFrame.maxY + anchorGap
        let belowY = anchorFrame.minY - anchorGap - size.height

        let chosenY: CGFloat
        if aboveY + size.height <= visibleFrame.maxY - screenMargin {
            chosenY = aboveY
        } else if belowY >= visibleFrame.minY + screenMargin {
            chosenY = belowY
        } else {
            let maxY = max(visibleFrame.minY + screenMargin, visibleFrame.maxY - screenMargin - size.height)
            chosenY = min(max(belowY, visibleFrame.minY + screenMargin), maxY)
        }

        return NSRect(origin: NSPoint(x: x, y: chosenY), size: size)
    }

    private func makeAttributedParagraph(_ text: String) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = max(3, round(fontSize * 0.22))
        paragraphStyle.lineBreakMode = .byWordWrapping

        return NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: NSColor(white: 0.95, alpha: 0.98),
                .paragraphStyle: paragraphStyle
            ]
        )
    }
}

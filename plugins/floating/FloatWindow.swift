import AppKit
import SwiftUI

/// Accept the very first click without activating a second app or stealing focus.
final class FirstClick<Content:View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
}

private struct LauncherLabel: View {
    var body: some View {
        HStack(spacing:6) {
            Image(systemName:"chevron.left.forwardslash.chevron.right")
                .font(.system(size:11, weight:.bold))
            Text("Keyflow").font(.system(size:12, weight:.semibold))
        }
        .foregroundStyle(Theme.canvas)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Capsule().fill(Theme.mint))
        .overlay(Capsule().strokeBorder(Theme.canvas.opacity(0.22)))
    }
}

final class LauncherButton: NSView {
    var onClick:(()->Void)?
    var onHide:(()->Void)?
    private var mouseOrigin = NSPoint.zero
    private var origin = NSPoint.zero
    private var dragged = false

    override init(frame:NSRect) {
        super.init(frame:frame)
        let label = NSHostingView(rootView:LauncherLabel())
        label.frame = bounds
        label.autoresizingMask = [.width,.height]
        addSubview(label)
        toolTip = "Open Keyflow · Drag to move · Right-click to hide"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Open Keyflow")
    }
    required init?(coder:NSCoder) { fatalError("Programmatic view only") }
    override func hitTest(_ point:NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow:Bool { false }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.pointingHand) }
    override func mouseDown(with event:NSEvent) {
        mouseOrigin = NSEvent.mouseLocation
        origin = window?.frame.origin ?? .zero
        dragged = false
    }
    override func mouseDragged(with event:NSEvent) {
        let p = NSEvent.mouseLocation, x = p.x - mouseOrigin.x, y = p.y - mouseOrigin.y
        if dragged || hypot(x,y) > 3 {
            dragged = true
            window?.setFrameOrigin(NSPoint(x:origin.x+x,y:origin.y+y))
        }
    }
    override func mouseUp(with event:NSEvent) {
        if !dragged && bounds.contains(convert(event.locationInWindow,from:nil)) { onClick?() }
    }
    override func rightMouseDown(with event:NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle:"Hide until next launch",action:#selector(hideButton),keyEquivalent:"").target = self
        NSMenu.popUpContextMenu(menu,with:event,for:self)
    }
    @objc private func hideButton() { onHide?() }
}

@MainActor
final class FloatWindow:NSPanel {
    init(size:NSSize, player:Bool) {
        var style:NSWindow.StyleMask = [.borderless,.nonactivatingPanel]
        if player { style.insert(.resizable) }
        super.init(contentRect:NSRect(origin:.zero,size:size),styleMask:style,backing:.buffered,defer:false)
        title = player ? "Keyflow" : "Open Keyflow"
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = player
        animationBehavior = .none
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces,.canJoinAllApplications,.fullScreenAuxiliary,.fullScreenDisallowsTiling,.transient]
        if player { minSize = NSSize(width:272,height:170) }
    }

    func conceal() {
        if alphaValue != 0 { alphaValue = 0 }
        if isVisible { orderOut(nil) }
    }

    func reveal() {
        if !isVisible { orderFrontRegardless() }
        if alphaValue != 1 { alphaValue = 1 }
    }

    func place(in host:CGRect,offset:CGSize) {
        let point = CGPoint(x:max(host.minX,min(host.maxX-frame.width,host.maxX-frame.width-offset.width)),
                            y:max(host.minY,min(host.maxY-frame.height,host.maxY-frame.height-offset.height)))
        if frame.origin != point { setFrameOrigin(point) }
    }
}

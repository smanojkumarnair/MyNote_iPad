import SwiftUI
import PencilKit
import NotebookCore

/// Bridges UIKit's undo manager to SwiftUI buttons.
@MainActor
final class CanvasController: ObservableObject {
    weak var canvas: PKCanvasView?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    func undo() { canvas?.undoManager?.undo(); refresh() }
    func redo() { canvas?.undoManager?.redo(); refresh() }

    func refresh() {
        canUndo = canvas?.undoManager?.canUndo ?? false
        canRedo = canvas?.undoManager?.canRedo ?? false
    }
}

/// Canvas that keeps a fixed-size page horizontally centred.
final class PageCanvasView: PKCanvasView {
    override func layoutSubviews() {
        super.layoutSubviews()
        let side = max(0, (bounds.width - contentSize.width) / 2)
        if contentInset.left != side {
            contentInset = UIEdgeInsets(top: 16, left: side, bottom: 16, right: side)
        }
    }
}

/// Draws the page template (blank / ruled / grid / dotted) behind the ink.
final class PageBackgroundView: UIView {
    var template: PageBackground = .ruled { didSet { setNeedsDisplay() } }
    private let spacing: CGFloat = 32

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        UIColor.white.setFill()
        ctx.fill(bounds)
        let line = UIColor(white: 0.80, alpha: 1)
        ctx.setStrokeColor(line.cgColor)
        ctx.setFillColor(line.cgColor)
        ctx.setLineWidth(1)

        switch template {
        case .blank:
            break
        case .ruled:
            var y = spacing * 2
            while y < bounds.height {
                ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: bounds.width, y: y))
                y += spacing
            }
            ctx.strokePath()
        case .grid:
            var y = spacing
            while y < bounds.height {
                ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: bounds.width, y: y))
                y += spacing
            }
            var x = spacing
            while x < bounds.width {
                ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: bounds.height))
                x += spacing
            }
            ctx.strokePath()
        case .dotted:
            var y = spacing
            while y < bounds.height {
                var x = spacing
                while x < bounds.width {
                    ctx.fillEllipse(in: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3))
                    x += spacing
                }
                y += spacing
            }
        }
    }
}

struct CanvasView: UIViewRepresentable {
    let pageSize: CGSize
    let background: PageBackground
    let initialDrawing: PKDrawing
    let fingerDraws: Bool
    let isEditable: Bool
    let controller: CanvasController
    let onChange: (Data) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onChange: onChange)
    }

    func makeUIView(context: Context) -> PageCanvasView {
        let canvas = PageCanvasView()
        // Ink colours are chosen against a white page, so never let dark mode invert them.
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .systemGray5
        canvas.isOpaque = false
        canvas.drawing = initialDrawing
        canvas.delegate = context.coordinator
        canvas.contentSize = pageSize
        canvas.showsHorizontalScrollIndicator = false
        canvas.alwaysBounceVertical = true

        let bg = PageBackgroundView(frame: CGRect(origin: .zero, size: pageSize))
        bg.template = background
        bg.isUserInteractionEnabled = false
        canvas.insertSubview(bg, at: 0)
        context.coordinator.backgroundView = bg

        controller.canvas = canvas
        applyInputSettings(to: canvas)

        // System tool picker: pen, marker, pencil, eraser, lasso, ruler, colours.
        let picker = PKToolPicker()
        picker.addObserver(canvas)
        picker.setVisible(isEditable, forFirstResponder: canvas)
        context.coordinator.toolPicker = picker
        DispatchQueue.main.async {
            if isEditable { canvas.becomeFirstResponder() }
            controller.refresh()
        }
        return canvas
    }

    func updateUIView(_ canvas: PageCanvasView, context: Context) {
        applyInputSettings(to: canvas)
        context.coordinator.backgroundView?.template = background
    }

    static func dismantleUIView(_ canvas: PageCanvasView, coordinator: Coordinator) {
        coordinator.toolPicker?.setVisible(false, forFirstResponder: canvas)
        canvas.resignFirstResponder()
    }

    private func applyInputSettings(to canvas: PKCanvasView) {
        // Spec 7.3: finger behaviour is configurable (draw vs. navigate).
        canvas.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
        // A page whose ink could not be decoded is read-only so we never overwrite it.
        canvas.drawingGestureRecognizer.isEnabled = isEditable
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let controller: CanvasController
        let onChange: (Data) -> Void
        var backgroundView: PageBackgroundView?
        var toolPicker: PKToolPicker?

        init(controller: CanvasController, onChange: @escaping (Data) -> Void) {
            self.controller = controller
            self.onChange = onChange
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            onChange(canvasView.drawing.dataRepresentation())
            Task { @MainActor in controller.refresh() }
        }
    }
}

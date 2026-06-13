import SwiftUI
import SketchCanvas

/// Docked custom toolbar driving `ToolController` (§4). No `PKToolPicker`.
/// Undo/redo, four named pens, both erasers, color + width, pencil-only toggle.
/// Tapping the selected tool reopens its settings popover. VoiceOver + Dynamic
/// Type on every control (X-07).
struct ToolbarView: View {
    @ObservedObject var tools: ToolController
    let canUndo: Bool
    let canRedo: Bool
    let onUndo: () -> Void
    let onRedo: () -> Void
    @Binding var pencilOnly: Bool
    /// Hold-to-snap shape assistance on/off (P2-10). Off by default.
    @Binding var shapeSnapEnabled: Bool
    /// Driven by the controller (e.g. Pencil double-tap → show palette); when set
    /// true, opens the selected tool's settings popover, then resets to false.
    @Binding var showColorPalette: Bool

    /// Which tool's settings popover is open (nil = none).
    @State private var settingsPopover: ToolSelection?

    private static let penOrder: [PenStyle] = [.fountain, .ballpoint, .pencil, .highlighter]

    var body: some View {
        HStack(spacing: 14) {
            undoRedoGroup
            Divider().frame(height: 28)
            penGroup
            eraserButton
            Divider().frame(height: 28)
            colorAndWidthGroup
            Spacer(minLength: 0)
            shapeSnapToggle
            pencilOnlyToggle
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
        // NOTE: do not set an `.accessibilityIdentifier` on this container — SwiftUI
        // propagates a container identifier down to every child, masking the
        // per-control identifiers (tool-fountain, undoButton, …) that the UI tests
        // and VoiceOver navigation rely on.
        .onChange(of: showColorPalette) { _, show in
            if show {
                settingsPopover = tools.settings.selected   // open the active tool's color/settings popover
                showColorPalette = false
            }
        }
    }

    // MARK: - Undo / redo (P2-09)

    private var undoRedoGroup: some View {
        HStack(spacing: 8) {
            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!canUndo)
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("undoButton")

            Button(action: onRedo) {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!canRedo)
            .accessibilityLabel("Redo")
            .accessibilityIdentifier("redoButton")
        }
        .font(.title3)
    }

    // MARK: - Pens (P2-02, P2-03)

    private var penGroup: some View {
        HStack(spacing: 8) {
            ForEach(Self.penOrder, id: \.self) { style in
                penButton(style)
            }
        }
    }

    private func penButton(_ style: PenStyle) -> some View {
        let selection = ToolSelection.pen(style)
        let isSelected = tools.settings.selected == selection
        return Button {
            if isSelected {
                settingsPopover = selection      // tap selected tool -> reopen settings
            } else {
                tools.select(selection)
            }
        } label: {
            Image(systemName: penSymbol(style))
                .font(.title2)
                .foregroundStyle(swiftUIColor(tools.settings.config(for: style).color))
                .padding(6)
                .background(isSelected ? Color.accentColor.opacity(0.2) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel(penName(style))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier(penIdentifier(style))
        .popover(isPresented: popoverBinding(for: selection)) {
            penSettingsPopover(style)
        }
    }

    // MARK: - Eraser (P2-04)

    private var eraserButton: some View {
        let selection = ToolSelection.eraser
        let isSelected = tools.settings.selected == selection
        return Button {
            if isSelected {
                settingsPopover = selection
            } else {
                tools.select(selection)
            }
        } label: {
            Image(systemName: "eraser")
                .font(.title2)
                .padding(6)
                .background(isSelected ? Color.accentColor.opacity(0.2) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel("Eraser")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("tool-eraser")
        .popover(isPresented: popoverBinding(for: selection)) {
            eraserSettingsPopover
        }
    }

    // MARK: - Inline color + width for the active pen (P2-03)

    @ViewBuilder
    private var colorAndWidthGroup: some View {
        switch tools.settings.selected {
        case .pen(let style):
            let config = tools.settings.config(for: style)
            HStack(spacing: 10) {
                ForEach(Self.swatches.indices, id: \.self) { index in
                    swatchButton(Self.swatches[index], for: style, current: config.color)
                }
                ColorPicker("Pen color",
                            selection: penColorBinding(style),
                            supportsOpacity: true)
                    .labelsHidden()
                    .accessibilityLabel("Pen color")
                    .accessibilityIdentifier("penColorPicker")
                Slider(value: penWidthBinding(style), in: 1...40)
                    .frame(width: 120)
                    .accessibilityLabel("Pen width")
                    .accessibilityValue("\(Int(config.width)) points")
                    .accessibilityIdentifier("penWidthSlider")
            }
        case .eraser:
            HStack(spacing: 10) {
                Picker("Eraser mode", selection: eraserModeBinding) {
                    Text("Stroke").tag(EraserMode.stroke)
                    Text("Pixel").tag(EraserMode.pixel)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
                .accessibilityLabel("Eraser mode")
                .accessibilityIdentifier("eraserModePicker")
                Slider(value: eraserWidthBinding, in: 5...60)
                    .frame(width: 120)
                    .accessibilityLabel("Eraser width")
                    .accessibilityValue("\(Int(tools.settings.eraserWidth)) points")
                    .accessibilityIdentifier("eraserWidthSlider")
            }
        }
    }

    // MARK: - Pencil-only (P2-05)

    private var pencilOnlyToggle: some View {
        Toggle(isOn: $pencilOnly) {
            Image(systemName: pencilOnly ? "applepencil" : "hand.draw")
        }
        .toggleStyle(.button)
        .accessibilityLabel(pencilOnly ? "Pencil only drawing" : "Finger and pencil drawing")
        .accessibilityIdentifier("pencilOnlyToggle")
    }

    // MARK: - Shape snapping (P2-10) — opt-in

    private var shapeSnapToggle: some View {
        Toggle(isOn: $shapeSnapEnabled) {
            Image(systemName: shapeSnapEnabled ? "scribble.variable" : "scribble")
        }
        .toggleStyle(.button)
        .tint(shapeSnapEnabled ? .accentColor : .secondary)
        .accessibilityLabel(shapeSnapEnabled ? "Shape snapping on" : "Shape snapping off")
        .accessibilityIdentifier("shapeSnapToggle")
    }

    // MARK: - Settings popovers

    private func penSettingsPopover(_ style: PenStyle) -> some View {
        let config = tools.settings.config(for: style)
        return VStack(alignment: .leading, spacing: 16) {
            Text(penName(style)).font(.headline)
            ColorPicker("Color", selection: penColorBinding(style), supportsOpacity: true)
            VStack(alignment: .leading) {
                Text("Width: \(Int(config.width)) pt")
                Slider(value: penWidthBinding(style), in: 1...40)
                    .accessibilityLabel("\(penName(style)) width")
            }
        }
        .padding(20)
        .frame(width: 280)
        .accessibilityIdentifier("penSettingsPopover")
    }

    private var eraserSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Eraser").font(.headline)
            Picker("Mode", selection: eraserModeBinding) {
                Text("Whole stroke").tag(EraserMode.stroke)
                Text("Pixel").tag(EraserMode.pixel)
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading) {
                Text("Width: \(Int(tools.settings.eraserWidth)) pt")
                Slider(value: eraserWidthBinding, in: 5...60)
                    .accessibilityLabel("Eraser width")
            }
        }
        .padding(20)
        .frame(width: 280)
        .accessibilityIdentifier("eraserSettingsPopover")
    }

    // MARK: - Color swatches

    private static let swatches: [RGBAColor] = [
        RGBAColor(red: 0, green: 0, blue: 0),                 // black
        RGBAColor(red: 0.86, green: 0.13, blue: 0.13),        // red
        RGBAColor(red: 0.13, green: 0.45, blue: 0.86),        // blue
        RGBAColor(red: 0.13, green: 0.60, blue: 0.30),        // green
        RGBAColor(red: 0.95, green: 0.62, blue: 0.07)         // orange
    ]

    private func swatchButton(_ color: RGBAColor, for style: PenStyle,
                              current: RGBAColor) -> some View {
        let isCurrent = current.red == color.red && current.green == color.green
            && current.blue == color.blue
        return Button {
            tools.updatePen(style, color: color, width: nil)
        } label: {
            Circle()
                .fill(swiftUIColor(color))
                .frame(width: 24, height: 24)
                .overlay {
                    Circle().strokeBorder(isCurrent ? Color.primary : .clear, lineWidth: 2)
                }
        }
        .accessibilityLabel("\(swatchName(color)) ink")
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .accessibilityIdentifier("swatch_\(swatchName(color))")
    }

    // MARK: - Bindings

    private func popoverBinding(for selection: ToolSelection) -> Binding<Bool> {
        Binding(get: { settingsPopover == selection },
                set: { if !$0 { settingsPopover = nil } })
    }

    private func penColorBinding(_ style: PenStyle) -> Binding<Color> {
        Binding(
            get: { swiftUIColor(tools.settings.config(for: style).color) },
            set: { tools.updatePen(style, color: rgba(from: $0), width: nil) })
    }

    private func penWidthBinding(_ style: PenStyle) -> Binding<Double> {
        Binding(
            get: { tools.settings.config(for: style).width },
            set: { tools.updatePen(style, color: nil, width: $0) })
    }

    private var eraserModeBinding: Binding<EraserMode> {
        Binding(get: { tools.settings.eraserMode },
                set: { tools.updateEraser(mode: $0, width: nil) })
    }

    private var eraserWidthBinding: Binding<Double> {
        Binding(get: { tools.settings.eraserWidth },
                set: { tools.updateEraser(mode: nil, width: $0) })
    }

    // MARK: - Naming / color helpers

    private func penSymbol(_ style: PenStyle) -> String {
        switch style {
        case .fountain: "pencil.tip"
        case .ballpoint: "pencil"
        case .pencil: "pencil.and.scribble"
        case .highlighter: "highlighter"
        }
    }

    private func penName(_ style: PenStyle) -> String {
        switch style {
        case .fountain: "Fountain pen"
        case .ballpoint: "Ballpoint pen"
        case .pencil: "Pencil"
        case .highlighter: "Highlighter"
        }
    }

    private func penIdentifier(_ style: PenStyle) -> String {
        switch style {
        case .fountain: "tool-fountain"
        case .ballpoint: "tool-ballpoint"
        case .pencil: "tool-pencil"
        case .highlighter: "tool-highlighter"
        }
    }

    private func swatchName(_ color: RGBAColor) -> String {
        switch (color.red, color.green, color.blue) {
        case (0, 0, 0): "Black"
        case (0.86, 0.13, 0.13): "Red"
        case (0.13, 0.45, 0.86): "Blue"
        case (0.13, 0.60, 0.30): "Green"
        case (0.95, 0.62, 0.07): "Orange"
        default: "Custom"
        }
    }

    private func swiftUIColor(_ c: RGBAColor) -> Color {
        Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }

    private func rgba(from color: Color) -> RGBAColor {
        let resolved = color.resolve(in: EnvironmentValues())
        return RGBAColor(red: Double(resolved.red), green: Double(resolved.green),
                         blue: Double(resolved.blue), alpha: Double(resolved.opacity))
    }
}

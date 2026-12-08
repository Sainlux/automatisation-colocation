import SwiftUI
import UniformTypeIdentifiers

struct InspectorView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $model.tab) {
                ForEach(InspectorTab.allCases) { tab in
                    Image(systemName: tab.symbol).help(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(model.tab.rawValue).font(.title3.bold())
                    switch model.tab {
                    case .background: BackgroundInspector(model: model)
                    case .camera: CameraInspector(model: model)
                    case .zoom: ZoomInspector(model: model)
                    case .text: TextInspector(model: model)
                    case .audio: AudioInspector(model: model)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Shared controls

struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var format: (Double) -> String = { String(format: "%.0f%%", $0 * 100) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.callout)
                Spacer()
                Text(format(value)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
        }
    }
}

extension Binding where Value == RGBA {
    /// Bridges our Codable color type to SwiftUI's ColorPicker.
    var color: Binding<Color> {
        Binding<Color>(
            get: { Color(.sRGB, red: wrappedValue.r, green: wrappedValue.g, blue: wrappedValue.b, opacity: wrappedValue.a) },
            set: { newColor in
                guard let c = NSColor(newColor).usingColorSpace(.sRGB) else { return }
                wrappedValue = RGBA(r: Double(c.redComponent), g: Double(c.greenComponent),
                                    b: Double(c.blueComponent), a: Double(c.alphaComponent))
            })
    }
}

extension RGBA {
    var swiftUIColor: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

// MARK: - Background

struct BackgroundInspector: View {
    @ObservedObject var model: EditorModel
    @State private var wallpapers: [URL] = []
    @State private var thumbs: [URL: NSImage] = [:]

    private let grid = [GridItem(.adaptive(minimum: 52), spacing: 8)]

    var body: some View {
        InspectorSection(title: "Canvas") {
            Picker("Aspect ratio", selection: $model.edit.aspect) {
                ForEach(AspectRatio.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }

        InspectorSection(title: "Background") {
            Picker("", selection: $model.edit.background.kind) {
                ForEach(BackgroundKind.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch model.edit.background.kind {
            case .gradient: gradientControls
            case .solid: solidControls
            case .image: wallpaperControls
            }
        }

        InspectorSection(title: "Screen") {
            LabeledSlider(title: "Padding", value: $model.edit.background.padding, range: 0...0.25)
            LabeledSlider(title: "Corner radius", value: $model.edit.background.cornerRadius, range: 0...0.06)
            LabeledSlider(title: "Shadow", value: $model.edit.background.shadow, range: 0...1)
            Toggle("Click effects", isOn: $model.edit.showClickEffects)
        }
    }

    private var gradientControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: grid, spacing: 8) {
                ForEach(GradientPreset.all) { preset in
                    let selected = model.edit.background.gradientFrom == preset.from && model.edit.background.gradientTo == preset.to
                    RoundedRectangle(cornerRadius: 8)
                        .fill(LinearGradient(colors: [preset.from.swiftUIColor, preset.to.swiftUIColor],
                                             startPoint: .bottomLeading, endPoint: .topTrailing))
                        .frame(height: 40)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
                        .help(preset.id)
                        .onTapGesture {
                            model.edit.background.gradientFrom = preset.from
                            model.edit.background.gradientTo = preset.to
                            model.edit.background.gradientAngle = preset.angle
                        }
                }
            }
            HStack {
                ColorPicker("From", selection: $model.edit.background.gradientFrom.color, supportsOpacity: false)
                ColorPicker("To", selection: $model.edit.background.gradientTo.color, supportsOpacity: false)
            }
            LabeledSlider(title: "Angle", value: $model.edit.background.gradientAngle, range: 0...360,
                          format: { "\(Int($0))°" })
        }
    }

    private var solidControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: grid, spacing: 8) {
                ForEach(GradientPreset.solids, id: \.self) { color in
                    RoundedRectangle(cornerRadius: 8)
                        .fill(color.swiftUIColor)
                        .frame(height: 40)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.3)))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(model.edit.background.solid == color ? Color.accentColor : .clear, lineWidth: 2))
                        .onTapGesture { model.edit.background.solid = color }
                }
            }
            ColorPicker("Custom color", selection: $model.edit.background.solid.color, supportsOpacity: false)
        }
    }

    private var wallpaperControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                chooseImage()
            } label: {
                Label("Choose image…", systemImage: "photo.badge.plus")
            }
            if let path = model.edit.background.imagePath {
                Text(URL(fileURLWithPath: path).lastPathComponent)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            LabeledSlider(title: "Blur", value: $model.edit.background.imageBlur, range: 0...0.03)

            if !wallpapers.isEmpty {
                Text("macOS wallpapers").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                    ForEach(wallpapers, id: \.self) { url in
                        let selected = model.edit.background.imagePath == url.path
                        ZStack {
                            Rectangle().fill(.quaternary)
                            if let image = thumbs[url] {
                                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                            }
                        }
                        .frame(height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
                        .help(url.deletingPathExtension().lastPathComponent)
                        .onTapGesture { model.edit.background.imagePath = url.path }
                        .task(id: url) {
                            if thumbs[url] == nil {
                                let image = await Task.detached { Wallpapers.thumbnail(for: url, maxPixel: 200) }.value
                                thumbs[url] = image
                            }
                        }
                    }
                }
            }
        }
        .task { wallpapers = Wallpapers.systemWallpapers() }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.edit.background.imagePath = url.path
            model.edit.background.kind = .image
        }
    }
}

// MARK: - Camera

struct CameraInspector: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if !(model.info?.hasCamera ?? false) {
            Text("This recording has no camera. Turn on the camera before recording to use camera layouts.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            if let selection = model.selection, selection.kind == .layout, let binding = model.layoutBinding(selection.id) {
                InspectorSection(title: "Layout change (selected on timeline)") {
                    CameraLayoutEditor(layout: binding)
                    Button("Back to default layout") { model.select(nil) }
                        .buttonStyle(.link)
                }
            } else {
                InspectorSection(title: "Default layout") {
                    CameraLayoutEditor(layout: $model.edit.cameraLayout)
                }
                InspectorSection(title: "Layout changes") {
                    Text("Switch layouts mid-video, e.g. go full camera for the intro, then side by side for the demo.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button { model.addLayoutChange() } label: { Label("Add layout change at playhead", systemImage: "plus") }
                }
            }

            InspectorSection(title: "Camera style") {
                Picker("Shape", selection: $model.edit.cameraStyle.shape) {
                    ForEach(CameraShape.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Mirror camera", isOn: $model.edit.cameraStyle.mirror)
                LabeledSlider(title: "Border", value: $model.edit.cameraStyle.borderWidth, range: 0...0.015,
                              format: { String(format: "%.1f", $0 * 1000) })
                ColorPicker("Border color", selection: $model.edit.cameraStyle.borderColor.color)
                LabeledSlider(title: "Shadow", value: $model.edit.cameraStyle.shadow, range: 0...1)
            }
        }
    }
}

struct CameraLayoutEditor: View {
    @Binding var layout: CameraLayout

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(CameraLayoutKind.allCases) { kind in
                    Button {
                        layout.kind = kind
                    } label: {
                        VStack(spacing: 4) {
                            LayoutIcon(kind: kind, corner: layout.corner)
                                .frame(height: 36)
                            Text(kind.label).font(.caption)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(layout.kind == kind ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(layout.kind == kind ? Color.accentColor : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
            }

            if layout.kind == .bubble {
                Text("Position").font(.callout)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(Corner.allCases) { corner in
                        Button(corner.label) { layout.corner = corner }
                            .buttonStyle(.bordered)
                            .tint(layout.corner == corner ? .accentColor : nil)
                            .frame(maxWidth: .infinity)
                    }
                }
                LabeledSlider(title: "Size", value: $layout.size, range: 0.12...0.5)
            }
            if layout.kind == .sideBySide {
                Toggle("Camera on the left", isOn: $layout.cameraOnLeft)
            }
        }
    }
}

/// Tiny diagram of a layout.
struct LayoutIcon: View {
    let kind: CameraLayoutKind
    let corner: Corner

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.height * 16 / 9, h = geo.size.height
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.25))
                switch kind {
                case .bubble:
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.6))
                        .frame(width: w * 0.8, height: h * 0.8).offset(x: w * 0.1, y: h * 0.1)
                    Circle().fill(Color.accentColor)
                        .frame(width: h * 0.35, height: h * 0.35)
                        .offset(x: corner == .topLeft || corner == .bottomLeft ? w * 0.04 : w * 0.96 - h * 0.35,
                                y: corner == .topLeft || corner == .topRight ? h * 0.06 : h * 0.94 - h * 0.35)
                case .sideBySide:
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.6))
                        .frame(width: w * 0.6, height: h * 0.7).offset(x: w * 0.06, y: h * 0.15)
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                        .frame(width: w * 0.24, height: h * 0.7).offset(x: w * 0.7, y: h * 0.15)
                case .cameraOnly:
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                        .frame(width: w * 0.88, height: h * 0.8).offset(x: w * 0.06, y: h * 0.1)
                case .screenOnly:
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.6))
                        .frame(width: w * 0.8, height: h * 0.8).offset(x: w * 0.1, y: h * 0.1)
                }
            }
            .frame(width: w, height: h)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Zoom

struct ZoomInspector: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        InspectorSection(title: "Add") {
            Button { model.addZoom() } label: { Label("Add zoom at playhead", systemImage: "plus.magnifyingglass") }
            Button { model.autoZoom() } label: { Label("Auto zoom on clicks", systemImage: "wand.and.stars") }
                .disabled(model.cursor.clicks.isEmpty)
            Text(model.cursor.clicks.isEmpty
                 ? "No clicks were recorded."
                 : "\(model.cursor.clicks.count) clicks recorded. Auto zoom replaces your current zooms.")
                .font(.caption).foregroundStyle(.secondary)
        }

        if let selection = model.selection, selection.kind == .zoom, let zoom = model.zoomBinding(selection.id) {
            InspectorSection(title: "Selected zoom") {
                LabeledSlider(title: "Zoom", value: zoom.scale, range: 1.2...4, format: { String(format: "%.1f×", $0) })
                Toggle("Follow cursor", isOn: zoom.followCursor)
                    .disabled(model.cursor.samples.isEmpty)
                if !zoom.wrappedValue.followCursor || model.cursor.samples.isEmpty {
                    Text("Click where to zoom").font(.callout)
                    FocusPicker(thumbnail: model.thumbnail,
                                aspect: model.info?.screenAspect ?? 16 / 9,
                                x: zoom.focusX, y: zoom.focusY)
                }
                HStack {
                    Button("Jump to zoom") { model.seek(toSource: zoom.wrappedValue.span.start) }
                    Spacer()
                    Button("Delete", role: .destructive) { model.deleteSelection() }
                }
            }
        } else if !model.edit.zooms.isEmpty {
            Text("Select a zoom on the timeline to edit it.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct FocusPicker: View {
    let thumbnail: NSImage?
    let aspect: Double
    @Binding var x: Double
    @Binding var y: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable()
                } else {
                    Rectangle().fill(.quaternary)
                }
                Circle()
                    .strokeBorder(.white, lineWidth: 2)
                    .background(Circle().fill(Color.accentColor.opacity(0.5)))
                    .frame(width: 18, height: 18)
                    .offset(x: x * geo.size.width - 9, y: y * geo.size.height - 9)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                x = min(max(value.location.x / geo.size.width, 0), 1)
                y = min(max(value.location.y / geo.size.height, 0), 1)
            })
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Text

struct TextInspector: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        InspectorSection(title: "Add") {
            Button { model.addText() } label: { Label("Add text at playhead", systemImage: "plus") }
        }

        if let selection = model.selection, selection.kind == .text, let text = model.textBinding(selection.id) {
            InspectorSection(title: "Selected text") {
                TextEditor(text: text.text)
                    .font(.body)
                    .frame(height: 70)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.3)))
                Picker("Style", selection: text.style) {
                    ForEach(TextStyleKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledSlider(title: "Size", value: text.fontSize, range: 0.02...0.15,
                              format: { String(format: "%.0f", $0 * 1000) })
                Toggle("Bold", isOn: text.bold)
                HStack {
                    ColorPicker("Text", selection: text.color.color)
                    if text.wrappedValue.style != .plain {
                        ColorPicker("Background", selection: text.backgroundColor.color)
                    }
                }
            }
            InspectorSection(title: "Position") {
                HStack {
                    positionButton("Top", y: 0.12, text: text)
                    positionButton("Middle", y: 0.5, text: text)
                    positionButton("Bottom", y: 0.85, text: text)
                }
                LabeledSlider(title: "Horizontal", value: text.x, range: 0...1)
                LabeledSlider(title: "Vertical", value: text.y, range: 0...1)
            }
            HStack {
                Button("Jump to text") { model.seek(toSource: text.wrappedValue.span.start) }
                Spacer()
                Button("Delete", role: .destructive) { model.deleteSelection() }
            }
        } else if !model.edit.texts.isEmpty {
            Text("Select a text block on the timeline to edit it.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func positionButton(_ title: String, y: Double, text: Binding<TextOverlay>) -> some View {
        Button(title) {
            text.wrappedValue.y = y
            text.wrappedValue.x = 0.5
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Audio

struct AudioInspector: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if model.info?.hasMicrophone ?? false {
            InspectorSection(title: "Microphone") {
                Toggle("Mute", isOn: $model.edit.audio.microphoneMuted)
                LabeledSlider(title: "Volume", value: $model.edit.audio.microphoneVolume, range: 0...2)
                    .disabled(model.edit.audio.microphoneMuted)
            }
        }
        if model.info?.hasSystemAudio ?? false {
            InspectorSection(title: "System audio") {
                Toggle("Mute", isOn: $model.edit.audio.systemMuted)
                LabeledSlider(title: "Volume", value: $model.edit.audio.systemVolume, range: 0...2)
                    .disabled(model.edit.audio.systemMuted)
            }
        }
        if !(model.info?.hasMicrophone ?? false) && !(model.info?.hasSystemAudio ?? false) {
            Text("This recording has no audio.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

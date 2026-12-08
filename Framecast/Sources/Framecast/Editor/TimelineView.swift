import SwiftUI

struct TimelineView: View {
    @ObservedObject var model: EditorModel

    private let labelWidth: CGFloat = 86
    private let trackHeight: CGFloat = 30
    private let rulerHeight: CGFloat = 22

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(alignment: .top, spacing: 0) {
                labels
                ScrollView(.horizontal, showsIndicators: true) {
                    tracks
                        .padding(.trailing, 40)
                }
            }
            .padding(.vertical, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .help("Play / Pause (Space)")

            Text("\(formatTime(model.currentTime, fraction: true)) / \(formatTime(model.duration))")
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)

            Divider().frame(height: 18)

            Button { model.addZoom() } label: { Label("Zoom", systemImage: "plus.magnifyingglass") }
                .help("Add a zoom at the playhead")
            Button { model.autoZoom() } label: { Label("Auto zoom", systemImage: "wand.and.stars") }
                .help("Create zooms from your clicks")
                .disabled(model.cursor.clicks.isEmpty)
            Button { model.addText() } label: { Label("Text", systemImage: "textformat") }
                .help("Add text at the playhead")
            Button { model.addLayoutChange() } label: { Label("Layout", systemImage: "rectangle.split.2x1") }
                .help("Change the camera layout from the playhead")
                .disabled(!(model.info?.hasCamera ?? false))

            Divider().frame(height: 18)

            Button { model.addCut() } label: { Label("Cut", systemImage: "scissors") }
                .help("Remove a section starting at the playhead (drag its edges to adjust)")
            Button { model.trimStartToPlayhead() } label: { Image(systemName: "arrow.right.to.line") }
                .help("Trim the start up to the playhead")
            Button { model.trimEndAtPlayhead() } label: { Image(systemName: "arrow.left.to.line") }
                .help("Trim the end from the playhead")

            Spacer()

            if model.selection != nil {
                Button(role: .destructive) { model.deleteSelection() } label: { Image(systemName: "trash") }
                    .help("Delete the selected item")
            }
            Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
            Slider(value: $model.pixelsPerSecond, in: 10...300).frame(width: 120)
            Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: Labels

    private var labels: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.frame(height: rulerHeight)
            label("Clip", "film")
            label("Zoom", "plus.magnifyingglass")
            label("Layout", "person.crop.rectangle")
            label("Text", "textformat")
        }
        .frame(width: labelWidth)
        .padding(.leading, 8)
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(height: trackHeight, alignment: .leading)
    }

    // MARK: Tracks

    private var contentWidth: CGFloat { max(200, model.duration * model.pixelsPerSecond) }

    private var tracks: some View {
        let pps = model.pixelsPerSecond
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 6) {
                RulerView(duration: model.duration, pixelsPerSecond: pps) { model.seek(toSource: $0) }
                    .frame(width: contentWidth, height: rulerHeight)

                // Clip track with cuts
                track {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LinearGradient(colors: [.accentColor.opacity(0.55), .accentColor.opacity(0.35)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: contentWidth, height: trackHeight)
                        .overlay(alignment: .leading) {
                            Text("Recording").font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.leading, 8)
                        }
                    ForEach(Array(model.edit.cuts.enumerated()), id: \.offset) { index, cut in
                        SegmentBlock(span: cut, pixelsPerSecond: pps, duration: model.duration,
                                     color: .red, label: "Cut", style: .hatched, isSelected: false,
                                     onSelect: {},
                                     onChange: { model.setSpan($0, kind: .cut, id: UUID(), cutIndex: index) },
                                     onDelete: { model.removeCut(at: index) })
                    }
                }

                track {
                    ForEach(model.edit.zooms) { zoom in
                        SegmentBlock(span: zoom.span, pixelsPerSecond: pps, duration: model.duration,
                                     color: .purple, label: String(format: "%.1f×", zoom.scale), style: .solid,
                                     isSelected: model.selection == SegmentSelection(kind: .zoom, id: zoom.id),
                                     onSelect: { model.select(SegmentSelection(kind: .zoom, id: zoom.id)) },
                                     onChange: { model.setSpan($0, kind: .zoom, id: zoom.id) },
                                     onDelete: { model.select(SegmentSelection(kind: .zoom, id: zoom.id)); model.deleteSelection() })
                    }
                }

                track {
                    ForEach(model.edit.layoutSegments) { seg in
                        SegmentBlock(span: seg.span, pixelsPerSecond: pps, duration: model.duration,
                                     color: .orange, label: seg.layout.kind.label, style: .solid,
                                     isSelected: model.selection == SegmentSelection(kind: .layout, id: seg.id),
                                     onSelect: { model.select(SegmentSelection(kind: .layout, id: seg.id)) },
                                     onChange: { model.setSpan($0, kind: .layout, id: seg.id) },
                                     onDelete: { model.select(SegmentSelection(kind: .layout, id: seg.id)); model.deleteSelection() })
                    }
                }

                track {
                    ForEach(model.edit.texts) { text in
                        SegmentBlock(span: text.span, pixelsPerSecond: pps, duration: model.duration,
                                     color: .teal, label: text.text, style: .solid,
                                     isSelected: model.selection == SegmentSelection(kind: .text, id: text.id),
                                     onSelect: { model.select(SegmentSelection(kind: .text, id: text.id)) },
                                     onChange: { model.setSpan($0, kind: .text, id: text.id) },
                                     onDelete: { model.select(SegmentSelection(kind: .text, id: text.id)); model.deleteSelection() })
                    }
                }
            }

            // Playhead
            Rectangle()
                .fill(Color.red)
                .frame(width: 2)
                .frame(maxHeight: .infinity)
                .offset(x: model.currentTime * pps - 1)
                .allowsHitTesting(false)
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    private func track<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(0.05))
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { location in
                    model.select(nil)
                    model.seek(toSource: location.x / model.pixelsPerSecond)
                }
            content()
        }
        .frame(width: contentWidth, height: trackHeight, alignment: .leading)
        .coordinateSpace(name: "track")
    }
}

// MARK: - Ruler

struct RulerView: View {
    let duration: Double
    let pixelsPerSecond: Double
    let onScrub: (Double) -> Void

    var body: some View {
        Canvas { context, size in
            let step = tickStep
            var t = 0.0
            while t <= duration + 0.001 {
                let x = t * pixelsPerSecond
                let major = Int((t / step).rounded()) % 5 == 0
                let path = Path { p in
                    p.move(to: CGPoint(x: x, y: size.height))
                    p.addLine(to: CGPoint(x: x, y: size.height - (major ? 10 : 5)))
                }
                context.stroke(path, with: .color(.secondary.opacity(major ? 0.8 : 0.4)), lineWidth: 1)
                if major {
                    context.draw(Text(formatTime(t)).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary),
                                 at: CGPoint(x: x + 3, y: 2), anchor: .topLeading)
                }
                t += step
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            onScrub(max(0, value.location.x / pixelsPerSecond))
        })
    }

    /// Seconds between minor ticks, so that ticks stay ~12px+ apart.
    private var tickStep: Double {
        let candidates: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 30, 60]
        return candidates.first { $0 * pixelsPerSecond >= 12 } ?? 60
    }
}

// MARK: - Segment block

struct SegmentBlock: View {
    enum Style { case solid, hatched }
    private enum DragMode { case move, start, end }

    let span: TimeSpan
    let pixelsPerSecond: Double
    let duration: Double
    let color: Color
    let label: String
    let style: Style
    let isSelected: Bool
    let onSelect: () -> Void
    let onChange: (TimeSpan) -> Void
    let onDelete: () -> Void

    @State private var origin: TimeSpan?
    @State private var mode: DragMode = .move

    private let handle: CGFloat = 7

    var body: some View {
        let width = max(6, span.duration * pixelsPerSecond)
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(style == .hatched ? color.opacity(0.35) : color.opacity(isSelected ? 0.95 : 0.75))
            if style == .hatched {
                HatchPattern().stroke(color.opacity(0.8), lineWidth: 1)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isSelected ? Color.white : color.opacity(0.9), lineWidth: isSelected ? 2 : 1)
            HStack(spacing: 0) {
                handleBar
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                handleBar
            }
        }
        .frame(width: width, height: 26)
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .gesture(drag(width: width))
        .contextMenu {
            Button("Delete", role: .destructive, action: onDelete)
        }
        .help("Drag to move, drag the edges to resize")
        .offset(x: span.start * pixelsPerSecond)
    }

    private var handleBar: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(.white.opacity(0.7))
            .frame(width: 2, height: 12)
            .padding(.horizontal, 2)
    }

    private func drag(width: CGFloat) -> some Gesture {
        // Measured in the track's coordinate space, which doesn't move while dragging.
        DragGesture(minimumDistance: 2, coordinateSpace: .named("track"))
            .onChanged { value in
                if origin == nil {
                    origin = span
                    let x = value.startLocation.x - span.start * pixelsPerSecond
                    mode = x < handle ? .start : (x > width - handle ? .end : .move)
                    onSelect()
                }
                guard let origin else { return }
                let dt = value.translation.width / pixelsPerSecond
                var s = origin
                switch mode {
                case .move:
                    let d = min(max(dt, -origin.start), duration - origin.end)
                    s.start += d; s.end += d
                case .start:
                    s.start = min(max(0, origin.start + dt), origin.end - 0.1)
                case .end:
                    s.end = max(min(duration, origin.end + dt), origin.start + 0.1)
                }
                onChange(s)
            }
            .onEnded { _ in origin = nil }
    }
}

struct HatchPattern: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        var x = -rect.height
        while x < rect.width {
            p.move(to: CGPoint(x: x, y: rect.height))
            p.addLine(to: CGPoint(x: x + rect.height, y: 0))
            x += 7
        }
        return p
    }
}

import SwiftUI
import CadKernel

/// ROADMAP.md Phase U3: the Smart menu (UI design doc SS3/SS4) -- the tools
/// that fit the current selection, best first, with "More" for every other
/// valid tool. Ranking is `ToolRegistry`'s (priority plus how often this user
/// picks each tool), the same table the rail reads.
///
/// It sits at an edge of the canvas, not beside the selection: placed 36pt
/// under the selection it covered the model exactly where the next tap went
/// (a second tap on a face pressed "Sketch"). Bottom centre as in the doc's
/// screen-anatomy sketch with the floating panel (iPad); top centre with the
/// bottom sheet (iPhone), which owns the bottom edge.
struct SmartMenu: View {
    @ObservedObject var model: AppModel
    /// The free canvas area; the menu stays inside it.
    let free: CGRect
    /// At the top of the free area rather than the bottom -- where the bottom
    /// edge belongs to the iPhone tool sheet. Stacked above that sheet the menu
    /// landed across the middle of a 393pt-tall landscape screen, on the model.
    var atTop = false
    /// Where it may be dragged to (`movablePanel`).
    var bounds: CGRect = .null
    @State private var menuWidth: CGFloat = 300
    /// Compact width (a landscape iPhone): icons only, the names in each
    /// tool's long-press help (HANDOFF 6.5.11).
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var iconsOnly: Bool { sizeClass == .compact }

    static let height: CGFloat = 40

    var body: some View {
        let suggested = model.suggestedTools
        let shown = suggested.shown.filter { AppModel.implementedTools.contains($0.id) }
        let more = suggested.more.filter { AppModel.implementedTools.contains($0.id) }
        if !model.selection.isEmpty, !model.interaction.isDraggingHandle, !(shown.isEmpty && more.isEmpty) {
            HStack(spacing: 2) {
                PanelGrip(vertical: true, id: "smartMenu.grip")
                if let label = model.selectionLabel {
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.muted)
                        .lineLimit(1)
                        .padding(.leading, 10).padding(.trailing, 4)
                }
                ForEach(shown) { tool in
                    Button { ToolHelpGate.run { model.invoke(tool.id) } } label: {
                        Label(tool.title, systemImage: tool.icon)
                            .labelStyle(SmartMenuLabelStyle(iconsOnly: iconsOnly))
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, iconsOnly ? 10 : 8).frame(height: Self.height - 8)
                            .foregroundStyle(model.activeTool == tool.id ? Color.white : Color.primary)
                            .background(model.activeTool == tool.id ? Color.accentColor : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.title)
                    .accessibilityIdentifier("smart.\(tool.id.rawValue)")
                    .toolHelp(tool.id, hotkeys: model.hotkeyMap)
                }
                if !more.isEmpty {
                    Menu {
                        ForEach(more) { tool in
                            Button { model.invoke(tool.id) } label: { Label(tool.title, systemImage: tool.icon) }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                            .labelStyle(SmartMenuLabelStyle(iconsOnly: iconsOnly))
                            .font(.caption)
                            .padding(.horizontal, 8).frame(height: Self.height - 8)
                    }
                    .accessibilityIdentifier("smart.more")
                }
            }
            .padding(4)
            .fixedSize()
            .chromeCapsule()
            .shadow(radius: 4)
            .background(GeometryReader { g in Color.clear.onAppear { menuWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in menuWidth = w } })
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("smartMenu")
            .movablePanel("smartMenu", at: position, size: CGSize(width: menuWidth, height: Self.height),
                          in: bounds.isNull ? free : bounds)
            .animation(.easeOut(duration: 0.12), value: position)
        }
    }

    private var position: CGPoint {
        // Held open with the Pencil (HANDOFF 6.7): just above the tip, inside the canvas.
        if let tip = model.smartMenuAnchor {
            let half = menuWidth / 2
            return CGPoint(x: min(max(tip.x, free.minX + half), max(free.minX + half, free.maxX - half)),
                           y: min(max(tip.y - 50, free.minY + Self.height / 2), free.maxY - Self.height / 2))
        }
        return CGPoint(x: free.midX, y: atTop ? free.minY + Self.height / 2 : free.maxY - Self.height / 2 - 4)
    }
}

private struct SmartMenuLabelStyle: LabelStyle {
    let iconsOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        if iconsOnly {
            configuration.icon.font(.system(size: 15))
        } else {
            Label(configuration)
        }
    }
}

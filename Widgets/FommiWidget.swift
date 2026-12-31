import SwiftUI
import WidgetKit

@main
struct FommiWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetCatalog.kind, intent: ComputerIntent.self,
                               provider: ComputerProvider()) { entry in
            ComputerWidgetView(entry: entry)
        }
        .configurationDisplayName("Fommi computers")
        .description("Open a saved computer in Fommi.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct ComputerProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ComputerEntry {
        ComputerEntry(configuration: ComputerIntent(), family: context.family, catalog: nil)
    }

    func snapshot(for configuration: ComputerIntent, in context: Context) async -> ComputerEntry {
        ComputerEntry(configuration: configuration, family: context.family, catalog: WidgetKeychain.read())
    }

    func timeline(for configuration: ComputerIntent, in context: Context) async -> Timeline<ComputerEntry> {
        let entry = await snapshot(for: configuration, in: context)
        // The app reloads changes. Retry an empty timeline after a possible device lock.
        let policy: TimelineReloadPolicy = entry.computers.isEmpty
            ? .after(entry.date.addingTimeInterval(1800)) : .never
        return Timeline(entries: [entry], policy: policy)
    }
}

private struct ComputerWidgetView: View {
    let entry: ComputerEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var rendering

    private var accent: Color { scheme == .dark ? .leaf : .pine }
    private var single: Bool { entry.computers.count <= 1 }
    private var heading: LocalizedStringKey {
        switch entry.mode {
        case .automatic: "Recent first"
        case .last: "Last connected"
        case .custom: "Custom"
        }
    }

    var body: some View {
        Group {
            if single {
                Button(intent: ConnectComputer(entry.destination)) { content.contentShape(Rectangle()) }
            } else {
                content
            }
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .containerBackground(for: .widget) {
            let dark = scheme == .dark
            LinearGradient(colors: dark ? [Color(red: 0.11, green: 0.22, blue: 0.21),
                                            Color(red: 0.065, green: 0.092, blue: 0.098)] :
                                [Color(red: 0.85, green: 0.96, blue: 0.92),
                                 Color(red: 0.973, green: 0.984, blue: 0.98)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var content: some View {
        VStack(spacing: 6) {
            if typeSize < .xxLarge || (single && family != .systemSmall) {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.connected.to.line.below").widgetAccentable()
                    Text(verbatim: "Fommi").fontWeight(.bold)
                    Spacer(minLength: 2)
                    if family != .systemSmall {
                        Text(heading).fontWeight(.medium)
                    }
                    Image(systemName: "arrow.up.right").fontWeight(.semibold)
                }
                .font(.caption).foregroundStyle(accent).lineLimit(1).accessibilityHidden(true)
            }
            if entry.computers.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: entry.fallback == .last ? "clock.arrow.circlepath" : "desktopcomputer")
                        .font(.largeTitle).foregroundStyle(accent).widgetAccentable()
                    Text(entry.fallback == .last ? LocalizedStringKey("Last connected") : "Open Fommi")
                        .font(.headline).multilineTextAlignment(.center).minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            } else if let computer = entry.computers.first, single {
                tile(computer, horizontal: family == .systemMedium)
            } else {
                grid
            }
        }
    }

    private var grid: some View {
        let horizontal = typeSize >= .xxLarge
        let columns = horizontal ? 1 : min(entry.computers.count, family == .systemLarge ? 2 : 3)
        let rows = (entry.computers.count + columns - 1) / columns
        return VStack(spacing: horizontal ? 2 : 6) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(entry.computers.dropFirst(row * columns).prefix(columns)) { computer in
                        Button(intent: ConnectComputer(.computer(computer.id))) {
                            tile(computer, horizontal: horizontal)
                        }
                    }
                }
            }
        }
    }

    private func tile(_ computer: WidgetComputer, horizontal: Bool) -> some View {
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(spacing: 4))
        return layout {
            Group {
                if rendering == .fullColor {
                    ComputerArt(kind: computer.kind)
                } else {
                    Image(systemName: computer.symbol).resizable().scaledToFit().widgetAccentable()
                }
            }
            .aspectRatio(1.45, contentMode: .fit)
            .frame(minWidth: horizontal ? 32 : nil, maxWidth: single ? 112 : horizontal ? 42 : 68,
                   maxHeight: single ? 82 : horizontal ? 28 : 48)
            .accessibilityHidden(true)
            Text(verbatim: computer.title)
                .font(single ? .headline : .subheadline.weight(.semibold))
                .multilineTextAlignment(horizontal ? .leading : .center)
                .lineLimit(horizontal ? 1 : 2).truncationMode(.middle)
                .minimumScaleFactor(0.78).layoutPriority(1)
            if horizontal { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 5).padding(.vertical, single ? 0 : 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(single ? 0 : scheme == .dark ? 0.07 : 0.62),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: computer.title))
        .accessibilityHint("Open in Fommi")
        .privacySensitive()
    }
}

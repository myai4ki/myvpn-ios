import SwiftUI

// MARK: - Chumpy Expressive Theme Helpers

enum AppPalette {
    static func background(for mode: ThemeMode, scheme: ColorScheme) -> Color {
        if mode == .amoled && scheme == .dark {
            return .black
        }
        return scheme == .dark
            ? Color(red: 0x11 / 255, green: 0x13 / 255, blue: 0x18 / 255)
            : Color(red: 0xF5 / 255, green: 0xF7 / 255, blue: 0xFC / 255)
    }

    static func card(for mode: ThemeMode, scheme: ColorScheme) -> Color {
        if mode == .amoled && scheme == .dark {
            return Color(red: 0x10 / 255, green: 0x12 / 255, blue: 0x16 / 255)
        }
        return scheme == .dark
            ? Color(red: 0x1B / 255, green: 0x1E / 255, blue: 0x26 / 255)
            : Color.white
    }

    static func elevatedCard(for mode: ThemeMode, scheme: ColorScheme) -> Color {
        if mode == .amoled && scheme == .dark {
            return Color(red: 0x18 / 255, green: 0x1B / 255, blue: 0x22 / 255)
        }
        return scheme == .dark
            ? Color(red: 0x24 / 255, green: 0x28 / 255, blue: 0x33 / 255)
            : Color(red: 0xEC / 255, green: 0xF1 / 255, blue: 0xF9 / 255)
    }

    static func pingColor(_ ms: Int?) -> Color {
        guard let ms else { return .secondary }
        if ms < 120 { return Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255) }
        if ms < 300 { return Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255) }
        return Color(red: 0xEF / 255, green: 0x44 / 255, blue: 0x44 / 255)
    }
}

enum AppTab: Int, CaseIterable, Identifiable {
    case home
    case servers
    case stats
    case settings

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "Главная"
        case .servers: return "Серверы"
        case .stats: return "Статистика"
        case .settings: return "Настройки"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .servers: return "server.rack"
        case .stats: return "chart.bar"
        case .settings: return "gearshape"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: return "house.fill"
        case .servers: return "server.rack"
        case .stats: return "chart.bar.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: AppTab = .home

    var body: some View {
        ZStack(alignment: .bottom) {
            AppPalette.background(for: store.settings.themeMode, scheme: colorScheme)
                .ignoresSafeArea()

            Group {
                switch selectedTab {
                case .home:
                    HomeView(onOpenServers: { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selectedTab = .servers } })
                case .servers:
                    ServersView()
                case .stats:
                    StatsView()
                case .settings:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Toast Banner
            if let banner = store.statusBanner {
                Text(banner)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                    .padding(.bottom, 86)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
            }

            // Chumpy-style Floating Bottom Pill Bar
            FloatingTabBar(selectedTab: $selectedTab, accent: store.settings.accent.color, themeMode: store.settings.themeMode)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .zIndex(10)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: store.statusBanner)
    }
}

struct FloatingTabBar: View {
    @Binding var selectedTab: AppTab
    let accent: Color
    let themeMode: ThemeMode
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var pillNamespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        selectedTab = tab
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isSelected ? tab.selectedIcon : tab.icon)
                            .font(.system(size: 16, weight: .semibold))
                        if isSelected {
                            Text(tab.title)
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                    .foregroundStyle(isSelected ? (accent == .primary ? (colorScheme == .dark ? .black : .white) : .white) : .secondary)
                    .padding(.horizontal, isSelected ? 16 : 14)
                    .padding(.vertical, 12)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(accent)
                                .matchedGeometryEffect(id: "activePill", in: pillNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
            }
        }
        .padding(6)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .fill(AppPalette.card(for: themeMode, scheme: colorScheme).opacity(0.65))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 18, y: 8)
        }
    }
}

struct PillBadge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct InfoChip: View {
    let icon: String
    let text: String
    var tint: Color = .primary
    var action: (() -> Void)? = nil

    var body: some View {
        let content = HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))

        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }
}

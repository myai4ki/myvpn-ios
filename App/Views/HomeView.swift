import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.colorScheme) private var colorScheme

    let onOpenServers: () -> Void
    @State private var pulse = false
    @State private var showAddSheet = false

    private var accent: Color { store.settings.accent.color }
    private var selected: ServerProfile? { store.selectedProfile }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 22) {
                // Header
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppBrand.displayName)
                            .font(.title2.weight(.bold))
                        Text(greeting)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .background(AppPalette.card(for: store.settings.themeMode, scheme: colorScheme), in: Circle())
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Добавить подписку или сервер")
                }
                .padding(.top, 12)

                // Routing Mode Pill
                HStack(spacing: 6) {
                    Text(store.settings.customRouting.enabled ? "🛠" : store.settings.routingMode.flag)
                        .font(.caption)
                    Text(store.settings.customRouting.enabled ? "Своя маршрутизация" : store.settings.routingMode.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(AppPalette.elevatedCard(for: store.settings.themeMode, scheme: colorScheme), in: Capsule())

                // Expressive Connect Orb
                connectOrb
                    .padding(.vertical, 14)

                // State & Timer
                VStack(spacing: 6) {
                    Text(vpn.phase.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(vpn.phase.isActive ? accent : .primary)

                    if let start = vpn.connectedAt, vpn.phase.isActive {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(TrafficFormat.duration(context.date.timeIntervalSince(start)))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } else if let selected {
                        Text(selected.type.displayName + (selected.securityBadge.map { " · \($0)" } ?? ""))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Добавьте подписку или сервер")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                // Live Info Chips
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                    InfoChip(
                        icon: "speedometer",
                        text: selected?.testDelayMillis.map { "\($0) мс" } ?? "— мс",
                        tint: AppPalette.pingColor(selected?.testDelayMillis),
                        action: {
                            if let id = selected?.id {
                                Task { await store.pingProfile(id) }
                            }
                        }
                    )

                    InfoChip(
                        icon: store.settings.hideIP ? "eye.slash" : "globe",
                        text: store.settings.hideIP ? "Скрыт" : (vpn.exitIP ?? "—"),
                        tint: accent,
                        action: {
                            store.updateSettings { $0.hideIP.toggle() }
                        }
                    )

                    if vpn.phase.isActive {
                        InfoChip(
                            icon: "arrow.down",
                            text: TrafficFormat.speed(vpn.downloadSpeedBytesPerSec),
                            tint: Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255)
                        )
                        InfoChip(
                            icon: "arrow.up",
                            text: TrafficFormat.speed(vpn.uploadSpeedBytesPerSec),
                            tint: accent
                        )
                    }
                }

                // Error Card
                if let error = vpn.lastError {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.body)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Ошибка подключения")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            vpn.clearError()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.red.opacity(0.25), lineWidth: 1))
                }

                // Selected Server Card
                serverCard

                Spacer(minLength: 96)
            }
            .padding(.horizontal, 20)
        }
        .sheet(isPresented: $showAddSheet) {
            AddConfigSheet()
        }
        .onAppear {
            pulse = true
        }
    }

    private var connectOrb: some View {
        let isActive = vpn.phase.isActive
        let isBusy = vpn.phase.isBusy

        return ZStack {
            // Outer breathing rings when connected
            Circle()
                .stroke(accent.opacity(isActive ? 0.16 : 0.08), lineWidth: 2)
                .frame(width: 224, height: 224)
                .scaleEffect(isActive && pulse ? 1.08 : 0.96)
                .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: pulse)
                .animation(.easeInOut(duration: 0.4), value: isActive)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accent.opacity(isActive ? 0.34 : 0.12),
                            accent.opacity(0.01),
                        ],
                        center: .center,
                        startRadius: 50,
                        endRadius: 118
                    )
                )
                .frame(width: 236, height: 236)

            // Main tactile Orb button
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                Task {
                    await vpn.toggleConnection(
                        profile: selected,
                        allProfiles: store.profiles,
                        settings: store.settings
                    )
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            isActive
                                ? LinearGradient(
                                    colors: [accent, accent.opacity(0.82)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                : LinearGradient(
                                    colors: [
                                        AppPalette.card(for: store.settings.themeMode, scheme: colorScheme),
                                        AppPalette.elevatedCard(for: store.settings.themeMode, scheme: colorScheme),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                        )
                        .frame(width: 164, height: 164)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isActive ? Color.white.opacity(0.28) : Color.primary.opacity(0.07),
                                    lineWidth: 1.5
                                )
                        )
                        .shadow(
                            color: isActive ? accent.opacity(0.45) : .black.opacity(colorScheme == .dark ? 0.35 : 0.08),
                            radius: isActive ? 28 : 16,
                            y: isActive ? 12 : 8
                        )

                    if isBusy {
                        ProgressView()
                            .scaleEffect(1.6)
                            .tint(isActive ? .white : accent)
                    } else {
                        Image(systemName: "power")
                            .font(.system(size: 56, weight: .semibold))
                            .foregroundStyle(isActive ? .white : accent)
                    }
                }
            }
            .buttonStyle(OrbPressStyle())
            .accessibilityLabel(isActive ? "Отключиться" : "Подключиться")
        }
    }

    private var serverCard: some View {
        Button {
            if selected == nil {
                showAddSheet = true
            } else {
                onOpenServers()
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .frame(width: 48, height: 48)
                    if let flag = selected?.leadingFlag {
                        Text(flag)
                            .font(.title2)
                    } else {
                        Image(systemName: selected == nil ? "plus.circle" : "globe")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    if let selected {
                        Text(selected.leadingFlag != nil && !selected.remarksWithoutLeadingFlag.isEmpty
                             ? selected.remarksWithoutLeadingFlag
                             : selected.displayLabel(maskAddresses: store.settings.maskAddresses))
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            PillBadge(text: selected.type.shortBadge, color: accent)
                            if let sec = selected.securityBadge {
                                PillBadge(text: sec, color: .secondary)
                            }
                            if let transport = selected.transportBadge {
                                PillBadge(text: transport, color: .secondary)
                            }
                        }
                    } else {
                        Text("Нет выбранного сервера")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("Нажмите, чтобы добавить подписку или ключ")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(
                AppPalette.card(for: store.settings.themeMode, scheme: colorScheme),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        case 18..<23: return "Добрый вечер"
        default: return "Доброй ночи"
        }
    }
}

private struct OrbPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

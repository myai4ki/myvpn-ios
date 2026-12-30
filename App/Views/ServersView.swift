import SwiftUI

struct ServersView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var searchText = ""
    @State private var showAddSheet = false
    @State private var showSubPicker = false
    @State private var showConcealed = false

    private var accent: Color { store.settings.accent.color }

    private var filteredProfiles: [ServerProfile] {
        store.profiles(
            for: store.selectedSubscriptionFilterID,
            search: searchText,
            includeConcealed: showConcealed
        )
    }

    private var concealedCount: Int {
        store.profiles(
            for: store.selectedSubscriptionFilterID,
            includeConcealed: true
        ).filter(\.concealed).count
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    // Subscription card / switcher
                    subscriptionHeaderCard

                    // Search + Sort Chips
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Поиск сервера", text: $searchText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !searchText.isEmpty {
                                Button { searchText = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(AppPalette.card(for: store.settings.themeMode, scheme: colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ServerSortOption.allCases) { opt in
                                let active = store.settings.serverSort == opt
                                Button {
                                    store.updateSettings { $0.serverSort = opt }
                                } label: {
                                    Text(opt.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(active ? .white : .secondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            active ? accent : AppPalette.card(for: store.settings.themeMode, scheme: colorScheme),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            if concealedCount > 0 {
                                Button {
                                    showConcealed.toggle()
                                } label: {
                                    Label(showConcealed ? "Скрыть (\(concealedCount))" : "Скрытые: \(concealedCount)", systemImage: showConcealed ? "eye.slash" : "eye")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(AppPalette.card(for: store.settings.themeMode, scheme: colorScheme), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Server list
                    if filteredProfiles.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "tray")
                                .font(.system(size: 38))
                                .foregroundStyle(.tertiary)
                            Text("Нет серверов")
                                .font(.headline)
                            Text("Добавьте подписку, вставьте ссылку или отсканируйте QR-код.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button {
                                showAddSheet = true
                            } label: {
                                Label("Добавить", systemImage: "plus")
                            }
                            .buttonStyle(.borderedProminent)
                            .padding(.top, 4)
                        }
                        .padding(.vertical, 48)
                        .padding(.horizontal, 24)
                    } else {
                        LazyVStack(spacing: store.settings.compactServerList ? 6 : 10) {
                            ForEach(filteredProfiles) { profile in
                                ServerRowCard(
                                    profile: profile,
                                    isSelected: store.selectedProfile?.id == profile.id,
                                    compact: store.settings.compactServerList,
                                    maskAddresses: store.settings.maskAddresses,
                                    accent: accent,
                                    themeMode: store.settings.themeMode,
                                    onSelect: {
                                        store.selectProfile(profile.id)
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        if vpn.phase.isActive {
                                            Task {
                                                await vpn.connect(profile: profile, allProfiles: store.profiles, settings: store.settings)
                                            }
                                        }
                                    },
                                    onPing: {
                                        Task { await store.pingProfile(profile.id) }
                                    },
                                    onPin: {
                                        store.togglePinProfile(profile.id)
                                    },
                                    onHide: {
                                        store.toggleConcealProfile(profile.id)
                                    },
                                    onCopy: {
                                        if let link = profile.sourceLink {
                                            UIPasteboard.general.string = link
                                            store.showBanner("Ссылка скопирована")
                                        }
                                    },
                                    onDelete: {
                                        store.deleteProfile(profile.id)
                                    }
                                )
                            }
                        }
                    }

                    Spacer(minLength: 96)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .refreshable {
                await store.pingAll(subscriptionID: store.selectedSubscriptionFilterID)
            }
            .background(AppPalette.background(for: store.settings.themeMode, scheme: colorScheme))
            .navigationTitle("Серверы")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 10) {
                        Button {
                            Task { await store.pingAll(subscriptionID: store.selectedSubscriptionFilterID) }
                        } label: {
                            if store.isPinging {
                                ProgressView()
                            } else {
                                Image(systemName: "speedometer")
                            }
                        }
                        .accessibilityLabel("Замерить пинг всех серверов")

                        Button {
                            showAddSheet = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Добавить")
                    }
                }
            }
            .sheet(isPresented: $showAddSheet) {
                AddConfigSheet()
            }
        }
    }

    private var subscriptionHeaderCard: some View {
        let currentSub: Subscription? = {
            guard let id = store.selectedSubscriptionFilterID, id != Subscription.standaloneID else { return nil }
            return store.subscriptions.first(where: { $0.id == id })
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                // Avatar from `profile-logo` header
                Group {
                    if let logo = currentSub?.logoURL, let url = URL(string: logo) {
                        AsyncImage(url: url) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "server.rack").foregroundStyle(accent)
                        }
                    } else {
                        Image(systemName: store.selectedSubscriptionFilterID == Subscription.standaloneID ? "key.fill" : "square.stack.3d.up.fill")
                            .foregroundStyle(accent)
                    }
                }
                .frame(width: 42, height: 42)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        store.selectedSubscriptionFilterID == Subscription.standaloneID
                            ? "Отдельные конфиги"
                            : (currentSub?.displayName ?? "Все серверы")
                    )
                    .font(.headline)
                    .lineLimit(1)

                    Text("Серверов: \(filteredProfiles.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let sub = currentSub {
                    Button {
                        Task { _ = await store.refreshSubscription(id: sub.id) }
                    } label: {
                        if store.isRefreshingSubscription {
                            ProgressView()
                                .frame(width: 34, height: 34)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 34, height: 34)
                                .background(AppPalette.elevatedCard(for: store.settings.themeMode, scheme: colorScheme), in: Circle())
                        }
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                        showSubPicker.toggle()
                    }
                } label: {
                    Image(systemName: showSubPicker ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(AppPalette.elevatedCard(for: store.settings.themeMode, scheme: colorScheme), in: Circle())
                }
                .buttonStyle(.plain)
            }

            // Traffic bar & expiry if viewing a subscription with metadata
            if let sub = currentSub {
                if let fraction = sub.usageFraction {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: fraction)
                            .tint(fraction > 0.9 ? .red : accent)
                        HStack {
                            Text("\(TrafficFormat.bytes(sub.usedBytes)) / \(TrafficFormat.bytes(sub.totalBytes))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            if sub.isExpired {
                                PillBadge(text: "Истекла", color: .red)
                            } else if let days = sub.daysRemaining {
                                Text("Осталось \(days) дн.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if sub.isExpired {
                    PillBadge(text: "Истекла", color: .red)
                } else if let days = sub.daysRemaining {
                    Text("Осталось \(days) дн. · безлимит")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if let announce = sub.announcement, !announce.isEmpty {
                    Text(announce)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppPalette.elevatedCard(for: store.settings.themeMode, scheme: colorScheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let err = sub.lastError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if sub.supportURL != nil || sub.webPageURL != nil {
                    HStack(spacing: 10) {
                        if let web = sub.webPageURL, let url = URL(string: web) {
                            Link(destination: url) {
                                Label("Личный кабинет", systemImage: "safari")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        if let support = sub.supportURL, let url = URL(string: support) {
                            Link(destination: url) {
                                Label("Поддержка", systemImage: "message")
                                    .font(.caption.weight(.medium))
                            }
                        }
                    }
                }
            }

            // Expandable subscription switcher
            if showSubPicker {
                Divider()
                VStack(spacing: 6) {
                    subOptionRow(title: "Все серверы", icon: "square.stack.3d.up", id: nil, deleteAction: nil)
                    subOptionRow(title: "Отдельные конфиги", icon: "key", id: Subscription.standaloneID, deleteAction: nil)
                    ForEach(store.subscriptions) { sub in
                        subOptionRow(
                            title: sub.displayName,
                            icon: "link",
                            id: sub.id,
                            deleteAction: { store.deleteSubscription(sub.id) }
                        )
                    }
                }
            }
        }
        .padding(14)
        .background(
            AppPalette.card(for: store.settings.themeMode, scheme: colorScheme),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private func subOptionRow(title: String, icon: String, id: String?, deleteAction: (() -> Void)?) -> some View {
        let active = store.selectedSubscriptionFilterID == id
        return HStack {
            Button {
                store.selectedSubscriptionFilterID = id
                withAnimation { showSubPicker = false }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .foregroundStyle(active ? accent : .secondary)
                        .frame(width: 22)
                    Text(title)
                        .font(.subheadline.weight(active ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    if active {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(accent)
                    }
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)

            if let deleteAction {
                Button(role: .destructive, action: deleteAction) {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.8))
                        .padding(.leading, 8)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct ServerRowCard: View {
    let profile: ServerProfile
    let isSelected: Bool
    let compact: Bool
    let maskAddresses: Bool
    let accent: Color
    let themeMode: ThemeMode
    let onSelect: () -> Void
    let onPing: () -> Void
    let onPin: () -> Void
    let onHide: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                // Flag / Protocol Icon
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? accent.opacity(0.18) : AppPalette.elevatedCard(for: themeMode, scheme: colorScheme))
                        .frame(width: compact ? 34 : 42, height: compact ? 34 : 42)
                    if let flag = profile.leadingFlag {
                        Text(flag).font(compact ? .body : .title3)
                    } else {
                        Image(systemName: profile.type == .balancer ? "arrow.triangle.branch" : "globe")
                            .font(compact ? .caption : .subheadline)
                            .foregroundStyle(isSelected ? accent : .secondary)
                    }
                }

                VStack(alignment: .leading, spacing: compact ? 1 : 4) {
                    HStack(spacing: 5) {
                        if profile.pinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(accent)
                        }
                        Text(profile.leadingFlag != nil && !profile.remarksWithoutLeadingFlag.isEmpty
                             ? profile.remarksWithoutLeadingFlag
                             : profile.displayLabel(maskAddresses: maskAddresses))
                            .font(compact ? .subheadline.weight(.medium) : .subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    if !compact {
                        HStack(spacing: 5) {
                            PillBadge(text: profile.type.shortBadge, color: isSelected ? accent : .secondary)
                            if let sec = profile.securityBadge {
                                PillBadge(text: sec, color: .secondary)
                            }
                            if let tr = profile.transportBadge {
                                PillBadge(text: tr, color: .secondary)
                            }
                            Text(profile.endpointLabel(maskAddresses: maskAddresses))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 8)

                // Ping badge
                Text(profile.testDelayMillis.map { "\($0) мс" } ?? "—")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AppPalette.pingColor(profile.testDelayMillis))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 9 : 12)
            .background(
                AppPalette.card(for: themeMode, scheme: colorScheme),
                in: RoundedRectangle(cornerRadius: compact ? 14 : 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 14 : 18, style: .continuous)
                    .strokeBorder(isSelected ? accent : Color.primary.opacity(0.05), lineWidth: isSelected ? 1.8 : 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(profile.concealed ? 0.55 : 1.0)
        .contextMenu {
            Button(action: onPing) {
                Label("Замерить пинг", systemImage: "speedometer")
            }
            Button(action: onPin) {
                Label(profile.pinned ? "Открепить" : "Закрепить", systemImage: profile.pinned ? "pin.slash" : "pin")
            }
            if profile.sourceLink != nil {
                Button(action: onCopy) {
                    Label("Копировать ссылку", systemImage: "doc.on.doc")
                }
            }
            Button(action: onHide) {
                Label(profile.concealed ? "Показать" : "Скрыть", systemImage: profile.concealed ? "eye" : "eye.slash")
            }
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label("Удалить", systemImage: "trash")
            }
        }
    }
}

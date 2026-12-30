import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            Form {
                // Appearance
                Section("Внешний вид") {
                    Picker("Тема", selection: Binding(
                        get: { store.settings.themeMode },
                        set: { mode in store.updateSettings { $0.themeMode = mode } }
                    )) {
                        ForEach(ThemeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Акцентный цвет")
                            .font(.subheadline)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(AccentPreset.allCases) { preset in
                                    let selected = store.settings.accent == preset
                                    Button {
                                        store.updateSettings { $0.accent = preset }
                                    } label: {
                                        ZStack {
                                            Circle()
                                                .fill(preset.color)
                                                .frame(width: 32, height: 32)
                                            if selected {
                                                Image(systemName: "checkmark")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundStyle(preset == .mono && colorScheme == .dark ? .black : .white)
                                            }
                                        }
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.primary.opacity(selected ? 0.35 : 0.1), lineWidth: selected ? 2 : 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(preset.title)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Toggle("Компактный список серверов", isOn: Binding(
                        get: { store.settings.compactServerList },
                        set: { v in store.updateSettings { $0.compactServerList = v } }
                    ))
                    Toggle("Скрывать адреса серверов", isOn: Binding(
                        get: { store.settings.maskAddresses },
                        set: { v in store.updateSettings { $0.maskAddresses = v } }
                    ))
                    Toggle("Тактильный отклик", isOn: Binding(
                        get: { store.settings.hapticFeedback },
                        set: { v in store.updateSettings { $0.hapticFeedback = v } }
                    ))
                }

                // Connection & Routing
                Section("Подключение и маршрутизация") {
                    Picker("Режим маршрутизации", selection: Binding(
                        get: { store.settings.routingMode },
                        set: { v in store.updateSettings { $0.routingMode = v } }
                    )) {
                        ForEach(RoutingMode.allCases) { mode in
                            Text("\(mode.flag) \(mode.title)").tag(mode)
                        }
                    }
                    .disabled(store.settings.customRouting.enabled)

                    NavigationLink {
                        CustomRoutingView()
                    } label: {
                        HStack {
                            Text("Своя маршрутизация")
                            Spacer()
                            Text(store.settings.customRouting.enabled ? "Вкл" : "Выкл")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("Обход локальной сети (LAN)", isOn: Binding(
                        get: { store.settings.bypassLAN },
                        set: { v in store.updateSettings { $0.bypassLAN = v } }
                    ))
                    Toggle("Блокировать QUIC (UDP 443)", isOn: Binding(
                        get: { store.settings.blockQUIC },
                        set: { v in store.updateSettings { $0.blockQUIC = v } }
                    ))

                    HStack {
                        Text("URL проверки пинга")
                        Spacer()
                        TextField("https://...", text: Binding(
                            get: { store.settings.testURL },
                            set: { v in store.updateSettings { $0.testURL = v } }
                        ))
                        .multilineTextAlignment(.trailing)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }

                    Button {
                        Task { await store.downloadGeoAssets() }
                    } label: {
                        HStack {
                            Label("Базы geoip и geosite", systemImage: "arrow.down.doc")
                            Spacer()
                            if let progress = store.geoDownloadProgress {
                                ProgressView(value: progress)
                                    .frame(width: 72)
                            } else {
                                Text(store.geoAssetsReady ? "Готово" : "Скачать")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(store.geoAssetsReady ? Color.green : store.settings.accent.color)
                            }
                        }
                    }
                    .disabled(store.geoDownloadProgress != nil)
                }

                // Subscription Spoofing (Happ / INCY)
                Section("Заголовки подписок") {
                    Picker("Режим совместимости", selection: Binding(
                        get: { store.settings.spoofMode },
                        set: { v in store.updateSettings { $0.spoofMode = v } }
                    )) {
                        ForEach(SpoofMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Toggle("Отправлять HWID", isOn: Binding(
                        get: { store.settings.sendHwid },
                        set: { v in store.updateSettings { $0.sendHwid = v } }
                    ))

                    Button("Сгенерировать новый ID и HWID") {
                        store.updateSettings {
                            $0.happUserId = HappSpoof.randomUserId()
                            $0.happHwid = HappSpoof.randomHwid()
                        }
                        store.showBanner("Идентификатор обновлён")
                    }
                }

                // About
                Section("О приложении") {
                    LabeledContent("Приложение", value: "\(AppBrand.displayName) \(AppBrand.version) (\(AppBrand.buildNumber))")
                    LabeledContent("Xray-core", value: vpn.coreVersion)
                    LabeledContent("URL-схема", value: "\(AppBrand.urlScheme)://add/…")
                    LabeledContent("Вдохновлено", value: "Chumpy (MIT)")
                }

                // Extra bottom padding so FloatingTabBar never overlaps last row
                Section {
                    Color.clear.frame(height: 68)
                        .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.background(for: store.settings.themeMode, scheme: colorScheme))
            .navigationTitle("Настройки")
        }
    }
}

struct CustomRoutingView: View {
    @EnvironmentObject private var store: DataStore

    var body: some View {
        Form {
            Section {
                Toggle("Включить свои правила", isOn: Binding(
                    get: { store.settings.customRouting.enabled },
                    set: { v in store.updateSettings { $0.customRouting.enabled = v } }
                ))
            } footer: {
                Text("Когда включено, региональные пресеты и правила подписки игнорируются. Трафик без совпадений всегда идёт через VPN.")
            }

            Section("Порядок и списки") {
                ForEach(store.settings.customRouting.stageOrder) { stage in
                    VStack(alignment: .leading, spacing: 6) {
                        Label(stage.title, systemImage: stage.icon)
                            .font(.subheadline.weight(.semibold))
                        TextEditor(text: Binding(
                            get: { store.settings.customRouting.entries(for: stage).joined(separator: "\n") },
                            set: { text in
                                let lines = text.components(separatedBy: .newlines)
                                store.updateSettings { $0.customRouting.setEntries(lines, for: stage) }
                            }
                        ))
                        .font(.caption.monospaced())
                        .frame(minHeight: 84)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    }
                    .padding(.vertical, 4)
                }
                .onMove { from, to in
                    store.updateSettings {
                        $0.customRouting.stageOrder.move(fromOffsets: from, toOffset: to)
                    }
                }
            } footer: {
                Text("По одному правилу в строке: example.com, 1.1.1.1/32, geosite:category-ads-all, geoip:ru.")
            }
        }
        .navigationTitle("Своя маршрутизация")
        .toolbar {
            EditButton()
        }
    }
}

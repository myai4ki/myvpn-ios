import Charts
import SwiftUI

struct StatsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color { store.settings.accent.color }

    private var totalDownload: Int64 {
        store.dailyTraffic.reduce(0) { $0 + $1.downloadBytes }
    }

    private var totalUpload: Int64 {
        store.dailyTraffic.reduce(0) { $0 + $1.uploadBytes }
    }

    private var last14Days: [DailyTrafficRecord] {
        let sorted = store.dailyTraffic.sorted { $0.date < $1.date }
        return Array(sorted.suffix(14))
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    // Live Session Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Текущая сессия", systemImage: "waveform.path.ecg")
                                .font(.headline)
                            Spacer()
                            PillBadge(
                                text: vpn.phase.isActive ? "Онлайн" : "Офлайн",
                                color: vpn.phase.isActive ? Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255) : .secondary
                            )
                        }

                        HStack(spacing: 12) {
                            statTile(
                                title: "Скачано",
                                value: TrafficFormat.bytes(vpn.sessionDownloadBytes),
                                subtitle: TrafficFormat.speed(vpn.downloadSpeedBytesPerSec),
                                icon: "arrow.down.circle.fill",
                                color: Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255)
                            )
                            statTile(
                                title: "Отправлено",
                                value: TrafficFormat.bytes(vpn.sessionUploadBytes),
                                subtitle: TrafficFormat.speed(vpn.uploadSpeedBytesPerSec),
                                icon: "arrow.up.circle.fill",
                                color: accent
                            )
                        }
                    }
                    .padding(16)
                    .background(AppPalette.card(for: store.settings.themeMode, scheme: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    // Daily Chart
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Трафик по дням")
                            .font(.headline)

                        if last14Days.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.largeTitle)
                                    .foregroundStyle(.tertiary)
                                Text("Пока нет данных")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 180)
                        } else {
                            Chart {
                                ForEach(last14Days) { rec in
                                    BarMark(
                                        x: .value("День", rec.date, unit: .day),
                                        y: .value("МБ", Double(rec.downloadBytes) / 1_048_576)
                                    )
                                    .foregroundStyle(by: .value("Тип", "Загрузка"))

                                    BarMark(
                                        x: .value("День", rec.date, unit: .day),
                                        y: .value("МБ", Double(rec.uploadBytes) / 1_048_576)
                                    )
                                    .foregroundStyle(by: .value("Тип", "Отправка"))
                                }
                            }
                            .chartForegroundStyleScale([
                                "Загрузка": Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255),
                                "Отправка": accent,
                            ])
                            .frame(height: 210)
                        }
                    }
                    .padding(16)
                    .background(AppPalette.card(for: store.settings.themeMode, scheme: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    // All-time totals
                    VStack(alignment: .leading, spacing: 12) {
                        Text("За всё время")
                            .font(.headline)

                        HStack(spacing: 12) {
                            statTile(
                                title: "Всего получено",
                                value: TrafficFormat.bytes(totalDownload),
                                subtitle: "\(store.dailyTraffic.count) дн.",
                                icon: "tray.and.arrow.down.fill",
                                color: Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255)
                            )
                            statTile(
                                title: "Всего отправлено",
                                value: TrafficFormat.bytes(totalUpload),
                                subtitle: "Всего: \(TrafficFormat.bytes(totalDownload + totalUpload))",
                                icon: "tray.and.arrow.up.fill",
                                color: accent
                            )
                        }
                    }
                    .padding(16)
                    .background(AppPalette.card(for: store.settings.themeMode, scheme: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    Spacer(minLength: 96)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .background(AppPalette.background(for: store.settings.themeMode, scheme: colorScheme))
            .navigationTitle("Статистика")
            .toolbar {
                if !store.dailyTraffic.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            store.clearTrafficStats()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Очистить статистику")
                    }
                }
            }
        }
    }

    private func statTile(title: String, value: String, subtitle: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.elevatedCard(for: store.settings.themeMode, scheme: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

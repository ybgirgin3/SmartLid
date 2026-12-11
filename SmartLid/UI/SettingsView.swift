import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState
    let onSaveCompleted: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            VStack(spacing: 16) {
                MacBookLidIllustration(
                    selectedAngle: appState.draftCutoffAngle,
                    physicalAngle: appState.physicalAngle,
                    isAligned: appState.isAlignedWithPhysicalAngle
                )
                .frame(height: 224)

                if !appState.isHardwareSupported {
                    unsupportedHardwareNotice
                }

                thresholdControlSection

                Divider()

                statusSection
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 14)

            Divider()

            footerBar
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerBar: some View {
        HStack {
            HStack(spacing: 7) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("SmartLid")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            Spacer()
            Text("Settings")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    private var unsupportedHardwareNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(appState.sensorCapability.summaryMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.secondary.opacity(0.10))
        )
    }

    private var thresholdControlSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Display cutoff angle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(Int(appState.draftCutoffAngle.rounded()))°")
                    .font(.system(size: 22, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

            Slider(
                value: Binding(
                    get: { appState.draftCutoffAngle },
                    set: { appState.draftCutoffAngle = $0.rounded() }
                ),
                in: Double(UserDefaultsSettingsStore.minCutoffAngle)...Double(UserDefaultsSettingsStore.maxCutoffAngle)
            )
            .accessibilityLabel("Display cutoff angle")
            .accessibilityValue("\(Int(appState.draftCutoffAngle.rounded())) degrees")
        }
    }

    private var statusSection: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Built-in display")
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(appState.builtinDisplayStatus.label)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(displayStatusColor)
                }

                if let prediction = appState.unsavedDisplayPrediction {
                    Text(prediction)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Built-in microphone")
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                Spacer()
                Text(appState.microphoneStatus.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(microphoneStatusColor)
            }
            .help(appState.microphoneDetail)
        }
    }

    private var footerBar: some View {
        HStack {
            Text("Saved angle: \(appState.savedCutoffAngle)°")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Spacer()

            Button("Save") {
                if appState.saveSettings() {
                    onSaveCompleted()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .keyboardShortcut(.defaultAction)
            .disabled(!appState.isDraftValid)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var displayStatusColor: Color {
        switch appState.builtinDisplayStatus {
        case .active:
            return .green
        case .disabled:
            return .secondary
        case .unavailable:
            return .secondary
        }
    }

    private var microphoneStatusColor: Color {
        switch appState.microphoneStatus {
        case .available:
            return .green
        case .unavailable, .unknown:
            return .secondary
        case .disconnected:
            return .red
        }
    }
}

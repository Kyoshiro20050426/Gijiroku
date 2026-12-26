import SwiftUI

/// The small always-on-top panel: record / stop, elapsed time, sources and the stop timer.
struct ControlPanelView: View {
    @ObservedObject var recorder: Recorder
    var openMain: () -> Void
    /// Continue the recording that stopped last.
    var resumeLast: () -> Void
    @State private var showTimer = false

    private var accent: Color { Palette.accent(recording: recorder.isRecording) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button(action: recorder.toggle) {
                    HStack(spacing: 6) {
                        Image(systemName: recorder.isRecording ? "stop.fill" : "circle.fill")
                            .foregroundStyle(recorder.isRecording ? Palette.text : Palette.recordingAccent)
                        Text(recorder.isRecording ? "停止" : "録音")
                    }
                    .frame(minWidth: 64)
                }
                .buttonStyle(SquareButtonStyle(filled: true))
                .disabled(recorder.state == .starting || recorder.state == .stopping)
                .keyboardShortcut(.space, modifiers: [])

                Text(Fmt.clock(recorder.elapsed))
                    .font(.system(size: 22, weight: .medium).monospacedDigit())
                    .foregroundStyle(recorder.isRecording ? Palette.text : Palette.secondaryText)
                    // Past an hour the clock gets longer; keep it on one line and shrink it if needed.
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .layoutPriority(1)

                if recorder.state == .idle && recorder.elapsed > 0 {
                    Button(action: recorder.resetElapsed) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.secondaryText)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("カウンターをリセット")
                }

                Spacer(minLength: 0)

                Button { showTimer.toggle() } label: {
                    Image(systemName: "timer")
                }
                .buttonStyle(SquareButtonStyle(compact: true))
                .help("停止タイマー")
                .popover(isPresented: $showTimer, arrowEdge: .bottom) {
                    TimerPopover(recorder: recorder, close: { showTimer = false })
                        .environment(\.accent, accent)
                }

                Button(action: openMain) { Image(systemName: "list.bullet") }
                    .buttonStyle(SquareButtonStyle(compact: true))
                    .help("推論開始ページを開く")
            }

            HStack(spacing: 6) {
                Toggle("マイク", isOn: $recorder.useMicrophone)
                Toggle("システム音声", isOn: $recorder.useSystemAudio)
            }
            .toggleStyle(SquareToggleStyle())
            .disabled(recorder.state != .idle)

            if recorder.state == .idle && recorder.lastFinishedID != nil {
                Button(action: resumeLast) {
                    Label("続きから録音", systemImage: "arrow.uturn.forward")
                }
                .buttonStyle(SquareButtonStyle(compact: true))
                .help("止めた録音の後ろに続けて録音します")
            }

            if recorder.timerSetting != nil || recorder.deadline != nil {
                TimerStatusRow(recorder: recorder)
            }

            if let error = recorder.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.recordingAccent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .frame(width: 300, alignment: .leading)
        .background(Palette.background)
        .environment(\.accent, accent)
        .animation(.easeOut(duration: 0.15), value: recorder.isRecording)
    }
}

private struct TimerStatusRow: View {
    @ObservedObject var recorder: Recorder

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 6) {
                Image(systemName: "timer").foregroundStyle(Palette.secondaryText)
                Text(label)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                ForEach([5, 15, 30], id: \.self) { m in
                    Button("+\(m)") { recorder.extendTimer(minutes: m) }
                        .buttonStyle(SquareButtonStyle(compact: true))
                        .help("\(m)分延長")
                }
                Button { recorder.setTimer(nil) } label: { Image(systemName: "xmark") }
                    .buttonStyle(SquareButtonStyle(compact: true))
                    .help("タイマーを解除")
            }
        }
    }

    private var label: String {
        if let remaining = recorder.remaining {
            return L("残り \(Fmt.clock(remaining))")
        }
        switch recorder.timerSetting {
        case .after(let d): return L("開始から \(Fmt.minutes(d))")
        case .at(let date): return L("\(date.formatted(date: .omitted, time: .shortened)) に停止")
        case nil: return ""
        }
    }
}

private struct TimerPopover: View {
    @ObservedObject var recorder: Recorder
    var close: () -> Void
    @State private var minutesText = ""
    @State private var stopAt = Date().addingTimeInterval(3600)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("何分後に止める").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 6) {
                ForEach([30, 60, 90], id: \.self) { m in
                    Button("\(m)分") { set(.after(TimeInterval(m * 60))) }
                        .buttonStyle(SquareButtonStyle(compact: true))
                }
                TextField("分", text: $minutesText)
                    .frame(width: 44)
                    .squareField()
                    .onSubmit(setCustom)
                Button("設定", action: setCustom)
                    .buttonStyle(SquareButtonStyle(compact: true))
                    .disabled(Int(minutesText) == nil)
            }

            Rectangle().fill(Palette.line).frame(height: 1)

            Text("時刻で止める").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 6) {
                DatePicker("", selection: $stopAt, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.field)
                Button("設定") { set(.at(nextOccurrence(of: stopAt))) }
                    .buttonStyle(SquareButtonStyle(compact: true))
            }
        }
        .padding(14)
        .frame(width: 280)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
    }

    private func setCustom() {
        guard let m = Int(minutesText), m > 0 else { return }
        set(.after(TimeInterval(m * 60)))
    }

    private func set(_ setting: StopTimerSetting) {
        recorder.setTimer(setting)
        close()
    }

    /// A time-of-day already past today means tomorrow.
    private func nextOccurrence(of time: Date) -> Date {
        let cal = Calendar.current
        let parts = cal.dateComponents([.hour, .minute], from: time)
        let today = cal.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: Date()) ?? time
        return today > Date() ? today : cal.date(byAdding: .day, value: 1, to: today) ?? today
    }
}

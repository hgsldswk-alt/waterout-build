import SwiftUI
import UIKit

struct TonePage: View {
    @ObservedObject var tone: ToneGenerator
    var stopOtherAudio: () -> Void
    @State private var input = ""
    @State private var showCaution = false
    @State private var saved = false
    @FocusState private var typing: Bool

    private var s: ToneSettings { tone.settings }

    var body: some View {
        Page {
            Heading(title: L.t("gen.title"), subtitle: L.t("gen.hint"))
            VStack(spacing: 6) {
                Text(ToneCode.label(ToneSettings(frequency: tone.currentFrequency)))
                    .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("gen.frequency")
                if s.sweep {
                    Text(ToneCode.label(s)).font(.footnote).foregroundStyle(Palette.muted)
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 6)

            if !s.sweep {
                Slider(value: Binding(get: { log10(max(1, tone.settings.frequency)) },
                                      set: { tone.settings.frequency = ToneSettings.clamp(pow(10, $0).rounded()) }),
                       in: 0...log10(ToneSettings.highest))
                    .tint(Palette.accent).accessibilityIdentifier("gen.slider")
                HStack(spacing: 6) {
                    nudge(-10); nudge(-1)
                    TextField(L.t("gen.input"), text: $input)
                        .keyboardType(.decimalPad).multilineTextAlignment(.center)
                        .font(.body.monospacedDigit().weight(.semibold))
                        .padding(.vertical, 10).background(.white, in: RoundedRectangle(cornerRadius: 11))
                        .focused($typing).onSubmit(applyInput)
                        .accessibilityIdentifier("gen.input")
                    nudge(1); nudge(10)
                }
            }

            ActionButton(title: L.t(tone.playing ? "gen.stop" : "gen.play"), id: "gen.play",
                         style: tone.playing ? .stop : .primary, icon: tone.playing ? "stop.fill" : "play.fill") {
                if tone.playing { tone.stop(); return }
                applyInput()
                if s.needsCaution && !tone.cautionAcknowledged { showCaution = true } else { play() }
            }
            if tone.playing && s.timerSeconds > 0 {
                Hint(L.f("gen.stopsIn", String(max(0, s.timerSeconds - Int(tone.elapsed)))))
                    .accessibilityIdentifier("gen.countdown")
            }
            if let problem = tone.problem { Hint(L.t(problem)).accessibilityIdentifier("gen.problem") }

            group(L.t("gen.waveform")) {
                Picker(L.t("gen.waveform"), selection: $tone.settings.waveform) {
                    ForEach(ToneWave.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).accessibilityIdentifier("gen.wave")
            }
            group(L.t("gen.output")) {
                Picker(L.t("gen.output"), selection: $tone.settings.output) {
                    ForEach(ToneOutput.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).accessibilityIdentifier("gen.channel")
            }
            group(L.t("gen.volume")) {
                Slider(value: $tone.settings.volume, in: 0...1).tint(Palette.accent).accessibilityIdentifier("gen.volume")
            }
            group(L.t("gen.sweep")) {
                Toggle(L.t("gen.sweepOn"), isOn: $tone.settings.sweep).accessibilityIdentifier("gen.sweepToggle")
                if s.sweep {
                    HStack {
                        hzField("gen.sweepFrom", value: $tone.settings.sweepStart, id: "gen.sweepFrom")
                        Image(systemName: "arrow.right").foregroundStyle(Palette.muted)
                        hzField("gen.sweepTo", value: $tone.settings.sweepEnd, id: "gen.sweepTo")
                    }
                    Stepper(L.f("gen.sweepSeconds", String(Int(s.sweepSeconds))), value: $tone.settings.sweepSeconds, in: 1...120, step: 1)
                        .accessibilityIdentifier("gen.sweepSeconds")
                }
            }
            group(L.t("gen.timer")) {
                Picker(L.t("gen.timer"), selection: $tone.settings.timerSeconds) {
                    ForEach(ToneSettings.timers, id: \.self) { Text(timerTitle($0)).tag($0) }
                }.pickerStyle(.segmented).accessibilityIdentifier("gen.timer")
            }

            group(L.t("gen.favorites")) {
                HStack(spacing: 8) {
                    ActionButton(title: L.t(saved ? "gen.saved" : "gen.save"), id: "gen.save", icon: "star") {
                        applyInput(); saved = tone.saveFavorite() || saved
                    }
                    ActionButton(title: L.t("gen.paste"), id: "gen.paste", icon: "doc.on.clipboard") {
                        tone.importCode(UIPasteboard.general.string ?? "")
                    }
                }
                ForEach(tone.favorites) { favorite in
                    HStack {
                        Button { input = ""; tone.load(favorite) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(favorite.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                                Text(favorite.settings.waveform.title + " · " + favorite.settings.output.title)
                                    .font(.caption).foregroundStyle(Palette.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).accessibilityIdentifier("gen.favorite")
                        ShareLink(item: L.f("gen.shareText", favorite.name, ToneCode.encode(favorite))) {
                            Image(systemName: "square.and.arrow.up")
                        }.accessibilityIdentifier("gen.share")
                        Button(role: .destructive) { tone.remove(favorite) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityIdentifier("gen.delete")
                    }.padding(.vertical, 4)
                }
                if tone.favorites.isEmpty { Hint(L.t("gen.favoritesEmpty")) }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(L.t("gen.title"))
        .onAppear { input = ToneCode.label(s).replacingOccurrences(of: " Hz", with: "") }
        .onDisappear { tone.stop() }
        .onChange(of: tone.settings.frequency) { _, value in
            if !typing { input = ToneCode.label(ToneSettings(frequency: value)).replacingOccurrences(of: " Hz", with: "") }
            saved = false
        }
        .alert(L.t("gen.caution.title"), isPresented: $showCaution) {
            Button(L.t("gen.caution.go")) { tone.cautionAcknowledged = true; play() }
            Button(L.t("gen.cancel"), role: .cancel) {}
        } message: { Text(L.t("gen.caution.body")) }
    }

    private func play() { stopOtherAudio(); tone.start() }

    private func applyInput() {
        typing = false
        guard !s.sweep, let value = Double(input.replacingOccurrences(of: ",", with: ".")) else { return }
        tone.settings.frequency = ToneSettings.clamp(value)
    }

    private func nudge(_ delta: Int) -> some View {
        Button((delta > 0 ? "+" : "−") + String(abs(delta))) { typing = false; tone.nudge(Double(delta)) }
            .font(.subheadline.weight(.bold).monospacedDigit())
            .frame(minWidth: 44, minHeight: 44)
            .background(Palette.tint, in: RoundedRectangle(cornerRadius: 11))
            .buttonStyle(.plain).foregroundStyle(Palette.accent)
            .accessibilityIdentifier("gen.nudge\(delta)")
    }

    private func hzField(_ key: String, value: Binding<Double>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L.t(key)).font(.caption).foregroundStyle(Palette.muted)
            TextField(L.t(key), value: Binding(get: { Int(value.wrappedValue) },
                                               set: { value.wrappedValue = ToneSettings.clamp(Double($0)) }), format: .number)
                .keyboardType(.numberPad).font(.body.monospacedDigit())
                .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityIdentifier(id)
        }
    }

    private func timerTitle(_ seconds: Int) -> String {
        seconds == 0 ? L.t("gen.timer.off") : seconds < 60 ? L.f("gen.timer.seconds", String(seconds)) : L.f("gen.timer.minutes", String(seconds / 60))
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(title.uppercased())
            content()
        }
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
    }
}

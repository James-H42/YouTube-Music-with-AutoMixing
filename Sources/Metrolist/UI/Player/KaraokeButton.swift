import SwiftUI

/// The microphone button (Apple Music Sing): turns karaoke on and sets how much of the vocals
/// stays in, from none (the default) to all.
struct KaraokeButton: View {
    @Environment(AppModel.self) private var model
    @Bindable private var karaoke = Karaoke.shared
    @ViewState private var showing = false
    var size: CGFloat = 14

    var body: some View {
        let reason = Karaoke.reason(song: model.player.currentSong, bitPerfect: model.settings.bitPerfect, hasModel: StemSeparator.shared != nil)
        Button {
            showing.toggle()
        } label: {
            Image(systemName: karaoke.isOn ? "music.microphone.circle.fill" : "music.microphone")
                .font(.system(size: size))
                .foregroundStyle(karaoke.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .help(karaoke.isOn ? "Karaoke is on" : "Karaoke")
        .accessibilityLabel("Karaoke")
        .popover(isPresented: $showing, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Karaoke", isOn: $karaoke.isOn).toggleStyle(.switch).font(.headline).disabled(reason != nil && !karaoke.isOn)
                HStack(spacing: 10) {
                    Image(systemName: "music.microphone").foregroundStyle(.secondary).accessibilityHidden(true)
                    Slider(value: $karaoke.level, in: 0 ... 1) { Text("Vocals") }
                        .labelsHidden()
                        .frame(width: 180)
                    Text("\(Int((karaoke.level * 100).rounded())) %").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                }
                .disabled(!karaoke.isOn)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Vocals")
                if let reason {
                    Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if karaoke.isOn, karaoke.readyUntil < max(1, model.player.position) {
                    Label("Separating the vocals…", systemImage: "waveform").font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Vocals are turned down on this song and the ones after it. Songs play straight through while karaoke is on.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(width: 300)
        }
        .onChange(of: karaoke.popoverRequestedForTesting) { _, requested in
            if requested {
                karaoke.popoverRequestedForTesting = false
                showing = true
            }
        }
    }
}

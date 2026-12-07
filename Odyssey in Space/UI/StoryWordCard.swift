import SwiftUI

/// Detail for one word on the Page: its story time, passage address and the annotation note.
struct StoryWordCard: View {
    let book: Book
    let word: Int
    let data: StoryData
    let onClose: () -> Void

    private var storyWord: StoryWord { book.words[word] }
    private var era: Era { data.eras[storyWord.era] }
    private var address: String { book.paragraphs[storyWord.paragraph].address }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(era.label, systemImage: symbol)
                    .font(.headline)
                    .foregroundStyle(Color(cgColor: era.color))
                Spacer()
                Button("Close", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
            }
            Text(storyWord.text)
                .font(.title2)
            Text(era.detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let note = data.notes[address]?.note {
                Text(note)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(book.title) · ¶ \(address)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 340)
        .glassBackgroundEffect()
        .accessibilityElement(children: .combine)
    }

    /// Past eras point back, the present sits on the plane, the future points forward.
    private var symbol: String {
        if era.position < 0 { "clock.arrow.circlepath" }
        else if era.position > 0 { "sparkles" }
        else { "circle.fill" }
    }
}
